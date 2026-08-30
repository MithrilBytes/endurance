import Foundation
import Metal
import Oracle
import simd

/// The library seam: the same universe the window flies, as an object
/// gargantua can hold. A seed is a complete save file; the bake renders the
/// sky from a world position as a cubemap for escaped rays, and the same
/// draw machinery backs the interactive renderer.
@MainActor
public final class Universe {
    public let context: GpuContext
    public let configuration: Configuration
    public let streamer: Streamer
    public let cascadeStream: CascadeStream
    public let starPass: StarPass
    private var passesByFormat: [MTLPixelFormat: StarPass] = [:]

    public init(configuration: Configuration, context: GpuContext? = nil) {
        let context = context ?? GpuContext()
        self.context = context
        self.configuration = configuration
        if let refusal = context.budget.refusal(bytes: configuration.bytes,
                                                describing: "Preset \(configuration.preset.rawValue)") {
            Exit.operational(refusal)
        }
        streamer = Streamer(context: context, configuration: configuration)
        cascadeStream = CascadeStream(context: context, configuration: configuration)
        starPass = StarPass(context: context)
    }

    public convenience init(seed: String, mode: FieldMode, preset: Preset = .standard) {
        self.init(configuration: Configuration(preset: preset, seedString: seed, mode: mode,
                                               cameraMode: .flight, fpsCap: 60))
    }

    /// Maps a gargantua camera position in geometrized units to a starfield
    /// position. Zero treats the background as at infinity; a nonzero
    /// exchange rate buys parallax during dolly at the cost of rebakes.
    public nonisolated static func bakePosition(gargantuaCamera: SIMD3<Double>) -> SIMD3<Double> {
        gargantuaCamera * StarConstants.parallaxPcPerUnit.value
    }

    /// Cube face bases in the Metal cubemap convention: forward, up, right
    /// per face index +x, -x, +y, -y, +z, -z.
    public nonisolated static let faceBases: [(forward: SIMD3<Double>, up: SIMD3<Double>, right: SIMD3<Double>)] = [
        (SIMD3(1, 0, 0), SIMD3(0, -1, 0), SIMD3(0, 0, -1)),
        (SIMD3(-1, 0, 0), SIMD3(0, -1, 0), SIMD3(0, 0, 1)),
        (SIMD3(0, 1, 0), SIMD3(0, 0, 1), SIMD3(1, 0, 0)),
        (SIMD3(0, -1, 0), SIMD3(0, 0, -1), SIMD3(1, 0, 0)),
        (SIMD3(0, 0, 1), SIMD3(0, -1, 0), SIMD3(1, 0, 0)),
        (SIMD3(0, 0, -1), SIMD3(0, -1, 0), SIMD3(-1, 0, 0)),
    ]

    /// The face's rotation only view projection: 90 degree square frustum.
    public nonisolated static func faceViewProjection(_ face: Int) -> float4x4 {
        let basis = faceBases[face]
        let r = SIMD3<Float>(basis.right)
        let u = SIMD3<Float>(basis.up)
        let f = SIMD3<Float>(basis.forward)
        let view = float4x4(columns: (
            SIMD4(r.x, u.x, -f.x, 0),
            SIMD4(r.y, u.y, -f.y, 0),
            SIMD4(r.z, u.z, -f.z, 0),
            SIMD4(0, 0, 0, 1)))
        let far: Float = 2e9
        let near: Float = 0.01
        let range = far - near
        let projection = float4x4(columns: (
            SIMD4(1, 0, 0, 0),
            SIMD4(0, 1, 0, 0),
            SIMD4(0, 0, -far / range, -1),
            SIMD4(0, 0, -far * near / range, 0)))
        return projection * view
    }

    /// Fill the streamed set and the cascade around a position, the
    /// synchronous offline path shared by bakes and stills.
    public func prepare(at position: SIMD3<Double>) {
        streamer.fill(around: position)
        cascadeStream.fill(cameraPosition: position)
    }

    /// Frame uniforms for a bake face at the given view projection: 90
    /// degree frustum, so pixels per radian is half the face size.
    public func bakeUniforms(viewProjection: float4x4, faceSize: Int) -> FrameUniforms {
        FrameUniforms.make(viewProjection: viewProjection, starFade: 1,
                           cascadeDelta: SIMD3(0, 0, 0),
                           exclusionRadius: Double(configuration.viewRadius) * StarConstants.cellPc.value,
                           pixelsPerRadian: FrameUniforms.pixelsPerRadian(viewportHeight: faceSize, fovYDegrees: 90),
            mode: configuration.mode)
    }

    /// Render one cube face into a 2D texture. `prepare(at:)` must have run
    /// for this position.
    public func renderFace(_ face: Int, at position: SIMD3<Double>, size: Int,
                           pixelFormat: MTLPixelFormat = .rgba16Float,
                           includeStars: Bool = true, includeCascade: Bool = true) -> MTLTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: pixelFormat, width: size, height: size, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .private
        let target = context.makeTexture(descriptor, label: "bake face \(face)")
        let commandBuffer = context.makeCommandBuffer(label: "bake face")
        let uniforms = bakeUniforms(viewProjection: Universe.faceViewProjection(face), faceSize: size)
        let pass: StarPass
        if pixelFormat == StarPass.pixelFormat {
            pass = starPass
        } else if let cached = passesByFormat[pixelFormat] {
            pass = cached
        } else {
            pass = StarPass(context: context, pixelFormat: pixelFormat)
            passesByFormat[pixelFormat] = pass
        }
        var faceUniforms = uniforms
        if !includeStars { faceUniforms.psf.w = 0 }
        pass.encode(commandBuffer, target: target, streamer: streamer,
                    cascadeStream: includeCascade ? cascadeStream : nil,
                    cameraPosition: position, uniforms: faceUniforms)
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()
        return target
    }

    /// The bake: a six face RGBA16F cubemap of the sky as seen from a world
    /// position. gargantua samples it for escaped rays and rebakes when its
    /// camera crosses a sector boundary.
    public func bakeCubemap(at position: SIMD3<Double>, faceSize: Int) -> MTLTexture {
        prepare(at: position)
        let descriptor = MTLTextureDescriptor.textureCubeDescriptor(pixelFormat: .rgba16Float, size: faceSize, mipmapped: false)
        descriptor.usage = [.shaderRead]
        descriptor.storageMode = .private
        let cube = context.makeTexture(descriptor, label: "sky cubemap")
        for face in 0..<6 {
            let rendered = renderFace(face, at: position, size: faceSize)
            let commandBuffer = context.makeCommandBuffer(label: "bake blit")
            guard let blit = commandBuffer.makeBlitCommandEncoder() else {
                Exit.operational("Metal could not create the bake blit encoder.")
            }
            blit.copy(from: rendered, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
                      sourceSize: MTLSize(width: faceSize, height: faceSize, depth: 1),
                      to: cube, destinationSlice: face, destinationLevel: 0,
                      destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0))
            blit.endEncoding()
            commandBuffer.commit()
            commandBuffer.waitUntilCompleted()
        }
        return cube
    }
}
