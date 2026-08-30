import EnduranceKit
import Foundation
import Metal
import Oracle
import simd

/// `endurance --still out.png`: an offline render at any size. The default
/// vantage is the spawn filament; --at, --look and --scale reframe it, and a
/// scale past the star cutoff renders the far field the way the map camera
/// would see it.
@MainActor
enum Still {
    static func render(_ options: Options, path: String) -> Never {
        let configuration = options.configuration
        let universe = Universe(configuration: configuration)
        let context = universe.context
        let extra = UInt64(options.width) * UInt64(options.height) * 16
        if let refusal = context.budget.refusal(bytes: configuration.bytes + extra,
                                                describing: "A \(options.width) by \(options.height) still at preset \(configuration.preset.rawValue)") {
            Exit.operational(refusal)
        }
        let spawn = options.at ?? (configuration.mode == .uniform
            ? SIMD3(0, 0, 0)
            : Spawn.position(configuration: configuration))
        let cutoff = StarConstants.starsCutoffPc.value
        let starFade = 1 - Cascade.ramp(options.scale, from: cutoff * (1 - StarConstants.lodFadeFrac.value), to: cutoff)
        if starFade > 0 {
            Console.line("streaming \(configuration.liveSectorCount) sectors around \(Int(spawn.x)) \(Int(spawn.y)) \(Int(spawn.z)) pc")
            universe.prepare(at: spawn)
        } else {
            universe.cascadeStream.fill(cameraPosition: spawn)
        }
        Console.line("\(universe.streamer.liveStarCount) stars live, \(universe.cascadeStream.splatCount) cascade splats, \(universe.streamer.droppedForSpace) sectors dropped for space")

        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: StarPass.pixelFormat,
                                                                  width: options.width, height: options.height, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .private
        let target = context.makeTexture(descriptor, label: "still")
        var rig = CameraRig(mode: .flight, position: spawn, scale: options.scale)
        if let look = options.look {
            rig.yaw = look.yaw
            rig.pitch = look.pitch
        }
        let projection = rig.projectionMatrix(aspect: Float(options.width) / Float(options.height))
        let uniforms = FrameUniforms.make(
            viewProjection: projection * rig.viewMatrix(),
            starFade: starFade,
            cascadeDelta: SIMD3<Float>(universe.cascadeStream.rebuildCamera - spawn),
            exclusionRadius: Double(configuration.viewRadius) * StarConstants.cellPc.value,
            pixelsPerRadian: FrameUniforms.pixelsPerRadian(viewportHeight: options.height,
                                                           fovYDegrees: StarConstants.fovYDegrees.value),
            mode: configuration.mode)
        let commandBuffer = context.makeCommandBuffer(label: "still")
        universe.starPass.encode(commandBuffer, target: target, streamer: universe.streamer,
                                 cascadeStream: universe.cascadeStream, cameraPosition: spawn, uniforms: uniforms)
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()

        let presentPass = PresentPass(context: context, pixelFormat: .bgra8Unorm_srgb)
        let capture = Capture(context: context, presentPass: presentPass, pixelFormat: .bgra8Unorm_srgb)
        let url = URL(fileURLWithPath: path)
        guard capture.write(hdr: target, to: url) else {
            Exit.operational("Could not write the still to \(url.path).")
        }
        Console.line("still \(url.path)")
        exit(0)
    }
}
