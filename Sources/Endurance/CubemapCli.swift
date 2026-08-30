import EnduranceKit
import Foundation
import Metal
import Oracle

/// `endurance --cubemap out/ --face N --at x,y,z`: bakes the six sky faces
/// from a world position and writes tone mapped PNG previews. The HDR bake
/// itself is the EnduranceKit API gargantua consumes in process.
@MainActor
enum CubemapCli {
    static func render(_ options: Options, directory: String) -> Never {
        let configuration = options.configuration
        let universe = Universe(configuration: configuration)
        let at = options.at ?? SIMD3(0, 0, 0)
        Console.line("baking \(options.faceSize) square faces at \(at.x), \(at.y), \(at.z) pc")
        universe.prepare(at: options.at ?? SIMD3(0, 0, 0))
        let presentPass = PresentPass(context: universe.context, pixelFormat: .bgra8Unorm_srgb)
        let capture = Capture(context: universe.context, presentPass: presentPass, pixelFormat: .bgra8Unorm_srgb)
        let base = URL(fileURLWithPath: directory)
        do {
            try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        } catch {
            Exit.operational("Could not create \(base.path): \(error.localizedDescription)")
        }
        for face in 0..<6 {
            let rendered = universe.renderFace(face, at: at, size: options.faceSize)
            let url = base.appending(path: "face-\(face).png")
            guard capture.write(hdr: rendered, to: url) else {
                Exit.operational("Could not write \(url.path).")
            }
            Console.line(url.path)
        }
        exit(0)
    }
}
