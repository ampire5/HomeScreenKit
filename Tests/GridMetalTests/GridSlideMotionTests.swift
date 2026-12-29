import Foundation
import GridMetal
import Metal
import QuartzCore
import Testing

struct GridSlideMotionTests {
    @Test func siblingSlideAndFade() {
        let motion = GridSlideMotion(start: 10, width: 1000, direction: -1)
        let initial = motion.sample(at: 10)
        #expect(initial.offset.x == -66)
        #expect(initial.opacity == 0.25)
        #expect(!initial.decorations)
        let halfway = motion.sample(at: 10 + GridSlideMotion.duration / 2)
        #expect(abs(halfway.offset.x + 33) < 0.0001)
        #expect(halfway.opacity == 0.625)
        #expect(!halfway.finished)
        let complete = motion.sample(at: 11)
        #expect(complete.offset.x == 0)
        #expect(complete.opacity == 1)
        #expect(complete.decorations)
        #expect(complete.finished)
    }

    @Test(.enabled(if: MTLCreateSystemDefaultDevice() != nil))
    @MainActor func slideMatchesProjectedCardPixels() async throws {
        let device = try #require(MTLCreateSystemDefaultDevice())
        let queue = try #require(device.makeCommandQueue())
        let atlas = GridAtlas(device: device)
        let size = CGSize(width: 100, height: 100)
        let area = CGRect(origin: .zero, size: size)
        let rect = CGRect(x: 20, y: 10, width: 64, height: 64)
        let start = CACurrentMediaTime()
        let motion = GridSlideMotion(start: start, width: size.width, direction: 1)
        let card = GridCell(key: "Folder", rect: rect,
            caption: CGRect(x: rect.minX, y: 78, width: 64, height: 20), title: "Folder",
            selected: true, folder: true, cover: true)
        let prepared = await atlas.prepare(size: size, scale: 1, cells: [card], text: true)
        var reusable = try #require(prepared)
        // The first text atlas may defer a caption after rasterizing the selection badge.
        // Compare complete frames, as the display loop does after refinement.
        for _ in 0..<3 where reusable.hasDeferredText {
            let refined = await atlas.prepare(size: size, scale: 1, cells: [card], text: true)
            reusable = try #require(refined)
        }
        #expect(!reusable.hasDeferredText)

        func pixels(_ grid: PreparedGrid, sample: GridSlideMotion.Sample? = nil) async throws -> [UInt8] {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb,
                width: 100, height: 100, mipmapped: false)
            descriptor.storageMode = .shared
            descriptor.usage = .renderTarget
            let target = try #require(device.makeTexture(descriptor: descriptor))
            let buffer = try #require(queue.makeCommandBuffer())
            try #require(grid.encode(into: buffer, target: target, viewport: area,
                offset: sample?.offset ?? .zero, contentOpacity: sample?.opacity ?? 1,
                decorations: sample?.decorations ?? true))
            await withCheckedContinuation { done in
                buffer.addCompletedHandler { _ in done.resume() }
                buffer.commit()
            }
            try #require(buffer.status == .completed)
            var bytes = [UInt8](repeating: 0, count: 100*100*4)
            bytes.withUnsafeMutableBytes {
                target.getBytes($0.baseAddress!, bytesPerRow: 400,
                    from: MTLRegionMake2D(0, 0, 100, 100), mipmapLevel: 0)
            }
            return bytes
        }

        for elapsed in [0.0, GridSlideMotion.duration / 2, GridSlideMotion.duration * 0.9, 1] {
            let sample = motion.sample(at: start + elapsed)
            var projected = card
            projected.rect = card.rect.offsetBy(dx: sample.offset.x, dy: 0)
            projected.caption = card.caption.offsetBy(dx: sample.offset.x, dy: 0)
            projected.opacity = sample.opacity
            projected.plain = !sample.decorations
            let projectedGrid = await atlas.prepare(size: size, scale: 1, cells: [projected], text: true)
            let rebuilt = try #require(projectedGrid)
            let actual = try await pixels(reusable, sample: sample)
            let expected = try await pixels(rebuilt)
            let difference = zip(actual, expected).map { abs(Int($0) - Int($1)) }.max() ?? 255
            #expect(difference <= 1, "elapsed \(elapsed), max channel difference \(difference)")
        }
    }
}
