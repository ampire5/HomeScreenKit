import Foundation
import Metal
import QuartzCore
import Testing
import GridMetal

struct GridTranslationTests {
    @Test(.enabled(if: MTLCreateSystemDefaultDevice() != nil))
    @MainActor func translatedOverscanMatchesFreshLayout() async throws {
        let device = try #require(MTLCreateSystemDefaultDevice())
        let queue = try #require(device.makeCommandQueue())
        let atlas = GridAtlas(device: device)
        let size = CGSize(width: 96, height: 96)
        let viewport = CGRect(x: 8, y: 8, width: 192, height: 192)
        func pixels(_ grid: PreparedGrid, dy: CGFloat, time: Double = CACurrentMediaTime()) async throws -> [UInt8] {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .bgra8Unorm_srgb, width: 208, height: 208, mipmapped: false)
            descriptor.storageMode = .shared
            descriptor.usage = .renderTarget
            let target = try #require(device.makeTexture(descriptor: descriptor))
            let buffer = try #require(queue.makeCommandBuffer())
            let encoded = grid.encode(into: buffer, target: target, viewport: viewport,
                                      offset: CGPoint(x: 0, y: dy), time: time)
            try #require(encoded)
            await withCheckedContinuation { done in
                buffer.addCompletedHandler { _ in done.resume() }
                buffer.commit()
            }
            try #require(buffer.status == .completed)
            var bytes = [UInt8](repeating: 0, count: target.width * target.height * 4)
            bytes.withUnsafeMutableBytes { raw in
                target.getBytes(raw.baseAddress!, bytesPerRow: target.width * 4,
                                from: MTLRegionMake2D(0, 0, target.width, target.height), mipmapLevel: 0)
            }
            return bytes
        }
        func cards(_ dy: CGFloat) -> [GridCell] {
            var rows = [GridCell]()
            for row in -1...1 {
                let y = CGFloat(row * 96 + 8) + dy
                let rect = CGRect(x: 8, y: y, width: 80, height: 80)
                rows.append(GridCell(key: String(row), rect: rect, caption: .zero, title: "",
                                     selected: row != 0, folder: row < 0, cover: true))
            }
            return rows
        }
        let prepared = await atlas.prepare(size: size, scale: 2, cells: cards(0), text: false,
            coverage: CGRect(x: 0, y: -96, width: 96, height: 288))
        let reusable = try #require(prepared)
        let original = try await pixels(reusable, dy: 0)
        for dy: CGFloat in [-64, 64] {
            let rebuilt = await atlas.prepare(size: size, scale: 2, cells: cards(dy), text: false)
            let expected = try await pixels(try #require(rebuilt), dy: 0)
            let actual = try await pixels(reusable, dy: dy)
            let moved = actual != original
            #expect(moved)
            let largestDifference = zip(actual, expected).map { abs(Int($0) - Int($1)) }.max()
            #expect((largestDifference ?? 255) <= 1)
        }
        // A single prepared texture must sample a different crop as time
        // progresses and settle on the same pixels as the static layout.
        let context = try #require(CGContext(data: nil, width: 160, height: 80, bitsPerComponent: 8,
            bytesPerRow: 640, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        for x in 0..<160 {
            context.setFillColor(red: CGFloat(x) / 160, green: 0, blue: 0, alpha: 1)
            context.fill(CGRect(x: x, y: 0, width: 1, height: 80))
        }
        var photo = cards(0)[1]
        photo.mosaic = context.makeImage()
        photo.photoStyle = true
        let start = CACurrentMediaTime()
        let target = CGPoint(x: 1, y: 0.5)
        photo.hoverMotion = (start, target)
        let animated = await atlas.prepare(size: size, scale: 2, cells: [photo], text: false)
        let flight = try #require(animated)
        try #require(flight.readyCount == 1)
        let first = try await pixels(flight, dy: 0, time: start)
        let last = try await pixels(flight, dy: 0, time: start + 1)
        let changed = first != last
        #expect(changed)
        photo.hoverMotion = nil
        photo.hoverAmount = 1
        photo.cropAnchor = target
        let settled = await atlas.prepare(size: size, scale: 2, cells: [photo], text: false)
        let reference = try await pixels(try #require(settled), dy: 0)
        let delta = zip(last, reference).map { abs(Int($0) - Int($1)) }.max()
        #expect((delta ?? 255) <= 1)
    }
}
