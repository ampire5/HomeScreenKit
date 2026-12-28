import AppKit
import GridMetal
import IOSurface
import Metal

/// Render only the media plane. The same AppKit cards own hit testing, accessibility,
/// captions, progress and selection in both paths. Scrolling moves the plane with the document.
@MainActor final class PosterPlane: NSView {
    private struct Stamp: Equatable {
        let revision: UInt64
        let rect: CGRect
        let cover: Bool
        let scale: CGFloat
    }
    private let media = CALayer()
    private let atlas: GridAtlas
    private let renderer: PosterRenderer
    private var displayed: [Stamp] = []
    private var cards: [PhotoCard] = []
    private var task: Task<Void, Never>?
    private var dirty = false
    private var pending: [Stamp] = []
    private var paused = true
    var request: (() -> Void)?

    init?(document: NSView) {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return nil }
        atlas = GridAtlas(device: device)
        renderer = PosterRenderer(queue)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.addSublayer(media)
        isHidden = true
        document.addSubview(self, positioned: .below, relativeTo: nil)
    }

    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private func restore() {
        isHidden = true
        media.contents = nil
        for card in cards { card.inPosterPlane = false }
        cards.removeAll()
        displayed.removeAll()
    }

    func pause() {
        guard !paused else { return }
        paused = true
        dirty = false
        task?.cancel()
        restore()
        atlas.clear()
    }

    func update(_ live: [Int: GridCard], visible: CGRect, scale: CGFloat) {
        paused = false
        let photos = live.values.compactMap { $0 as? PhotoCard }.filter {
            !$0.isHidden && $0.alphaValue == 1 && $0.image != nil && $0.frame.intersects(visible)
        }.sorted { $0.posterRevision < $1.posterRevision }
        let stamps = photos.map {
            Stamp(revision: $0.posterRevision, rect: $0.pictureRect.offsetBy(dx: $0.frame.minX, dy: $0.frame.minY),
                  cover: $0.style == .square, scale: scale)
        }
        if !displayed.isEmpty && displayed != stamps { restore() }
        guard task == nil else {
            dirty = task?.isCancelled == true || pending != stamps
            return
        }
        guard !photos.isEmpty, displayed != stamps else { return }
        let area = stamps.reduce(CGRect.null) { $0.union($1.rect) }.integral
        guard area.width > 0, area.height > 0, area.width * area.height * scale * scale <= 16_777_216 else { return }
        let cells = zip(photos, stamps).map { card, stamp in
            GridCell(key: String(stamp.revision), rect: stamp.rect.offsetBy(dx: -area.minX, dy: -area.minY),
                     caption: .zero, title: "", selected: false, folder: false, cover: stamp.cover,
                     plain: true, mosaic: card.image)
        }
        pending = stamps
        task = Task { [weak self, atlas, renderer] in
            defer { self?.finished() }
            var ready = -1
            while !Task.isCancelled {
                guard let grid = await atlas.prepare(size: area.size, scale: scale, cells: cells, text: false),
                      grid.readyCount > ready, self?.dirty == false else { return }
                ready = grid.readyCount
                if ready < cells.count { continue }
                guard let surface = await renderer.render(grid, scale: scale), let self,
                      !Task.isCancelled, !dirty else { return }
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                frame = area
                media.frame = bounds
                media.contentsScale = scale
                media.contents = surface.value
                for card in photos { card.inPosterPlane = true }
                cards = photos
                displayed = stamps
                isHidden = false
                CATransaction.commit()
                return
            }
        }
    }

    private func finished() {
        task = nil
        pending.removeAll()
        if dirty && !paused { dirty = false; request?() }
    }
}

/// The completed surface is immutable and remains owned by Core Animation.
private struct PosterSurface: @unchecked Sendable { let value: IOSurface }

private actor PosterRenderer {
    private let queue: MTLCommandQueue
    init(_ queue: MTLCommandQueue) { self.queue = queue }

    func render(_ grid: PreparedGrid, scale: CGFloat) async -> PosterSurface? {
        let width = Int(ceil(grid.size.width * scale)), height = Int(ceil(grid.size.height * scale))
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb,
            width: width, height: height, mipmapped: false)
        descriptor.usage = .renderTarget
        guard !Task.isCancelled,
              let surface = IOSurface(properties: [.width: width, .height: height, .bytesPerElement: 4,
                                                   .pixelFormat: kCVPixelFormatType_32BGRA]),
              let target = queue.device.makeTexture(descriptor: descriptor, iosurface: surface, plane: 0),
              let buffer = queue.makeCommandBuffer(),
              grid.encode(into: buffer, target: target, viewport: CGRect(x: 0, y: 0, width: width, height: height),
                          transparent: true) else { return nil }
        let ok = await withCheckedContinuation { continuation in
            buffer.addCompletedHandler { continuation.resume(returning: $0.status == .completed) }
            buffer.commit()
        }
        return ok ? PosterSurface(value: surface) : nil
    }
}
