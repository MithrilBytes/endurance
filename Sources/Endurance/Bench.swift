import EnduranceKit
import Foundation
import Metal
import Oracle
import simd

/// `endurance bench`: times the passes on the spawn scene, prints a verdict
/// and writes a dated JSON report in gargantua's format. Each GPU timing is
/// one command buffer waited to completion, so nothing overlaps.
@MainActor
enum Bench {
    struct Timing {
        let mean: Double
        let median: Double
        let maximum: Double

        init(_ samples: [Double]) {
            let sorted = samples.sorted()
            mean = samples.isEmpty ? 0 : samples.reduce(0, +) / Double(samples.count)
            median = sorted.isEmpty ? 0 : sorted[sorted.count / 2]
            maximum = sorted.last ?? 0
        }

        var json: [String: Double] {
            ["mean_ms": mean * 1000, "p50_ms": median * 1000, "max_ms": maximum * 1000]
        }
    }

    static let outputWidth = 1920
    static let outputHeight = 1080
    static let warmup = 5
    static let iterations = 30

    static func timeGpu(context: GpuContext, _ encode: (MTLCommandBuffer) -> Void) -> Timing {
        var samples: [Double] = []
        for i in 0..<(warmup + iterations) {
            let commandBuffer = context.makeCommandBuffer(label: "bench")
            encode(commandBuffer)
            commandBuffer.commit()
            commandBuffer.waitUntilCompleted()
            if i >= warmup { samples.append(commandBuffer.gpuEndTime - commandBuffer.gpuStartTime) }
        }
        return Timing(samples)
    }

    static func run(_ options: Options) -> Never {
        let configuration = options.configuration
        let universe = Universe(configuration: configuration)
        let context = universe.context
        let spawn = Spawn.position(configuration: configuration)
        Console.line("streaming \(configuration.liveSectorCount) sectors at preset \(configuration.preset.rawValue)")
        universe.prepare(at: spawn)
        let stars = universe.streamer.liveStarCount

        // Pass 1, stream: pure CPU sector generation, per sector.
        let field = DensityField(mode: configuration.mode, seed: configuration.seed)
        let clock = ContinuousClock()
        var streamSamples: [Double] = []
        let benchSectors = 30
        for i in 0..<benchSectors {
            let coordinate = SIMD3<Int64>(1000 + Int64(i), 77, -300)
            let elapsed = clock.measure {
                _ = SectorGenerator.generate(seed: configuration.seed, coordinate: coordinate,
                                             field: field, massFloor: configuration.massFloor)
            }
            streamSamples.append(Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) * 1e-18)
        }

        // Pass 2, upload: the memcpy into shared storage.
        let sample = SectorGenerator.generate(seed: configuration.seed, coordinate: SIMD3(1000, 77, -300),
                                              field: field, massFloor: configuration.massFloor)
        let scratch = context.makeBuffer(bytes: max(sample.vertices.count * 16, 16), label: "bench upload", shared: true)
        var uploadSamples: [Double] = []
        for _ in 0..<iterations {
            let elapsed = clock.measure {
                sample.vertices.withUnsafeBytes { source in
                    if source.count > 0 {
                        scratch.contents().copyMemory(from: source.baseAddress!, byteCount: source.count)
                    }
                }
            }
            uploadSamples.append(Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) * 1e-18)
        }

        // Passes 3 and 4 on the GPU at the output size.
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: StarPass.pixelFormat,
                                                                  width: outputWidth, height: outputHeight, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .private
        let hdr = context.makeTexture(descriptor, label: "bench hdr")
        let presentDescriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb,
                                                                         width: outputWidth, height: outputHeight, mipmapped: false)
        presentDescriptor.usage = [.renderTarget]
        presentDescriptor.storageMode = .private
        let presented = context.makeTexture(presentDescriptor, label: "bench present")
        let lowDescriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: StarPass.pixelFormat,
                                                                     width: outputWidth / 4, height: outputHeight / 4,
                                                                     mipmapped: false)
        lowDescriptor.usage = [.renderTarget, .shaderRead]
        lowDescriptor.storageMode = .private
        let cascadeHdr = context.makeTexture(lowDescriptor, label: "bench cascade")
        let rig = CameraRig(mode: .flight, position: spawn, scale: 40)
        let projection = rig.projectionMatrix(aspect: Float(outputWidth) / Float(outputHeight))
        let uniforms = FrameUniforms.make(
            viewProjection: projection * rig.viewMatrix(),
            starFade: 1,
            cascadeDelta: SIMD3<Float>(universe.cascadeStream.rebuildCamera - spawn),
            exclusionRadius: Double(configuration.viewRadius) * StarConstants.cellPc.value,
            pixelsPerRadian: FrameUniforms.pixelsPerRadian(viewportHeight: outputHeight,
                                                           fovYDegrees: StarConstants.fovYDegrees.value),
            mode: configuration.mode)
        let presentPass = PresentPass(context: context, pixelFormat: .bgra8Unorm_srgb)

        Console.line("timing \(iterations) iterations per pass after \(warmup) warmups, \(stars) stars, \(outputWidth) by \(outputHeight)")
        var passes: [String: Timing] = [:]
        passes["stream"] = Timing(streamSamples)
        passes["upload"] = Timing(uploadSamples)
        passes["draw"] = timeGpu(context: context) { commandBuffer in
            universe.starPass.encode(commandBuffer, target: hdr, streamer: universe.streamer,
                                     cascadeStream: universe.cascadeStream, cameraPosition: spawn,
                                     uniforms: uniforms, cascadeTarget: cascadeHdr)
        }
        passes["draw_stars"] = timeGpu(context: context) { commandBuffer in
            universe.starPass.encode(commandBuffer, target: hdr, streamer: universe.streamer,
                                     cascadeStream: nil, cameraPosition: spawn, uniforms: uniforms)
        }
        passes["present"] = timeGpu(context: context) { commandBuffer in
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = presented
            pass.colorAttachments[0].loadAction = .dontCare
            pass.colorAttachments[0].storeAction = .store
            presentPass.encode(commandBuffer, pass: pass, hdr: hdr, cascade: cascadeHdr, hudTexture: nil,
                               targetWidth: outputWidth, targetHeight: outputHeight)
        }
        for (name, timing) in passes.sorted(by: { $0.key < $1.key }) {
            Console.line(String(format: "%-8s mean %7.3f ms  p50 %7.3f ms  max %7.3f ms",
                                (name as NSString).utf8String!, timing.mean * 1000, timing.median * 1000, timing.maximum * 1000))
        }
        let frame = passes["draw"]!.mean + passes["present"]!.mean
        let verdict = String(format: "stream %.2f ms per sector on the worker, draw %.2f ms and present %.2f ms per frame; a 120 Hz period is 8.3 ms and the gpu frame costs %.2f ms",
                             passes["stream"]!.mean * 1000, passes["draw"]!.mean * 1000,
                             passes["present"]!.mean * 1000, frame * 1000)
        Console.line(verdict)

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        formatter.timeZone = TimeZone(identifier: "UTC")
        let stamp = formatter.string(from: Date())
        var report: [String: Any] = [:]
        report["version"] = Program.version
        report["date"] = stamp
        report["device"] = context.device.name
        report["os"] = ProcessInfo.processInfo.operatingSystemVersionString
        report["preset"] = configuration.preset.rawValue
        report["mode"] = configuration.mode.rawValue
        report["seed"] = configuration.seedString
        report["stars"] = stars
        report["sectors"] = universe.streamer.live.count
        report["cascade_splats"] = universe.cascadeStream.splatCount
        report["output"] = [outputWidth, outputHeight]
        report["iterations"] = iterations
        report["passes"] = passes.mapValues { $0.json }
        report["verdict"] = verdict
        let directory = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appending(path: "bench/results")
        let url = directory.appending(path: "\(stamp).json")
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let data = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: url)
        } catch {
            Exit.operational("Could not write the bench report to \(url.path): \(error.localizedDescription)")
        }
        Console.line("report \(url.path)")
        exit(0)
    }
}
