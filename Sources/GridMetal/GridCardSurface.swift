import Foundation
import Metal

// Immutable references to one already rendered card. No JPEG decode or readback.
/// Texture uploads finish before publication. Consumers must only sample the
/// texture. Remove this unchecked boundary when MTLTexture is Sendable.
public struct GridCardSurface: @unchecked Sendable {
    public let texture: MTLTexture
    let pipeline: MTLRenderPipelineState
    public func encode(_ frame:CGRect, crop:CGRect, target:MTLTexture, commands:MTLCommandBuffer, preserve:Bool=false, opacity: Float = 1, background: MTLClearColor? = nil)->Bool {
        guard target.pixelFormat == .bgra8Unorm_srgb, !frame.isEmpty, !crop.isEmpty else {return false}
        let pass=MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture=target
        pass.colorAttachments[0].loadAction = preserve ? .load : .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor=background ?? MTLClearColorMake(0.007,0.0075,0.0097,1)
        guard let encoder=commands.makeRenderCommandEncoder(descriptor:pass) else {return false}
        let quad=[SIMD4<Float>(Float(crop.minX),Float(crop.minY),Float(crop.width),Float(crop.height)),
                  SIMD4<Float>(Float((crop.minX-frame.minX)/frame.width),Float((crop.minY-frame.minY)/frame.height),Float(crop.width/frame.width),Float(crop.height/frame.height)),
                  SIMD4<Float>(0,0,0,opacity),SIMD4<Float>(0,0,1,1), SIMD4<Float>(repeating: -1e9), SIMD4<Float>.zero]
        var size=SIMD2(Float(target.width),Float(target.height))
        encoder.setRenderPipelineState(pipeline)
        quad.withUnsafeBytes { raw in
            encoder.setVertexBytes(raw.baseAddress!,length:raw.count,index:0)
            encoder.setFragmentBytes(raw.baseAddress!,length:raw.count,index:0)
        }
        encoder.setVertexBytes(&size,length:MemoryLayout.size(ofValue:size),index:1)
        var offset = SIMD2<Float>.zero
        var time: Float = 0
        encoder.setVertexBytes(&offset, length: MemoryLayout<SIMD2<Float>>.stride, index: 2)
        encoder.setFragmentBytes(&time, length: MemoryLayout<Float>.stride, index: 1)
        var presentation = SIMD2<Float>(1,1)
        encoder.setFragmentBytes(&presentation, length: MemoryLayout<SIMD2<Float>>.stride, index: 2)
        encoder.setFragmentTexture(texture,index:0)
        encoder.drawPrimitives(type:.triangleStrip,vertexStart:0,vertexCount:4)
        encoder.endEncoding()
        return true
    }
}
