import CoreGraphics
import Foundation
import ImageIO
import WebKit

/// Each URL identifies a slot in this document's window. All replies are
/// synchronous reads of already compressed bytes. No task survives start(_:).
@MainActor public final class BrowserImageStore: NSObject, WKURLSchemeHandler {
    public static let scheme = "home-window"

    private struct Blob {
        let revision: Int
        let data: Data
    }
    private var slots: [Int: Blob] = [:]
    private var serial = 0
    // Separate from the viewport ranks. A panel cannot evict visible file thumbnails.
    private var previews: [String:Data] = [:]
    public func endPreview(_ group: String) {
        previews = previews.filter { !$0.key.hasPrefix("home-window://"+group+"/") }
    }
    public func preview(_ data: Data, group: String) -> String? {
        guard group == "peek" || group == "overview", data.count <= 512 * 1024, !data.isEmpty,
              previews.count < 58, previews.values.reduce(0, { $0 + $1.count }) + data.count <= 6 * 1024 * 1024 else { return nil }
        serial += 1
        let key = "home-window://"+group+"/"+String(serial)
        previews[key] = data
        return key
    }
    public private(set) var generation = 0
    public private(set) var bytes = 0
    public private(set) var peakBytes = 0
    public private(set) var served = 0
    public private(set) var misses = 0
    public private(set) var dropped = 0
    public private(set) var peakSlots = 0
    public private(set) var transfers = 0
    public private(set) var raw = 0
    public private(set) var encoded = 0
    public private(set) var ranks: [Int: Int] = [:]
    private var visible = 0
    public static let maxItems = 240
    public let budget: Int
    public var count: Int { slots.count }
    public var changed: ((Int) -> Void)?
    private var pending: [Int: CGImage] = [:]
    private var pendingBytes = 0
    private var worker: Task<Void, Never>?
    private var activeSlot: Int?
    private var invalidated = false
    public private(set) var peakQueue = 0
    public private(set) var peakPendingBytes = 0
    public private(set) var peakImageBytes = 0

    public init(budget: Int = 24 * 1024 * 1024) { self.budget = budget }

    public func pause() {
        previews.removeAll()
        pending.removeAll()
        pendingBytes = 0
        invalidated = true
    }

    public var firstPreview: String? {
        ranks.filter { slots[$0.key] != nil }.min { $0.value < $1.value }.flatMap { src($0.key) }
    }

    public func reset(_ generation: Int) {
        self.generation = generation
        ranks.removeAll()
        slots.removeAll()
        pending.removeAll()
        bytes = 0
        pendingBytes = 0
        invalidated = true
    }

    public func retain(_ indices: [Int], visible: Int) {
        ranks.removeAll(keepingCapacity: true)
        for (rank, i) in indices.prefix(Self.maxItems).enumerated() { ranks[i] = rank }
        self.visible = min(visible, ranks.count)
        for i in slots.keys where ranks[i] == nil { remove(i) }
        for i in pending.keys where ranks[i] == nil { removePending(i) }
        if let activeSlot, ranks[activeSlot] == nil { invalidated = true }
    }

    /// Native consumers share the resident bytes without constructing a URL.
    public func residentJPEG(at index: Int) -> (revision: Int, data: Data)? {
        guard let slot = slots[index] else { return nil }
        return (slot.revision, slot.data)
    }
    public func src(_ i: Int) -> String? {
        guard let slot = slots[i] else { return nil }
        return "\(Self.scheme)://thumb/\(generation)/\(slot.revision)/\(i)"
    }
    public func data(for url: URL) -> Data? {
        if let data = previews[url.absoluteString] { return data }
        guard url.scheme == Self.scheme, url.host == "thumb",
              let i = Int(url.lastPathComponent), let slot = slots[i], src(i) == url.absoluteString else { return nil }
        return slot.data
    }

    private func remove(_ i: Int) { bytes -= slots.removeValue(forKey: i)?.data.count ?? 0 }
    private func removePending(_ i: Int) {
        if let old = pending.removeValue(forKey: i) { pendingBytes -= old.bytesPerRow * old.height }
    }

    public func jpeg(_ data: Data, at i: Int, direct: Bool = true) {
        guard let rank = ranks[i], !data.isEmpty, data.count <= budget else { dropped += 1; return }
        if direct {
            removePending(i)
            if activeSlot == i { invalidated = true }
        }
        // The same photo often arrives again as a neighbor enters the viewport.
        if slots[i]?.data == data { return }
        remove(i)
        while bytes + data.count > budget {
            guard let victim = slots.keys.filter({ (ranks[$0] ?? 0) >= max(visible, rank + 1) })
                .max(by: { (ranks[$0] ?? 0) < (ranks[$1] ?? 0) }) else {
                dropped += 1
                changed?(i)
                return
            }
            remove(victim)
            changed?(victim)
        }
        serial += 1
        let version = serial
        slots[i] = Blob(revision: version, data: data)
        bytes += data.count
        if direct { raw += 1 } else { encoded += 1 }
        peakBytes = max(peakBytes, bytes)
        peakSlots = max(peakSlots, slots.count)
        changed?(i)
    }

    /// Some image providers supply a CGImage instead of compressed data.
    /// Keep a single encoder, retaining only current work within a separate budget.
    public func image(_ image: CGImage?, at i: Int) {
        guard let rank = ranks[i] else { return }
        removePending(i)
        if activeSlot == i { invalidated = true }
        guard let image else { remove(i); changed?(i); return }
        let cost = image.bytesPerRow * image.height
        guard cost <= budget else { dropped += 1; return }
        while pendingBytes + cost > budget {
            guard let victim = pending.keys.filter({ (ranks[$0] ?? 0) > rank })
                .max(by: { (ranks[$0] ?? 0) < (ranks[$1] ?? 0) }) else { dropped += 1; return }
            removePending(victim)
            dropped += 1
        }
        pending[i] = image
        pendingBytes += cost
        peakImageBytes = max(peakImageBytes, cost)
        peakPendingBytes = max(peakPendingBytes, pendingBytes)
        peakQueue = max(peakQueue, pending.count)
        pump()
    }

    private func pump() {
        guard worker == nil, let i = pending.keys.min(by: { (ranks[$0] ?? 0) < (ranks[$1] ?? 0) }),
              let image = pending[i] else { return }
        removePending(i)
        activeSlot = i
        invalidated = false
        worker = Task { [weak self] in
            let data = await Task.detached(priority: .utility) { Self.encode(image) }.value
            guard let self else { return }
            worker = nil
            activeSlot = nil
            if !invalidated, let data { jpeg(data, at: i, direct: false) }
            pump()
        }
    }

    private nonisolated static func encode(_ image: CGImage) -> Data? {
        autoreleasepool {
            let buffer = NSMutableData()
            guard let dest = CGImageDestinationCreateWithData(buffer, "public.jpeg" as CFString, 1, nil) else { return nil }
            CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: 0.88] as CFDictionary)
            return CGImageDestinationFinalize(dest) ? buffer as Data : nil
        }
    }

    public func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url, let data = data(for: url) else {
            misses += 1
            task.didFailWithError(URLError(.resourceUnavailable))
            return
        }
        served += 1
        transfers += data.count
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
            headerFields: ["Access-Control-Allow-Origin": "*", "Content-Type": "image/jpeg", "Content-Length": String(data.count), "Cache-Control": "no-store"])
        task.didReceive(response ?? URLResponse(url: url, mimeType: "image/jpeg", expectedContentLength: data.count, textEncodingName: nil))
        task.didReceive(data)
        task.didFinish()
    }
    public func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
}
