import Metal
import Oracle
import simd

/// Uniforms shared with Shaders/Common.h; the layouts must match.
public struct FrameUniforms: Sendable {
    public var viewProjection: float4x4
    /// x: star point size in drawable pixels, y: unused, z: star sigma in
    /// drawable pixels, w: star fade across the zoom cutoff.
    public var psf: SIMD4<Float>
    /// xyz: cascade rebuild camera minus current camera, w: star exclusion
    /// radius in parsecs.
    public var cascadeDelta: SIMD4<Float>
    /// x: pixels per radian at the viewport center, y: near cascade gain,
    /// z: far cascade gain for the active field mode, w: the target's pixel
    /// area relative to the display, which rescales per pixel radiance when
    /// the cascade renders at reduced resolution.
    public var screen: SIMD4<Float>

    /// Pixels per radian for a viewport of the given height at the given
    /// vertical field of view in degrees.
    public static func pixelsPerRadian(viewportHeight: Int, fovYDegrees: Double) -> Double {
        Double(viewportHeight) / (2 * tan(fovYDegrees * .pi / 360))
    }

    /// The cascade exposure pair for a field mode: the spiral is an island
    /// exposed for its surface brightness, the space filling fields are
    /// exposed down so their Olbers integral reads as glow instead of white.
    public static func cascadeGains(mode: FieldMode) -> (near: Double, far: Double) {
        switch mode {
        case .spiral:
            return (StarConstants.spiralNearGain.value, StarConstants.spiralFarGain.value)
        case .web, .uniform:
            return (StarConstants.cascadeNearGain.value, StarConstants.cascadeFarGain.value)
        }
    }

    public static func make(viewProjection: float4x4, starFade: Double,
                            cascadeDelta: SIMD3<Float>, exclusionRadius: Double,
                            pixelsPerRadian: Double, mode: FieldMode) -> FrameUniforms {
        let sigma = StarConstants.psfSigmaPx.value
        let pointSize = StarConstants.psfSupportSigmas.value * sigma
        let gains = cascadeGains(mode: mode)
        return FrameUniforms(
            viewProjection: viewProjection,
            psf: SIMD4(Float(pointSize), 0, Float(sigma), Float(starFade)),
            cascadeDelta: SIMD4(cascadeDelta.x, cascadeDelta.y, cascadeDelta.z, Float(exclusionRadius)),
            screen: SIMD4(Float(pixelsPerRadian), Float(gains.near), Float(gains.far), 1))
    }
}

/// Pass 3: draws every live star and cascade splat additively into the HDR
/// target, and the sector bounds when the debug view is on. It draws; it
/// never measures.
@MainActor
public final class StarPass {
    public static let pixelFormat = MTLPixelFormat.rgba16Float

    private let stars: MTLRenderPipelineState
    private let cascade: MTLRenderPipelineState
    private let debug: MTLRenderPipelineState
    private let context: GpuContext
    /// Per frame sector origin tables, one per frame in flight.
    private var originsRing: [MTLBuffer] = []
    private var ringIndex = 0

    public init(context: GpuContext, pixelFormat: MTLPixelFormat = StarPass.pixelFormat) {
        self.context = context
        func pipeline(_ label: String, vertex: String, fragment: String, blending: Bool) -> MTLRenderPipelineState {
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.label = label
            descriptor.vertexFunction = context.function("star.metal", vertex, preciseMath: true)
            descriptor.fragmentFunction = context.function("star.metal", fragment, preciseMath: true)
            let attachment = descriptor.colorAttachments[0]!
            attachment.pixelFormat = pixelFormat
            if blending {
                attachment.isBlendingEnabled = true
                attachment.rgbBlendOperation = .add
                attachment.alphaBlendOperation = .add
                attachment.sourceRGBBlendFactor = .one
                attachment.destinationRGBBlendFactor = .one
                attachment.sourceAlphaBlendFactor = .one
                attachment.destinationAlphaBlendFactor = .one
            }
            return context.renderPipeline(descriptor)
        }
        stars = pipeline("stars", vertex: "starVertex", fragment: "starFragment", blending: true)
        cascade = pipeline("cascade", vertex: "cascadeVertex", fragment: "starFragment", blending: true)
        debug = pipeline("sector bounds", vertex: "debugVertex", fragment: "debugFragment", blending: true)
    }

    /// One draw per live sector out of the shared arena, then one draw for
    /// the whole cascade. Sector origins arrive camera relative, computed in
    /// double on the way in, the floating origin discipline.
    /// `cascadeTarget` renders the far cascade into its own, typically
    /// quarter resolution, target: the cascade is smooth glow with sigmas of
    /// tens of pixels, and its overlapping footprints are pure fill rate, so
    /// resolution is free to trade away. Nil draws it into `target`, the
    /// bake and validate path.
    public func encode(_ commandBuffer: MTLCommandBuffer, target: MTLTexture,
                       streamer: Streamer, cascadeStream: CascadeStream?,
                       cameraPosition: SIMD3<Double>, uniforms: FrameUniforms,
                       cascadeTarget: MTLTexture? = nil,
                       debugSectors: MTLBuffer? = nil, debugCount: Int = 0) {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else {
            Exit.operational("Metal could not create the star render encoder.")
        }
        encoder.label = "stars"
        var frame = uniforms
        let cell = StarConstants.cellPc.value
        if uniforms.psf.w > 0 {
            // Lexicographic sector order: additive blending rounds in
            // submission order, and bit reproducible renders are the
            // contract, so dictionary order is not acceptable here.
            let sectors = streamer.live.values.filter { $0.count > 0 }.sorted {
                ($0.coordinate.x, $0.coordinate.y, $0.coordinate.z)
                    < ($1.coordinate.x, $1.coordinate.y, $1.coordinate.z)
            }
            if !sectors.isEmpty {
                let bytes = sectors.count * MemoryLayout<SIMD4<Float>>.stride
                if originsRing.count < 3 || originsRing[0].length < bytes {
                    originsRing = (0..<3).map { _ in
                        context.makeBuffer(bytes: max(bytes, 16384), label: "sector origins", shared: true)
                    }
                }
                ringIndex = (ringIndex + 1) % originsRing.count
                let origins = originsRing[ringIndex]
                let table = origins.contents().assumingMemoryBound(to: SIMD4<Float>.self)
                for (slot, sector) in sectors.enumerated() {
                    let origin = SIMD3(Double(sector.coordinate.x), Double(sector.coordinate.y),
                                       Double(sector.coordinate.z)) * cell - cameraPosition
                    table[slot] = SIMD4(Float(origin.x), Float(origin.y), Float(origin.z),
                                        Float(streamer.fade(of: sector, camera: cameraPosition)))
                }
                encoder.setRenderPipelineState(stars)
                encoder.setVertexBuffer(streamer.arena.buffer, offset: 0, index: 0)
                encoder.setVertexBytes(&frame, length: MemoryLayout<FrameUniforms>.stride, index: 1)
                encoder.setFragmentBytes(&frame, length: MemoryLayout<FrameUniforms>.stride, index: 1)
                encoder.setVertexBuffer(origins, offset: 0, index: 2)
                for (slot, sector) in sectors.enumerated() {
                    encoder.drawPrimitives(type: .point, vertexStart: sector.range.offset / 16,
                                           vertexCount: sector.count, instanceCount: 1, baseInstance: slot)
                }
            }
        }
        if let cascadeStream, cascadeStream.splatCount > 0, cascadeTarget == nil {
            let octree = cascadeStream.frameUniforms(currentCamera: cameraPosition).packedBytes()
            encoder.setRenderPipelineState(cascade)
            encoder.setVertexBuffer(cascadeStream.activeBuffer, offset: 0, index: 0)
            encoder.setVertexBytes(&frame, length: MemoryLayout<FrameUniforms>.stride, index: 1)
            encoder.setFragmentBytes(&frame, length: MemoryLayout<FrameUniforms>.stride, index: 1)
            encoder.setVertexBytes(octree, length: octree.count, index: 3)
            encoder.drawPrimitives(type: .point, vertexStart: 0, vertexCount: cascadeStream.splatCount)
        }
        encodeDebug(encoder, uniforms: &frame, debugSectors: debugSectors, debugCount: debugCount)
        encoder.endEncoding()

        if let cascadeTarget {
            let cascadePass = MTLRenderPassDescriptor()
            cascadePass.colorAttachments[0].texture = cascadeTarget
            cascadePass.colorAttachments[0].loadAction = .clear
            cascadePass.colorAttachments[0].storeAction = .store
            cascadePass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
            guard let low = commandBuffer.makeRenderCommandEncoder(descriptor: cascadePass) else {
                Exit.operational("Metal could not create the cascade render encoder.")
            }
            low.label = "cascade"
            guard let cascadeStream, cascadeStream.splatCount > 0 else {
                // The clear alone: the present pass composites this target
                // unconditionally, and an uninitialized texture is garbage.
                low.endEncoding()
                return
            }
            var scaled = uniforms
            let ratio = Float(cascadeTarget.height) / Float(target.height)
            scaled.screen.x *= ratio
            // A low resolution pixel covers 1 over ratio squared display
            // pixels; dividing the radiance keeps the composite correct.
            scaled.screen.w = ratio * ratio
            let octree = cascadeStream.frameUniforms(currentCamera: cameraPosition).packedBytes()
            low.setRenderPipelineState(cascade)
            low.setVertexBuffer(cascadeStream.activeBuffer, offset: 0, index: 0)
            low.setVertexBytes(&scaled, length: MemoryLayout<FrameUniforms>.stride, index: 1)
            low.setFragmentBytes(&scaled, length: MemoryLayout<FrameUniforms>.stride, index: 1)
            low.setVertexBytes(octree, length: octree.count, index: 3)
            low.drawPrimitives(type: .point, vertexStart: 0, vertexCount: cascadeStream.splatCount)
            low.endEncoding()
        }
    }

    private func encodeDebug(_ encoder: MTLRenderCommandEncoder, uniforms frame: inout FrameUniforms,
                             debugSectors: MTLBuffer?, debugCount: Int) {
        if let debugSectors, debugCount > 0 {
            encoder.setRenderPipelineState(debug)
            encoder.setVertexBuffer(debugSectors, offset: 0, index: 0)
            encoder.setVertexBytes(&frame, length: MemoryLayout<FrameUniforms>.stride, index: 1)
            encoder.drawPrimitives(type: .line, vertexStart: 0, vertexCount: 24, instanceCount: debugCount)
        }
    }

    /// Draw raw star vertices from any buffer, for the flux golden and other
    /// synthetic probes.
    public func encodeRaw(_ commandBuffer: MTLCommandBuffer, target: MTLTexture,
                          vertices: MTLBuffer, count: Int, origin: SIMD4<Float>, uniforms: FrameUniforms) {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else {
            Exit.operational("Metal could not create the raw star encoder.")
        }
        encoder.label = "raw stars"
        var frame = uniforms
        var relative = origin
        // The origin's w is the streaming fade; raw draws are mature.
        relative.w = 1
        encoder.setRenderPipelineState(stars)
        encoder.setVertexBuffer(vertices, offset: 0, index: 0)
        encoder.setVertexBytes(&frame, length: MemoryLayout<FrameUniforms>.stride, index: 1)
        encoder.setFragmentBytes(&frame, length: MemoryLayout<FrameUniforms>.stride, index: 1)
        encoder.setVertexBytes(&relative, length: 16, index: 2)
        encoder.drawPrimitives(type: .point, vertexStart: 0, vertexCount: count)
        encoder.endEncoding()
    }
}
