import EnduranceKit
import Foundation
import Metal
import Oracle
import simd

/// `endurance validate`: runs every golden the live GPU can be held to and
/// prints a table. Exit 0 when all pass, 1 when any fails, 2 on an
/// operational error. The soak goldens run through --soak and --zoom-soak,
/// which judge themselves.
@MainActor
enum Validate {
    struct Row {
        let golden: Golden
        let measured: String
        let passed: Bool
    }

    static let order = ["flux", "cascade", "parity", "lod_step"]

    static func run(_ options: Options) -> Never {
        let context = GpuContext()
        var rows: [Row] = []
        for name in order {
            let golden = load(name)
            switch name {
            case "flux": rows.append(flux(golden, context: context))
            case "cascade": rows.append(cascade(golden, context: context))
            case "parity": rows.append(parity(golden, context: context, options: options))
            case "lod_step": rows.append(lodStep(golden, context: context))
            default: break
            }
        }
        print(rows: rows, device: context.device.name)
        exit(rows.allSatisfy(\.passed) ? 0 : 1)
    }

    static func load(_ name: String) -> Golden {
        guard let json = ShaderSource.golden(name) else {
            Exit.operational("Golden \(name) is missing from the embedded resources.")
        }
        do {
            return try Golden.load(json: json)
        } catch {
            Exit.operational("Golden \(name) does not parse: \(error.localizedDescription)")
        }
    }

    static func pad(_ text: String, _ width: Int) -> String {
        text.count >= width ? text : text + String(repeating: " ", count: width - text.count)
    }

    static func print(rows: [Row], device: String) {
        Console.line("validate on \(device), gen version \(StarConstants.genVersion.value)")
        Console.line(pad("golden", 12) + pad("measured", 34) + pad("bar", 14) + "result")
        for row in rows {
            Console.line(pad(row.golden.name, 12) + pad(row.measured, 34)
                         + pad(row.golden.toleranceDescription, 14) + (row.passed ? "pass" : "fail"))
        }
    }

    /// Copy a render target to host memory.
    static func readback(_ texture: MTLTexture, context: GpuContext, bytesPerPixel: Int) -> MTLBuffer {
        let bytes = texture.width * texture.height * bytesPerPixel
        let buffer = context.makeBuffer(bytes: bytes, label: "validate readback", shared: true)
        let commandBuffer = context.makeCommandBuffer(label: "validate readback")
        guard let blit = commandBuffer.makeBlitCommandEncoder() else {
            Exit.operational("Metal could not create the validate blit encoder.")
        }
        blit.copy(from: texture, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
                  sourceSize: MTLSize(width: texture.width, height: texture.height, depth: 1),
                  to: buffer, destinationOffset: 0, destinationBytesPerRow: texture.width * bytesPerPixel,
                  destinationBytesPerImage: bytes)
        blit.endEncoding()
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()
        return buffer
    }

    /// The flux golden: one star through the real pipeline at four
    /// distances; integrated frame luminance must match K L over d squared.
    static func flux(_ golden: Golden, context: GpuContext) -> Row {
        let size = Int(golden.parameter("size"))
        let luminosity = golden.parameter("luminosity")
        let starPass = StarPass(context: context, pixelFormat: .rgba32Float)
        let vertex = StarVertex(px: 0, py: 0, pz: 0, cr: 1, cg: 1, cb: 1,
                                log2Luminosity: Float16(log2(luminosity)), flags: 0)
        let buffer = context.makeBuffer(bytes: 16, label: "flux star", shared: true)
        withUnsafeBytes(of: vertex) { buffer.contents().copyMemory(from: $0.baseAddress!, byteCount: 16) }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba32Float,
                                                                  width: size, height: size, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .private
        let target = context.makeTexture(descriptor, label: "flux target")
        let projection = CameraRig(mode: .flight, position: SIMD3(0, 0, 0), scale: 40).projectionMatrix(aspect: 1)
        var worst = 0.0
        for distance in [10.0, 20.0, 40.0, 80.0] {
            let uniforms = FrameUniforms.make(viewProjection: projection, starFade: 1,
                                              cascadeDelta: SIMD3(0, 0, 0), exclusionRadius: 0,
                                              pixelsPerRadian: FrameUniforms.pixelsPerRadian(
                                                viewportHeight: size, fovYDegrees: StarConstants.fovYDegrees.value),
            mode: .uniform)
            let commandBuffer = context.makeCommandBuffer(label: "flux")
            starPass.encodeRaw(commandBuffer, target: target, vertices: buffer, count: 1,
                               origin: SIMD4(0, 0, Float(-distance), 0), uniforms: uniforms)
            commandBuffer.commit()
            commandBuffer.waitUntilCompleted()
            let pixels = readback(target, context: context, bytesPerPixel: 16)
            let floats = pixels.contents().assumingMemoryBound(to: Float.self)
            var luminance = 0.0
            for i in 0..<(size * size) {
                luminance += 0.2126729 * Double(floats[i * 4]) + 0.7151522 * Double(floats[i * 4 + 1])
                    + 0.0721750 * Double(floats[i * 4 + 2])
            }
            let expected = StarConstants.kExposure.value * luminosity / (distance * distance)
            worst = max(worst, abs(luminance - expected) / expected)
        }
        return Row(golden: golden, measured: String(format: "worst relative error %.5f", worst),
                   passed: golden.passes(worst))
    }

    /// The cascade golden: the packed splat buffer the draw consumes against
    /// the oracle's analytic radiance.
    static func cascade(_ golden: Golden, context: GpuContext) -> Row {
        let configuration = Configuration(preset: .small, seedString: "andromeda", mode: .web,
                                          cameraMode: .flight, fpsCap: 60)
        let stream = CascadeStream(context: context, configuration: configuration)
        let camera = SIMD3(5000.0, -3000.0, 800.0)
        stream.fill(cameraPosition: camera)
        let field = DensityField(mode: configuration.mode, seed: configuration.seed)
        let cells = Cascade.cells(field: field, camera: camera)
        let sampleCount = Int(golden.parameter("cells"))
        let stride = max(cells.count / sampleCount, 1)
        let packed = stream.activeBuffer.contents().assumingMemoryBound(to: Float.self)
        var worst = 0.0
        var index = 0
        while index < cells.count {
            let cell = cells[index]
            let gpuPower = Double(packed[index * 6 + 4])
            let oracle = Cascade.power(field: field, level: cell.level, cell: cell.cell)
            if oracle > 0 {
                worst = max(worst, abs(gpuPower - oracle) / oracle)
            }
            index += stride
        }
        return Row(golden: golden, measured: String(format: "max relative difference %.2e", worst),
                   passed: golden.passes(worst))
    }

    /// The parity golden: GPU faces against the CPU oracle rasterizer.
    static func parity(_ golden: Golden, context: GpuContext, options: Options) -> Row {
        let configuration = Configuration(preset: .small, seedString: "andromeda", mode: .web,
                                          cameraMode: .flight, fpsCap: 60)
        let universe = Universe(configuration: configuration, context: context)
        let position = SIMD3(0.0, 800.0, 0.0)
        universe.prepare(at: position)
        let size = Int(golden.parameter("face"))
        let block = Int(golden.parameter("block"))
        let blocks = size / block
        var worst = 0.0
        var unstableCount = 0
        var compared = 0
        for face in 0..<6 {
            let rendered = universe.renderFace(face, at: position, size: size, pixelFormat: .rgba32Float)
            let pixels = readback(rendered, context: context, bytesPerPixel: 16)
            let floats = pixels.contents().assumingMemoryBound(to: Float.self)
            let oracle = OracleBake.face(face, universe: universe, position: position, size: size)
            let peak = oracle.image.max() ?? 1
            // Block sums: point sprite hardware interpolates point_coord at
            // limited subpixel precision, which jitters single fragments of
            // narrow Gaussians by percents; summed over a block the jitter
            // cancels and what remains is radiometry.
            for by in 0..<blocks {
                for bx in 0..<blocks {
                    var gpuSum = SIMD3<Double>(repeating: 0)
                    var cpuSum = SIMD3<Double>(repeating: 0)
                    var risk = 0.0
                    for dy in 0..<block {
                        for dx in 0..<block {
                            let i = (by * block + dy) * size + bx * block + dx
                            gpuSum += SIMD3(Double(floats[i * 4]), Double(floats[i * 4 + 1]), Double(floats[i * 4 + 2]))
                            cpuSum += SIMD3(oracle.image[i * 3], oracle.image[i * 3 + 1], oracle.image[i * 3 + 2])
                            risk += oracle.edgeRisk[i]
                        }
                    }
                    let floor = peak * Double(block * block) * 1e-3
                    // A block where knife edge fragments could carry the
                    // difference is excluded and counted; see the method.
                    if risk > max(cpuSum.max(), floor) * golden.tolerance * 0.5 {
                        unstableCount += 1
                        continue
                    }
                    compared += 1
                    for channel in 0..<3 {
                        worst = max(worst, abs(gpuSum[channel] - cpuSum[channel]) / max(cpuSum[channel], floor))
                    }
                }
            }
        }
        let unstableFraction = Double(unstableCount) / Double(max(unstableCount + compared, 1))
        return Row(golden: golden,
                   measured: String(format: "max block relative %.2e, %.1f%% edge", worst, unstableFraction * 100),
                   passed: golden.passes(worst) && unstableFraction < 0.05)
    }

    /// The lod_step golden: march the camera through the uniform field and
    /// watch for luminance steps as cascade levels swap.
    static func lodStep(_ golden: Golden, context: GpuContext) -> Row {
        let configuration = Configuration(preset: .small, seedString: "andromeda", mode: .uniform,
                                          cameraMode: .flight, fpsCap: 60)
        let stream = CascadeStream(context: context, configuration: configuration)
        let starPass = StarPass(context: context, pixelFormat: .rgba32Float)
        let streamer = Streamer(context: context, configuration: configuration)
        let size = Int(golden.parameter("size"))
        let steps = Int(golden.parameter("steps"))
        let from = golden.parameter("fromPc")
        let to = golden.parameter("toPc")
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba32Float,
                                                                  width: size, height: size, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .private
        let target = context.makeTexture(descriptor, label: "lod step")
        let projection = CameraRig(mode: .flight, position: SIMD3(0, 0, 0), scale: 40).projectionMatrix(aspect: 1)
        let direction = simd_normalize(SIMD3(1.0, 0.62, 0.34))
        var previous = 0.0
        var worst = 0.0
        for step in 0...steps {
            let distance = from * pow(to / from, Double(step) / Double(steps))
            let camera = direction * distance
            stream.fill(cameraPosition: camera)
            let uniforms = FrameUniforms.make(viewProjection: projection, starFade: 0,
                                              cascadeDelta: SIMD3(0, 0, 0), exclusionRadius: 0,
                                              pixelsPerRadian: FrameUniforms.pixelsPerRadian(
                                                viewportHeight: size, fovYDegrees: StarConstants.fovYDegrees.value),
            mode: .uniform)
            let commandBuffer = context.makeCommandBuffer(label: "lod step")
            starPass.encode(commandBuffer, target: target, streamer: streamer, cascadeStream: stream,
                            cameraPosition: camera, uniforms: uniforms)
            commandBuffer.commit()
            commandBuffer.waitUntilCompleted()
            let pixels = readback(target, context: context, bytesPerPixel: 16)
            let floats = pixels.contents().assumingMemoryBound(to: Float.self)
            var luminance = 0.0
            for i in 0..<(size * size) {
                luminance += 0.2126729 * Double(floats[i * 4]) + 0.7151522 * Double(floats[i * 4 + 1])
                    + 0.0721750 * Double(floats[i * 4 + 2])
            }
            if step > 0, previous > 1e-9 {
                worst = max(worst, abs(luminance - previous) / previous)
            }
            previous = luminance
        }
        // A dark march means the render broke; it must not pass vacuously.
        if previous < 1e-9 {
            return Row(golden: golden, measured: "no luminance reached the probe", passed: false)
        }
        return Row(golden: golden, measured: String(format: "worst luminance step %.4f", worst),
                   passed: golden.passes(worst))
    }
}
