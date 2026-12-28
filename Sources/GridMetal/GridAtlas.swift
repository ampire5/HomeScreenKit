import os
import CoreGraphics
import CoreText
import Foundation
import ImageIO
import MetalKit
import QuartzCore

public struct GridCell: Sendable {
    public var key: String
    public var fallbackID: String?
    public var jpeg: Data?
    public var rect: CGRect
    public var caption: CGRect
    public var title: String
    public let selected: Bool
    public let folder: Bool
    public let cover: Bool
    public var mediaBadges: [String] = []
    public var detail: String = ""
    public var detailRect: CGRect = .zero
    public var unseen: Bool = false
    public var last: Bool = false
    public var paired: Bool = false
    public var state: String = ""
    public var dimmed: Bool = false
    public var progress: Double = 0
    public var active: Bool = false
    public var folderCount: Int? = nil
    public var opacity: Float = 1
    public var plain: Bool = false
    public var overlay: Bool = false
    public var glassCaption: Bool = false
    public var mosaic: CGImage? = nil
    /// Relative subrects keep a folder montage attached during scrolling and transitions.
    public var components: [GridCell] = []
    public var photoStyle: Bool = false
    public var inlineDetail: String = ""
    public var cropAnchor: CGPoint = CGPoint(x: 0.5, y: 0.5)
    public var hoverAmount: Float = 0
    public var selectionPulse: Float = 0
    public var hoverMotion: (start: Double, target: CGPoint)?
    public var selectionMotionStart: Double?

    public init(key: String,
                jpeg: Data? = nil,
                rect: CGRect,
                caption: CGRect,
                title: String,
                selected: Bool,
                folder: Bool,
                cover: Bool,
                mediaBadges: [String] = [],
                detail: String = "",
                detailRect: CGRect = .zero,
                unseen: Bool = false,
                last: Bool = false,
                paired: Bool = false,
                state: String = "",
                dimmed: Bool = false,
                progress: Double = 0,
                active: Bool = false,
                folderCount: Int? = nil,
                opacity: Float = 1,
                plain: Bool = false,
                overlay: Bool = false,
                glassCaption: Bool = false,
                mosaic: CGImage? = nil,
                photoStyle: Bool = false,
                inlineDetail: String = "",
                cropAnchor: CGPoint = CGPoint(x: 0.5, y: 0.5),
                hoverAmount: Float = 0) {
        self.key = key
        self.jpeg = jpeg
        self.rect = rect
        self.caption = caption
        self.title = title
        self.selected = selected
        self.folder = folder
        self.cover = cover
        self.mediaBadges = mediaBadges
        self.detail = detail
        self.detailRect = detailRect
        self.unseen = unseen
        self.last = last
        self.paired = paired
        self.state = state
        self.dimmed = dimmed
        self.progress = progress
        self.active = active
        self.folderCount = folderCount
        self.opacity = opacity
        self.plain = plain
        self.overlay = overlay
        self.glassCaption = glassCaption
        self.mosaic = mosaic
        self.photoStyle = photoStyle
        self.inlineDetail = inlineDetail
        self.cropAnchor = cropAnchor
        self.hoverAmount = hoverAmount
    }

    /// Normalized source rectangle. Fit can extend outside the image for letterboxing.
    func textureRegion(imageAspect: Float, destination: CGRect? = nil) -> SIMD4<Float> {
        // Montage children store unit coordinates. Sampling needs the final pixel aspect.
        let box = destination ?? rect
        guard box.width > 0, box.height > 0, imageAspect > 0 else { return SIMD4(0, 0, 1, 1) }
        let ratio = Float(box.width / box.height) / imageAspect
        let extent = cover ? SIMD2(min(1, ratio), min(1, 1 / ratio))
                           : SIMD2(max(1, ratio), max(1, 1 / ratio))
        let zoom = cover ? min(1, max(0, hoverAmount)) : 0
        let crop = extent / (1 + 0.035 * zoom)
        let x = zoom > 0 ? min(1, max(0, Float(cropAnchor.x))) : 0.5
        let y = zoom > 0 ? min(1, max(0, Float(cropAnchor.y))) : 0.5
        return SIMD4((1-crop.x)*x, (1-crop.y)*y, crop.x, crop.y)
    }

    public var hasImage: Bool { jpeg != nil || mosaic != nil }
}

public enum GridBadgeText {
    public static let padding: CGFloat = 4
    public static let verticalPadding: CGFloat = 2

    public static func line(_ title: String, fontSize: CGFloat) -> CTLine {
        let font = CTFontCreateUIFontForLanguage(.system, fontSize, nil)
            ?? CTFontCreateWithName("Helvetica" as CFString, fontSize, nil)
        let attributes = [kCTFontAttributeName: font,
                          kCTForegroundColorAttributeName: CGColor(gray: 1, alpha: 1)] as CFDictionary
        return CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, title as CFString, attributes))
    }

    public static func inkBounds(_ line: CTLine) -> CGRect {
        let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        if !bounds.isEmpty { return bounds }
        var ascent: CGFloat = 0, descent: CGFloat = 0
        let width = CTLineGetTypographicBounds(line, &ascent, &descent, nil)
        return CGRect(x: 0, y: -descent, width: width, height: ascent + descent)
    }

    public static func size(_ line: CTLine, fontSize: CGFloat, scale: CGFloat) -> CGSize {
        let ink = inkBounds(line)
        return CGSize(width: ceil(ink.width + 2 * padding * scale) / scale,
                      height: ceil(max(fontSize * scale, ink.height) + 2 * verticalPadding * scale) / scale)
    }

    public static func origin(_ line: CTLine, in size: CGSize) -> CGPoint {
        let ink = inkBounds(line)
        return CGPoint(x: size.width * 0.5 - ink.midX, y: size.height * 0.5 - ink.midY)
    }
}

fileprivate struct Quad {
    static let noEffects = SIMD4<Float>(repeating: -1e9)
    var box: SIMD4<Float>
    var uv: SIMD4<Float>
    var fill: SIMD4<Float>
    var style: SIMD4<Float>
    var effects = noEffects
    var decoration = SIMD4<Float>.zero
}

fileprivate struct QuadRun {
    let texture: MTLTexture?
    let firstQuad: Int
    var count: Int
}

/// The worker finishes all writes before publishing. All buffers and textures
/// remain read-only through encoding and GPU completion. Remove the unchecked
/// boundary when Metal exposes Sendable buffer and texture handles.
public struct PreparedGrid: @unchecked Sendable {
    public let size: CGSize
    public let readyCount: Int
    public let retainedBytes: Int
    public let hasDeferredText: Bool
    fileprivate let quadBuffer: MTLBuffer?
    fileprivate let runs: [QuadRun]
    fileprivate let pipeline: MTLRenderPipelineState
    fileprivate let placeholder: MTLTexture
    fileprivate let visibleCards: [String: GridCardSurface]
    public let coverage: CGRect
    fileprivate let animationEpoch: Double
    public let animationEndTime: Double

    public func borrow(_ key: String) -> GridCardSurface? { visibleCards[key] }

    @discardableResult
    public func encode(into buffer: MTLCommandBuffer, target: MTLTexture, viewport: CGRect, fade: Double = 0, lifted: MTLTexture? = nil, background: MTLClearColor? = nil, offset: CGPoint = .zero, time: Double = CACurrentMediaTime(), contentOpacity: Float = 1, decorations: Bool = true, transparent: Bool = false) -> Bool {
        guard target.pixelFormat == .bgra8Unorm_srgb else { return false }
        let clip=viewport.intersection(CGRect(x:0,y:0,width:target.width,height:target.height)).integral
        guard !clip.isEmpty, viewport.width>0, viewport.height>0 else {return false}
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        let grid = MTLClearColorMake(0.013, 0.013, 0.016, 1)
        let backdrop = background ?? grid
        let strength = min(1, max(0, fade))
        pass.colorAttachments[0].clearColor = transparent ? MTLClearColorMake(0, 0, 0, 0) : MTLClearColorMake(
            grid.red + (backdrop.red - grid.red) * strength,
            grid.green + (backdrop.green - grid.green) * strength,
            grid.blue + (backdrop.blue - grid.blue) * strength, 1)
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return false }
        // Metal viewport and scissor use top-left physical pixels.
        encoder.setViewport(MTLViewport(originX:viewport.minX,originY:viewport.minY,
            width:viewport.width,height:viewport.height,znear:0,zfar:1))
        encoder.setScissorRect(MTLScissorRect(x:Int(clip.minX),y:Int(clip.minY),
            width:Int(clip.width),height:Int(clip.height)))
        encoder.setRenderPipelineState(pipeline)
        var pointSize = SIMD2(Float(size.width), Float(size.height))
        encoder.setVertexBytes(&pointSize, length: MemoryLayout<SIMD2<Float>>.stride, index: 1)
        var translation = SIMD2<Float>(Float(offset.x), Float(offset.y))
        var animationTime = Float(time - animationEpoch)
        var presentation = SIMD2<Float>(contentOpacity, decorations ? 1 : 0)
        encoder.setVertexBytes(&translation, length: MemoryLayout<SIMD2<Float>>.stride, index: 2)
        encoder.setFragmentBytes(&animationTime, length: MemoryLayout<Float>.stride, index: 1)
        encoder.setFragmentBytes(&presentation, length: MemoryLayout<SIMD2<Float>>.stride, index: 2)
        if let quadBuffer {
            encoder.setVertexBuffer(quadBuffer, offset: 0, index: 0)
            encoder.setFragmentBuffer(quadBuffer, offset: 0, index: 0)
            for run in runs {
                if let lifted, run.texture === lifted { continue }
                encoder.setFragmentTexture(run.texture ?? placeholder, index: 0)
                // The vertex ID carries the first quad's index without rebinding the buffer.
                encoder.drawPrimitives(type: .triangleStrip, vertexStart: run.firstQuad * 4,
                                       vertexCount: 4, instanceCount: run.count)
            }
        }
        if fade>0 {
            var shade=Quad(box:SIMD4(0,0,pointSize.x,pointSize.y),uv:SIMD4(0,0,1,1),
                             fill:SIMD4(Float(backdrop.red),Float(backdrop.green),Float(backdrop.blue),Float(strength)),style:SIMD4(0,0,0,1))
            translation = .zero
            presentation = SIMD2(1,1)
            encoder.setFragmentBytes(&presentation, length: MemoryLayout<SIMD2<Float>>.stride, index: 2)
            encoder.setVertexBytes(&translation, length: MemoryLayout<SIMD2<Float>>.stride, index: 2)
            encoder.setVertexBytes(&shade,length:MemoryLayout<Quad>.stride,index:0)
            encoder.setFragmentBytes(&shade,length:MemoryLayout<Quad>.stride,index:0)
            encoder.setFragmentTexture(placeholder,index:0)
            encoder.drawPrimitives(type:.triangleStrip,vertexStart:0,vertexCount:4)
        }
        encoder.endEncoding()

        return true
    }
}

public struct GridTypography: Sendable {
    public let nameSize, detailSize, badgeSize: CGFloat
    public init(nameSize: CGFloat = 12, detailSize: CGFloat = 10, badgeSize: CGFloat = 10) {
        self.nameSize = nameSize
        self.detailSize = detailSize
        self.badgeSize = badgeSize
    }
}

@MainActor public final class GridAtlas {
    private let worker: GridAtlasWorker
    public init(device: MTLDevice) { worker = GridAtlasWorker(device: device) }

    private var visibleCards: [String: GridCardSurface] = [:]
    private var generation: UInt64 = 0

    public func prepare(size: CGSize, scale: CGFloat, cells: [GridCell], text: Bool, typography: GridTypography = .init(), coverage: CGRect? = nil) async -> PreparedGrid? {
        guard !Task.isCancelled else { return nil }
        let ticket = generation
        let grid: PreparedGrid? = await withCheckedContinuation { continuation in
            worker.enqueue(size: size, scale: scale, cells: cells, text: text, type: typography, coverage: coverage) { grid, _ in
                continuation.resume(returning: grid)
            }
        }
        guard generation == ticket, !Task.isCancelled else { return nil }
        return grid
    }

    public func accept(_ grid: PreparedGrid) { visibleCards = grid.visibleCards }

    public func borrow(_ key: String) -> GridCardSurface? { visibleCards[key] }

    public func clear(keepingCaptions: Bool = false) {
        generation &+= 1
        visibleCards.removeAll()
        worker.clear(keepingCaptions: keepingCaptions)
    }
}

// Entries, pipeline and counters belong to the serial work queue. Only the locked
// mailbox crosses queues. Upload lanes read the immutable device and their own slots.
// Remove unchecked conformance when the queue state moves behind a checked executor.
private final class GridAtlasWorker: @unchecked Sendable {
    private struct CaptionKey: Hashable {
        var title: String
        var width: Int
        var height: Int
        var scale: CGFloat
        var fontSize: CGFloat
        var isBadge: Bool = false
    }

    private enum TextureKey: Hashable {
        case image(String)
        case caption(CaptionKey)
    }

    private struct Entry {
        let texture: MTLTexture?
        let bytes: Int
        var frame: UInt64
    }

    private let work = DispatchQueue(label: "HomeScreenKit.GridAtlas", qos: .userInitiated)
    private let device: MTLDevice
    init(device: MTLDevice) { self.device = device }

    private var pipeline: MTLRenderPipelineState?
    private lazy var placeholder = device.makeTexture(descriptor: .texture2DDescriptor(
        pixelFormat: .rgba8Unorm, width: 1, height: 1, mipmapped: false
    ))
    private var previousCovers: [String: TextureKey] = [:]
    private var entries: [TextureKey: Entry] = [:]
    private var bytes = 0
    private var frame: UInt64 = 0
    // The entry limit also bounds failed lookups.
    private let byteLimit = 48 * 1024 * 1024
    private let entryLimit = 512

    // M4 Max, 10k/100k native sweeps. Keep the measured three-lane ceiling.
    private let lanes = min(3, max(1, (GridAtlasWorker.sysctlPhysicalCores() ?? 1) / 4))
    private static func sysctlPhysicalCores() -> Int? {
        var value:Int32=0
        var size=MemoryLayout<Int32>.size
        return sysctlbyname("hw.physicalcpu",&value,&size,nil,0)==0 ? Int(value) : nil
    }
    // Each slot has exactly one writer until concurrentPerform joins. Replace with
    // checked value results if the upload loop moves to a task group.
    private final class Upload: @unchecked Sendable {
        let key:TextureKey
        let jpeg:Data?
        let parts: [GridCell]
        let mosaic:CGImage?
        var ready=false
        var texture:MTLTexture?
        init(_ key:TextureKey,_ cell:GridCell) {self.key=key;self.jpeg=cell.jpeg;self.mosaic=cell.mosaic;self.parts=cell.components}
    }
    private func prepare(_ cells:[GridCell]) {
        var keys: Set<TextureKey> = []
        // Lazy collection indices can evaluate compactMap more than once.
        // Deduplicate in one pass before handing immutable slots to the lanes.
        var batch:[Upload]=[]
        for cell in cells {
            let key=TextureKey.image(cell.key)
            guard entries[key]==nil, cell.hasImage, keys.insert(key).inserted else {continue}
            batch.append(Upload(key,cell))
            if batch.count==16 {break}
        }
        let todo=batch
        guard !todo.isEmpty else {return}
        let width=min(lanes,todo.count)
        let deadline=CACurrentMediaTime()+0.006
        // Each lane owns its own indices. Only the submitting queue touches the LRU.
        DispatchQueue.concurrentPerform(iterations:width) { [self] lane in
            for i in stride(from:lane,to:todo.count,by:width) {
                if i>=width && CACurrentMediaTime()>=deadline {break}
                let job=todo[i]
                if let mosaic = job.mosaic { job.texture = upload(mosaic, parts: job.parts) }
                else if let jpeg = job.jpeg { job.texture = image(jpeg) }
                job.ready=true
            }
        }
        for job in todo where job.ready {
            _=cached(job.key){ .some(job.texture) }
        }
    }

    private let shader = """
    #include <metal_stdlib>
    using namespace metal;
    struct Quad { float4 box, uv, fill, style, effects; float4 decoration; };
    struct Vertex { float4 pos [[position]]; float2 uv; uint quadIndex [[flat]]; };
    vertex Vertex atlasV(uint i [[vertex_id]], uint instance [[instance_id]],
                         device const Quad *quads [[buffer(0)]],
                         constant float2 &viewport [[buffer(1)]],
                         constant float2 &offset [[buffer(2)]]) {
        uint quadIndex = (i >> 2) + instance;
        device const Quad &q = quads[quadIndex];
        float2 uv = float2(i & 1, (i >> 1) & 1);
        float2 position = (q.box.xy + offset + uv * q.box.zw) / viewport;
        return {float4(position * float2(2,-2) + float2(-1,1), 0, 1), uv, quadIndex};
    }
    fragment float4 atlasF(Vertex v [[stage_in]], device const Quad *quads [[buffer(0)]],
                           texture2d<float> tex [[texture(0)]],
                           constant float &time [[buffer(1)]],
                           constant float2 &presentation [[buffer(2)]]) {
        device const Quad &q = quads[v.quadIndex];
        constexpr sampler filter(coord::normalized, filter::linear, address::clamp_to_edge);
        if (q.decoration.x > 0 && presentation.y == 0) discard_fragment();
        float4 color = q.fill;
        if (q.style.z == 2) {
            float alpha = tex.sample(filter, v.uv).r * q.fill.a * presentation.x;
            return float4(color.rgb * alpha, alpha);
        }
        float radius = min(q.style.x, min(q.box.z, q.box.w) * 0.5);
        float2 p = (v.uv - 0.5) * q.box.zw;
        float2 d = abs(p) - q.box.zw * 0.5 + radius;
        float distance = length(max(d, 0.0)) + min(max(d.x, d.y), 0.0) - radius;
        float aa = 0.5 / q.style.w;
        float coverage = 1.0 - smoothstep(-aa, aa, distance);
        // Modes ±3 and ±4 are photos with an optional caption veil in the image pass.
        float kind = abs(q.style.z);
        if (kind == 1 || kind >= 3) {
            float2 origin = q.uv.xy, extent = q.uv.zw;
            if (q.effects.x > -1e8) {
                float t = clamp((time-q.effects.x)/0.15, 0.0, 1.0);
                float eased = 1 - (1-t)*(1-t)*(1-t);
                extent /= 1 + 0.035 * eased;
                origin = (1-extent) * mix(float2(0.5), clamp(q.effects.zw, 0.0, 1.0), eased);
            }
            float2 uv = origin + v.uv * extent;
            if (all(uv >= 0.0) && all(uv <= 1.0)) color = float4(tex.sample(filter, uv).rgb * (q.style.z < 0 ? 0.45 : 1.0), 1);
        }
        if (kind >= 3) {
            if (kind >= 4 && presentation.y > 0) {
                float y = (1-v.uv.y)*q.box.w;
                color.rgb *= 0.028 + 0.972 * smoothstep(24.0, min(92.0, q.box.w), y);
            }
            float edge = smoothstep(-1.5/q.style.w, -0.5/q.style.w, distance);
            color.rgb = mix(color.rgb, float3(1), edge * 0.13);
        }
        float stroke = q.style.y;
        if (q.effects.y > -1e8) stroke += 1 - clamp((time-q.effects.y)/0.12, 0.0, 1.0);
        if (stroke > 0.0) {
            float outline = smoothstep(-stroke-aa, -stroke+aa, distance);
            color.rgb = mix(color.rgb, q.style.y > 1.5 ? float3(0.10, 0.38, 1.0) : float3(0.32, 0.43, 0.60), outline);
        }
        // Attachment blending is premultiplied. Apply the fade once to
        // alpha as well as RGB, even when this quad is a solid background.
        return float4(color.rgb, 1.0) * coverage * q.fill.a * presentation.x;
    }
    """

    func clear(keepingCaptions: Bool) {
        let (schedule, pending) = mailbox.withLock { state in
            let pending = state.pending
            state.pending = nil
            if state.clear != .all {
                state.clear = keepingCaptions ? .images : .all
            }
            let schedule = !state.running
            state.running = true
            return (schedule, pending)
        }
        pending?.discard()
        if schedule { scheduleNext() }
    }

    private typealias Preparation = @Sendable () -> Void

    private struct Pending {
        let run: Preparation
        let discard: Preparation
    }

    private enum Clear {
        case images
        case all
    }

    private struct Mailbox {
        var running = false
        var clear: Clear?
        var pending: Pending?
    }

    private let mailbox = OSAllocatedUnfairLock(initialState: Mailbox())

    func enqueue(size: CGSize, scale: CGFloat, cells: [GridCell], text: Bool, type: GridTypography, coverage: CGRect?,
                 completion: @escaping @Sendable (PreparedGrid?, Int) -> Void) {
        let request = Pending(run: { [self] in
            autoreleasepool {
                let grid = makeGrid(size: size, scale: scale, cells: cells, text: text, type: type, coverage: coverage)
                completion(grid, bytes)
            }
        }, discard: { completion(nil, 0) })
        let (schedule, superseded) = mailbox.withLock { state in
            let superseded = state.pending
            state.pending = request
            let schedule = !state.running
            state.running = true
            return (schedule, superseded)
        }
        superseded?.discard()
        if schedule { scheduleNext() }
    }

    private func scheduleNext() {
        work.async { [self] in
            let (clear, request) = mailbox.withLock { state in
                let clear = state.clear
                let request = state.pending
                state.clear = nil
                state.pending = nil
                if clear == nil && request == nil { state.running = false }
                return (clear, request)
            }
            if clear != nil { previousCovers.removeAll() }
            switch clear {
            case .images:
                entries = entries.filter { key, _ in
                    if case .caption = key { return true }
                    return false
                }
                bytes = entries.values.reduce(0) { $0 + $1.bytes }
            case .all:
                entries.removeAll()
                bytes = 0
            case nil:
                break
            }
            request?.run()
            if clear != nil || request != nil { scheduleNext() }
        }
    }

    private func makeGrid(size: CGSize, scale: CGFloat, cells: [GridCell],
                          text: Bool, type: GridTypography, coverage: CGRect?) -> PreparedGrid? {
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0,
              scale.isFinite, scale > 0, let pipeline = renderPipeline(), let placeholder else { return nil }

        frame &+= 1
        let viewport = CGRect(origin: .zero, size: size)
        let renderArea = coverage ?? viewport
        let animationEpoch = CACurrentMediaTime()
        var animationEndTime = 0.0
        var quads: [Quad] = []
        var runs: [QuadRun] = []
        quads.reserveCapacity(cells.count * (text ? 4 : 1))
        runs.reserveCapacity(cells.count)
        func append(_ quad: Quad, texture: MTLTexture?) {
            // Maintain painter order, including overlapping decorations and the lifted card.
            if let last = runs.indices.last, runs[last].texture === texture {
                runs[last].count += 1
            } else {
                runs.append(QuadRun(texture: texture, firstQuad: quads.count, count: 1))
            }
            quads.append(quad)
        }
        var currentCovers: [String: TextureKey] = [:]
        var visibleCards=[String:GridCardSurface]()
        var ready = 0
        // Bound cold texture work per interactive frame. Hits do not consume this budget.
        prepare(cells)
        var captionDeadline: CFTimeInterval?
        var captionAttempts = 0
        var deferred = false
        let fullUV = SIMD4<Float>(0, 0, 1, 1)
        var decorationOpacity: Float = 1
        func solid(_ rect: CGRect, radius: Float, color: SIMD4<Float>) {
            guard rect.width > 0, rect.height > 0 else { return }
            var adjusted = color
            adjusted.w *= decorationOpacity
            append(Quad(box: box(rect), uv: fullUV, fill: adjusted,
                          style: SIMD4(radius, 0, 0, Float(scale)), decoration: SIMD4(1,0,0,0)), texture: nil)
        }
        func textTexture(_ key: CaptionKey, required: Bool) -> MTLTexture? {
            cached(.caption(key), build: {
                let now = CACurrentMediaTime()
                if captionDeadline == nil { captionDeadline = now + 0.006 }
                guard captionAttempts < 16, let captionDeadline, now < captionDeadline else {
                    if required { deferred = true }
                    return nil
                }
                captionAttempts += 1
                return .some(caption(key))
            })
        }
        func label(_ title: String, in rect: CGRect, fontSize: CGFloat, color: SIMD4<Float>, isBadge: Bool = false) {
            guard let key = captionKey(title, in: rect, viewport: renderArea,
                                       scale: scale, fontSize: fontSize, isBadge: isBadge),
                  let texture = textTexture(key, required: rect.intersects(CGRect(origin: .zero, size: size))) else { return }
            let textureRect = CGRect(origin: rect.origin, size: CGSize(
                width: CGFloat(key.width) / scale, height: CGFloat(key.height) / scale
            ))
            append(Quad(box: box(textureRect), uv: fullUV, fill: color,
                          style: SIMD4(0, 0, 2, 1), decoration: SIMD4(1,0,0,0)), texture: texture)
        }
        let primary = SIMD4<Float>(0.76, 0.78, 0.82, 1)
        let secondary = SIMD4<Float>(0.37, 0.40, 0.46, 1)
        for cell in cells {
            decorationOpacity = cell.opacity
            let media = cell.rect
            let decorated = text && !cell.plain
            let photo = cell.photoStyle && !cell.overlay
            let onImage = !cell.caption.isEmpty && media.intersects(cell.caption)
            let inline = photo && cell.cover && (onImage || cell.caption.isEmpty)
            let hasTitle = decorated && onImage && !cell.title.isEmpty && media.height >= 38
            let hasFacts = decorated && media.height >= (hasTitle ? 64 : 38) &&
                (!cell.inlineDetail.isEmpty || (inline && !cell.mediaBadges.isEmpty))
            let veil = photo && (hasTitle || hasFacts)
            let check = !cell.overlay && cell.selected && min(media.width, media.height) >= 60
            if media.width > 0, media.height > 0, media.intersects(renderArea) {
                var texture = !cell.hasImage ? nil : cached(.image(cell.key)) { nil }
                if let texture,!cell.overlay {
                    visibleCards[cell.key]=GridCardSurface(texture:texture,pipeline:pipeline)
                    if media.intersects(viewport) { ready+=1 }
                }
                // Keep the previous image during refinement without counting
                // it as ready or retaining textures outside the bounded LRU.
                if let id = cell.fallbackID, cell.hasImage {
                    if texture != nil { currentCovers[id] = .image(cell.key) }
                    else if let old = previousCovers[id] {
                        texture = cached(old) { nil }
                        currentCovers[id] = old
                    }
                }
                var fill: SIMD4<Float> = cell.folder
                    ? SIMD4(0.019, 0.022, 0.031, 1) : SIMD4(0.023, 0.024, 0.029, 1)
                fill.w=cell.opacity
                let uv = texture.map { imageUV($0, in: media, cell: cell) } ?? fullUV
                let kind: Float = photo ? (veil ? 4 : 3) : 1
                let radius: Float = photo ? (cell.cover ? 14 : 10) : 7
                var effects = Quad.noEffects
                if cell.cover, texture != nil, let hover = cell.hoverMotion {
                    effects.x = Float(hover.start - animationEpoch)
                    effects.z = Float(hover.target.x)
                    effects.w = Float(hover.target.y)
                    animationEndTime = max(animationEndTime, hover.start + 0.15)
                }
                if cell.selected, let start = cell.selectionMotionStart {
                    effects.y = Float(start - animationEpoch)
                    animationEndTime = max(animationEndTime, start + 0.12)
                }
                append(Quad(box: box(media), uv: uv, fill: fill,
                              style: SIMD4(radius, cell.selected ? 3 + cell.selectionPulse : (cell.active ? 1 : 0),
                                           texture == nil ? 0 : (cell.dimmed ? -kind : kind),
                                           Float(scale)), effects: effects), texture: texture)
                if decorated && cell.last && !cell.overlay {
                    let amber = SIMD4<Float>(1,0.52,0.06,1)
                    let band = CGRect(x: media.minX + 6, y: media.minY + 5, width: min(90, media.width - 12), height: 4)
                    if band.width > 0 { solid(band, radius: 2, color: amber) }
                }
                if check && decorated {
                    let mark = CGRect(x: media.maxX-30, y: media.minY+9, width: 21, height: 21)
                    solid(mark.insetBy(dx: -1, dy: -1), radius: 12, color: SIMD4(0.98,0.98,1,1))
                    solid(mark, radius: 11, color: SIMD4(0.005,0.19,0.98,1))
                    label("✓", in: mark, fontSize: 13, color: SIMD4(1,1,1,cell.opacity), isBadge: true)
                }
                if decorated {
                    if cell.folder && texture == nil {
                        let side = min(36, min(media.width, media.height) * 0.5)
                        let x = media.midX - side * 0.5
                        let y = media.midY - side * 0.4
                        let color = SIMD4<Float>(0.15, 0.30, 0.54, 1)
                        solid(CGRect(x: x, y: y, width: side * 0.45, height: side * 0.30),
                              radius: 2, color: color)
                        solid(CGRect(x: x, y: y + side * 0.17, width: side, height: side * 0.62),
                              radius: 3, color: color)
                    }
                    if cell.unseen && media.width >= 18 && media.height >= 18 {
                        solid(CGRect(x: media.maxX - (check ? 43 : 15), y: media.minY + 8, width: 7, height: 7),
                              radius: 3.5, color: SIMD4(0.14, 0.50, 1, 1))
                    }
                    if cell.progress.isFinite && cell.progress > 0 && media.width >= 16 && media.height >= 16 {
                        let track = CGRect(x: media.minX + 5, y: media.maxY - 8,
                                           width: media.width - 10, height: 3)
                        solid(track, radius: 1.5, color: SIMD4(0.035, 0.042, 0.057, 1))
                        let fill = CGRect(x: track.minX, y: track.minY,
                                          width: track.width * min(1, cell.progress), height: track.height)
                        solid(fill, radius: 1.5, color: cell.progress >= 1
                              ? SIMD4(0.09, 0.56, 0.25, 1) : SIMD4(0.09, 0.35, 0.92, 1))
                    }
                }
            }
            guard text && !cell.plain else { continue }
            // Keep the scrim clear of the rounded selection stroke on every side.
            let nameSize = type.nameSize + (photo && onImage && media.width >= 150 ? 2 : 0)
            let titleHeight = nameSize + 6
            let inset: CGFloat = photo ? 9 : 6
            let baseline = media.maxY - (cell.progress > 0 ? 13 : 8)
            let factsHeight = type.detailSize + 7
            let titleRect = onImage ? CGRect(x: media.minX + inset, y: baseline - titleHeight - (hasFacts ? factsHeight : 0),
                                              width: max(0, media.width - 2*inset), height: titleHeight) : cell.caption
            if hasFacts {
                let value = cell.inlineDetail.isEmpty ? cell.mediaBadges.joined(separator: "  ·  ") : cell.inlineDetail
                let rect = CGRect(x: media.minX+9, y: baseline-factsHeight, width: max(0, media.width-18), height: factsHeight)
                if !photo { solid(rect, radius: 5, color: SIMD4(0.005, 0.006, 0.01, 0.89)) }
                label(value, in: rect, fontSize: type.detailSize, color: SIMD4(0.67,0.72,0.79,cell.opacity))
            }
            if !photo && hasTitle {
                solid(titleRect, radius: 5, color: SIMD4(0.005, 0.006, 0.01, 0.74))
            }
            if cell.glassCaption && !cell.title.isEmpty {
                solid(titleRect, radius: 6, color: SIMD4(0.005, 0.006, 0.01, 0.84))
            }
            var titleColor = onImage ? SIMD4<Float>(0.97, 0.97, 0.98, 1) : primary
            if cell.glassCaption { titleColor = SIMD4(0.949, 0.949, 0.969, 1) }
            titleColor.w = cell.opacity
            if !onImage || media.height >= 38 {
                label(cell.title, in: titleRect, fontSize: cell.overlay && media.isEmpty && cell.caption.height >= 32 ? 23 : nameSize, color: titleColor)
            }
            let detail = cell.detail.isEmpty ? cell.folderCount.map { String($0) } ?? "" : cell.detail
            var detailColor = secondary
            detailColor.w = cell.opacity
            label(detail, in: cell.detailRect, fontSize: type.detailSize, color: detailColor)
            guard media.width >= 42, media.height >= 26, media.intersects(renderArea) else { continue }
            var y = media.minY + (cell.last ? 12 : 6)
            let left = media.minX + 6
            let right = media.maxX - (cell.unseen ? 21 : 6) - (check ? 30 : 0)
            let bottom = hasTitle ? titleRect.minY - 4 : baseline - (hasFacts ? factsHeight : 0)
            let badgeWidth = right - left
            let badgeFont = type.badgeSize
            var x = left
            var rowHeight: CGFloat = 0
            if cell.last && media.width >= 108 {
                let size = badgeSize("Last viewed", fontSize: badgeFont, scale: scale)
                if size.width <= badgeWidth && y + size.height <= bottom {
                    let rect = CGRect(origin: CGPoint(x: left, y: y), size: size)
                    solid(rect, radius: 5, color: SIMD4(1,0.53,0.08,1))
                    label("Last viewed", in: rect, fontSize: badgeFont, color: SIMD4(0.02,0.017,0.01,cell.opacity), isBadge: true)
                    y += size.height + 4
                }
            }
            for value in cell.mediaBadges where !inline {
                let size = badgeSize(value, fontSize: badgeFont, scale: scale)
                guard size.width <= badgeWidth else { continue }
                if x + size.width > right {
                    x = left
                    y += rowHeight + 3
                    rowHeight = 0
                }
                guard y + size.height <= bottom else { break }
                let rect = CGRect(origin: CGPoint(x: x, y: y), size: size)
                solid(rect, radius: 4, color: SIMD4(0.007, 0.007, 0.008, 0.82))
                label(value, in: rect, fontSize: badgeFont,
                      color: SIMD4(0.8, 0.82, 0.85, cell.opacity), isBadge: true)
                x += size.width + 4
                rowHeight = max(rowHeight, size.height)
            }
            if rowHeight > 0 { y += rowHeight + 3 }
            func badge(_ title: String, color: SIMD4<Float>) {
                let size = badgeSize(title, fontSize: badgeFont, scale: scale)
                guard y + size.height <= bottom, badgeWidth > 2 * GridBadgeText.padding else { return }
                let rect = CGRect(x: left, y: y, width: min(badgeWidth, size.width), height: size.height)
                solid(rect, radius: 4, color: color)
                label(title, in: rect, fontSize: badgeFont,
                      color: SIMD4(0.91, 0.93, 0.97, cell.opacity), isBadge: true)
                y += size.height + 3
            }

            if cell.paired { badge("Paired", color: SIMD4(0.24, 0.13, 0.44, 1)) }
            if cell.dimmed || !cell.state.isEmpty {
                badge(cell.state.isEmpty ? "Unavailable" : cell.state,
                      color: cell.dimmed ? SIMD4(0.34, 0.14, 0.055, 1) : SIMD4(0.09, 0.12, 0.17, 1))
            }
        }
        if text && !deferred {
            // Use only the remaining caption budget on the offscreen demand
            // already supplied by Native55. Prefetch cannot require another frame.
            let nearby = viewport.insetBy(dx: 0, dy: -viewport.height)
            for cell in cells where !cell.plain && !cell.overlay {
                guard captionAttempts < 16, bytes < byteLimit, entries.count < entryLimit,
                      captionDeadline.map({ CACurrentMediaTime() < $0 }) ?? true else { break }
                if !cell.caption.intersects(viewport),
                   let key = captionKey(cell.title, in: cell.caption, viewport: nearby, scale: scale, fontSize: type.nameSize) {
                    _ = textTexture(key, required: false)
                }
                if !cell.detailRect.intersects(viewport) {
                    let detail = cell.detail.isEmpty ? cell.folderCount.map { String($0) } ?? "" : cell.detail
                    if let key = captionKey(detail, in: cell.detailRect, viewport: nearby, scale: scale, fontSize: type.detailSize) {
                        _ = textTexture(key, required: false)
                    }
                }
            }
        }
        previousCovers = currentCovers
        prune()
        // The immutable grid owns this buffer. Metal also retains it through command completion.
        let quadBuffer = quads.withUnsafeBytes { data -> MTLBuffer? in
            guard !data.isEmpty, let address = data.baseAddress else { return nil }
            return device.makeBuffer(bytes: address, length: data.count, options: .storageModeShared)
        }
        guard quads.isEmpty || quadBuffer != nil else { return nil }
        return PreparedGrid(size: size, readyCount: ready, retainedBytes: bytes,
                              hasDeferredText: deferred, quadBuffer: quadBuffer, runs: runs, pipeline: pipeline,
                              placeholder: placeholder, visibleCards: visibleCards, coverage: renderArea,
                              animationEpoch: animationEpoch, animationEndTime: animationEndTime)
    }

    private func renderPipeline() -> MTLRenderPipelineState? {
        if let pipeline { return pipeline }
        guard let library = try? device.makeLibrary(source: shader, options: nil) else { return nil }
        let config = MTLRenderPipelineDescriptor()
        config.vertexFunction = library.makeFunction(name: "atlasV")
        config.fragmentFunction = library.makeFunction(name: "atlasF")
        let color = config.colorAttachments[0]!
        color.pixelFormat = .bgra8Unorm_srgb
        color.isBlendingEnabled = true
        color.sourceRGBBlendFactor = .one
        color.destinationRGBBlendFactor = .oneMinusSourceAlpha
        color.sourceAlphaBlendFactor = .one
        color.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        pipeline = try? device.makeRenderPipelineState(descriptor: config)
        return pipeline
    }

    private func cached(_ key: TextureKey, build: () -> MTLTexture??) -> MTLTexture? {
        if var entry = entries[key] {
            entry.frame = frame
            entries[key] = entry
            return entry.texture
        }
        // Outer nil defers work to a later frame. Inner nil remembers a failed decode.
        guard let texture = build() else { return nil }
        let cost = texture?.allocatedSize ?? 0
        entries[key] = Entry(texture: texture, bytes: cost, frame: frame)
        bytes += cost
        return texture
    }

    private func prune() {
        guard bytes > byteLimit || entries.count > entryLimit else { return }
        // Keep the caption masks needed by the next grid attempt while
        // allowing older masks and images to compete under the same limits.
        func isCurrentCaption(_ key: TextureKey, _ entry: Entry) -> Bool {
            if case .caption = key { return entry.frame == frame }
            return false
        }
        for (key, entry) in entries.sorted(by: { lhs, rhs in
            let leftCaption = isCurrentCaption(lhs.key, lhs.value)
            let rightCaption = isCurrentCaption(rhs.key, rhs.value)
            if leftCaption != rightCaption { return !leftCaption }
            return lhs.value.frame < rhs.value.frame
        }) {
            entries.removeValue(forKey: key)
            bytes -= entry.bytes
            if bytes <= byteLimit && entries.count <= entryLimit { break }
        }
    }

    private func box(_ rect: CGRect) -> SIMD4<Float> {
        SIMD4(Float(rect.minX), Float(rect.minY), Float(rect.width), Float(rect.height))
    }

    private func imageUV(_ texture: MTLTexture, in rect: CGRect, cell: GridCell) -> SIMD4<Float> {
        cell.textureRegion(imageAspect: Float(texture.width) / Float(texture.height), destination: rect)
    }

    private func image(_ jpeg: Data) -> MTLTexture? {
        let decode = [kCGImageSourceShouldCache: false] as CFDictionary
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 512,
            kCGImageSourceShouldCacheImmediately: true
        ] as CFDictionary
        guard let source = CGImageSourceCreateWithData(jpeg as CFData, decode),
              let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
        return upload(thumbnail)
    }

    private func upload(_ thumbnail: CGImage, parts: [GridCell] = []) -> MTLTexture? {
        // Normalize ImageIO channel order and profile before sampling on the sRGB surface.
        let factor = min(1, 512 / CGFloat(max(thumbnail.width, thumbnail.height)))
        let w = max(1, Int((CGFloat(thumbnail.width) * factor).rounded()))
        let h = max(1, Int((CGFloat(thumbnail.height) * factor).rounded()))
        let format=CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let space=CGColorSpace(name:CGColorSpace.sRGB),
              let context=CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,space:space,bitmapInfo:format),
              let pixels=context.data else {return nil}
        // One atlas entry per card. A montage becomes visible atomically, and
        // shares the upload deadline and pixel budget of a conventional cover.
        if parts.isEmpty {
            context.draw(thumbnail,in:CGRect(x:0,y:0,width:w,height:h))
        } else {
            context.setFillColor(gray: 0.15, alpha: 1)
            context.fill(CGRect(x:0,y:0,width:w,height:h))
            for part in parts {
                guard let image = part.mosaic else { continue }
                let box = CGRect(x: part.rect.minX * CGFloat(w), y: (1-part.rect.maxY) * CGFloat(h),
                                 width: part.rect.width * CGFloat(w), height: part.rect.height * CGFloat(h))
                let sx = box.width / CGFloat(image.width), sy = box.height / CGFloat(image.height)
                let scale = part.cover ? max(sx, sy) : min(sx, sy)
                let width = CGFloat(image.width) * scale, height = CGFloat(image.height) * scale
                context.saveGState()
                context.clip(to: box)
                context.draw(image, in: CGRect(x: box.midX-width/2, y: box.midY-height/2, width: width, height: height))
                context.restoreGState()
            }
        }
        let d=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.bgra8Unorm_srgb,width:w,height:h,mipmapped:false)
        d.usage = .shaderRead
        d.storageMode = .shared
        guard let texture=device.makeTexture(descriptor:d) else {return nil}
        texture.replace(region:MTLRegionMake2D(0,0,w,h),mipmapLevel:0,withBytes:pixels,bytesPerRow:context.bytesPerRow)
        return texture
    }

    private struct BadgeSizeKey: Hashable {
        let title: String
        let fontSize: CGFloat
        let scale: CGFloat
    }
    private var badgeSizes: [BadgeSizeKey: CGSize] = [:]

    private func badgeSize(_ title: String, fontSize: CGFloat, scale: CGFloat) -> CGSize {
        let key = BadgeSizeKey(title: title, fontSize: fontSize, scale: scale)
        if let size = badgeSizes[key] { return size }
        let size = GridBadgeText.size(GridBadgeText.line(title, fontSize: fontSize * scale), fontSize: fontSize, scale: scale)
        if badgeSizes.count >= entryLimit { badgeSizes.removeAll(keepingCapacity: true) }
        badgeSizes[key] = size
        return size
    }

    private func captionKey(_ title: String, in rect: CGRect, viewport: CGRect,
                            scale: CGFloat, fontSize: CGFloat, isBadge: Bool = false) -> CaptionKey? {
        let width = rect.width * scale, height = rect.height * scale
        guard !title.isEmpty, rect.intersects(viewport), width >= 1, height >= 1,
              width <= 4096, height <= 128 else { return nil }
        return CaptionKey(title: title, width: Int(width.rounded()),
                          height: Int(height.rounded()), scale: scale, fontSize: fontSize, isBadge: isBadge)
    }

    private func caption(_ key: CaptionKey) -> MTLTexture? {
        guard let context = CGContext(data: nil, width: key.width, height: key.height, bitsPerComponent: 8,
                                      bytesPerRow: key.width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue),
              let pixels = context.data else { return nil }
        context.clear(CGRect(x: 0, y: 0, width: key.width, height: key.height))
        let size = key.fontSize * key.scale
        func makeLine(_ string: String) -> CTLine {
            GridBadgeText.line(string, fontSize: size)
        }
        let line = makeLine(key.title)
        let padding = key.isBadge ? GridBadgeText.padding : 3
        let width = Double(key.width) - 2 * padding * key.scale
        guard width > 0 else { return nil }
        let rendered: CTLine
        if key.isBadge {
            let ellipsis = makeLine("…")
            if GridBadgeText.inkBounds(line).width <= width + 0.5 {
                rendered = line
            } else if let truncated = CTLineCreateTruncatedLine(line, width, .end, ellipsis) {
                rendered = truncated
            } else {
                rendered = ellipsis
            }
        } else {
            rendered = CTLineCreateTruncatedLine(line, width, .end, makeLine("…")) ?? line
        }
        if key.isBadge {
            context.textPosition = GridBadgeText.origin(rendered, in: CGSize(width: key.width, height: key.height))
        } else {
            var ascent: CGFloat = 0, descent: CGFloat = 0
            CTLineGetTypographicBounds(rendered, &ascent, &descent, nil)
            context.textPosition = CGPoint(x: 3 * key.scale,
                                           y: (CGFloat(key.height) - ascent + descent) * 0.5)
        }
        CTLineDraw(rendered, context)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm,
                                                                  width: key.width, height: key.height,
                                                                  mipmapped: false)
        descriptor.usage = .shaderRead
        guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
        texture.replace(region: MTLRegionMake2D(0, 0, key.width, key.height), mipmapLevel: 0,
                        withBytes: pixels, bytesPerRow: context.bytesPerRow)
        return texture
    }
}
