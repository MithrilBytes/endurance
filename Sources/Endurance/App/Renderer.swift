import AppKit
import EnduranceKit
@preconcurrency import Metal
import MetalKit
import Oracle
import QuartzCore
import simd

/// Runs the four passes once per vsync and owns the interactive state.
/// Delegate callbacks arrive on the main thread; they hop onto the main
/// actor.
@MainActor
final class Renderer: NSObject, MTKViewDelegate, InputHandler {
    private struct Soak {
        let start: Double
        let seconds: Double
        var finishing = false
    }

    private struct ZoomSample {
        let scale: Double
        let luminance: Double
    }

    private struct ZoomSoak {
        var leg = 0
        var samples: [ZoomSample] = []
        var finishing = false
        static let legs = 6
    }

    private let context: GpuContext
    private let view: StarfieldView
    private var configuration: Configuration
    private var streamer: Streamer
    private var cascadeStream: CascadeStream
    private let starPass: StarPass
    private let presentPass: PresentPass
    private let capture: Capture
    private let hudRenderer: HudRenderer
    private var rig: CameraRig
    private var stats = FrameStats()
    private var paused = false
    private var hudVisible = true
    private var debugView = false
    private var screenshotRequested = false
    private var previousFrameTime: Double?
    private var recentCommandBuffers: [MTLCommandBuffer] = []
    private var hdr: MTLTexture?
    private var debugBuffer: MTLBuffer?
    private var pick: SIMD3<Double>?
    private var lastPickTime = 0.0
    private var soak: Soak?
    private var zoomSoak: ZoomSoak?
    private let quitPath: QuitPath
    private let inflight = DispatchSemaphore(value: 3)
    private let zoomSamples = ZoomSampleStore()

    init(context: GpuContext, view: StarfieldView, options: Options) {
        self.context = context
        self.view = view
        configuration = options.configuration
        quitPath = options.quitPath
        if let refusal = context.budget.refusal(bytes: configuration.bytes,
                                                describing: "Preset \(configuration.preset.rawValue)") {
            Exit.operational(refusal)
        }
        view.colorPixelFormat = .bgra8Unorm_srgb
        view.depthStencilPixelFormat = .invalid
        view.preferredFramesPerSecond = configuration.fpsCap
        view.isPaused = false
        view.enableSetNeedsDisplay = false
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)

        streamer = Streamer(context: context, configuration: configuration)
        cascadeStream = CascadeStream(context: context, configuration: configuration)
        starPass = StarPass(context: context)
        presentPass = PresentPass(context: context, pixelFormat: view.colorPixelFormat)
        capture = Capture(context: context, presentPass: presentPass, pixelFormat: view.colorPixelFormat)
        hudRenderer = HudRenderer(device: context.device)
        let spawn = Spawn.position(configuration: configuration)
        rig = CameraRig(mode: configuration.cameraMode, position: spawn, scale: 40)
        if let seconds = options.soakSeconds {
            soak = Soak(start: CACurrentMediaTime(), seconds: seconds)
            stats.recording = true
        }
        if options.zoomSoak {
            var soak = ZoomSoak()
            soak.leg = 0
            zoomSoak = soak
            stats.recording = true
            rig = CameraRig(mode: .map, position: spawn, scale: 65536)
        }
        super.init()
    }

    // MARK: MTKViewDelegate

    nonisolated func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        MainActor.assumeIsolated { hdr = nil }
    }

    nonisolated func draw(in view: MTKView) {
        MainActor.assumeIsolated { render() }
    }

    private func ensureTarget(width: Int, height: Int) -> MTLTexture {
        if let hdr, hdr.width == width, hdr.height == height { return hdr }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: StarPass.pixelFormat,
                                                                  width: width, height: height,
                                                                  mipmapped: zoomSoak != nil)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .private
        let texture = context.makeTexture(descriptor, label: "hdr")
        hdr = texture
        return texture
    }

    /// Star visibility across the zoom cutoff: radiance fades over the last
    /// LOD_FADE_FRAC before STARS_CUTOFF_PC while the cascade's star
    /// exclusion relaxes in mirror, so the handoff conserves light.
    private var starFade: Double {
        let cutoff = StarConstants.starsCutoffPc.value
        return 1 - Cascade.ramp(rig.scale.current,
                                from: cutoff * (1 - StarConstants.lodFadeFrac.value), to: cutoff)
    }

    private func render() {
        let now = CACurrentMediaTime()
        stats.recordFrame(now: now, previous: previousFrameTime)
        let dt = min(now - (previousFrameTime ?? now), 0.1)
        previousFrameTime = now
        for buffer in recentCommandBuffers where buffer.status == .completed {
            stats.recordGpu(seconds: buffer.gpuEndTime - buffer.gpuStartTime)
        }
        recentCommandBuffers.removeAll { $0.status == .completed || $0.status == .error }

        stepZoomSoak()
        if !paused {
            var axis = view.axis(now: now)
            if soak != nil { axis = SIMD3(0, 0, 1) }
            if axis != SIMD3(0, 0, 0) {
                rig.translate(axis: axis, dt: dt, boost: soak != nil || view.boost)
            }
            rig.step(dt: dt, pick: pick)
        }
        streamer.tick(cameraPosition: rig.position, viewScale: rig.scale.current)
        cascadeStream.tick(cameraPosition: rig.position)

        inflight.wait()
        guard let drawable = view.currentDrawable, let pass = view.currentRenderPassDescriptor else {
            inflight.signal()
            return
        }
        let width = drawable.texture.width
        let height = drawable.texture.height
        let target = ensureTarget(width: width, height: height)
        let projection = rig.projectionMatrix(aspect: Float(width) / Float(height))
        let uniforms = FrameUniforms.make(
            viewProjection: projection * rig.viewMatrix(),
            starFade: streamer.paused ? 0 : starFade,
            cascadeDelta: SIMD3<Float>(cascadeStream.rebuildCamera - rig.position),
            exclusionRadius: Double(configuration.viewRadius) * StarConstants.cellPc.value,
            pixelsPerRadian: FrameUniforms.pixelsPerRadian(viewportHeight: height,
                                                           fovYDegrees: StarConstants.fovYDegrees.value),
            mode: configuration.mode)

        var debugCount = 0
        if debugView {
            debugCount = buildDebugBuffer()
        }
        let commandBuffer = context.makeCommandBuffer(label: "frame")
        starPass.encode(commandBuffer, target: target, streamer: streamer, cascadeStream: cascadeStream,
                        cameraPosition: rig.position, uniforms: uniforms,
                        debugSectors: debugView ? debugBuffer : nil, debugCount: debugCount)
        if zoomSoak != nil {
            encodeLuminanceProbe(commandBuffer, hdr: target, scale: rig.scale.current)
        }
        let scale = view.window?.backingScaleFactor ?? 2
        let hudTexture = hudVisible ? hudRenderer.texture(for: Hud.lines(hudState()), scale: scale) : nil
        presentPass.encode(commandBuffer, pass: pass, hdr: target, hudTexture: hudTexture,
                           targetWidth: width, targetHeight: height)
        if screenshotRequested {
            screenshotRequested = false
            let finishing = soak?.finishing ?? false
            capture.encodeScreenshot(commandBuffer, hdr: target) { url in
                Task { @MainActor in
                    Console.line(url.map { "screenshot \($0.path)" } ?? "screenshot failed to write")
                    if finishing { self.quit() }
                }
            }
        }
        commandBuffer.present(drawable)
        let semaphore = inflight
        commandBuffer.addCompletedHandler { _ in semaphore.signal() }
        commandBuffer.commit()
        recentCommandBuffers.append(commandBuffer)

        if var run = soak, !run.finishing, now - run.start >= run.seconds {
            run.finishing = true
            soak = run
            for line in stats.summary(seconds: now - run.start, targetFps: configuration.fpsCap) {
                Console.line(line)
            }
            judgeSoak(seconds: now - run.start)
            screenshotRequested = true
        }
    }

    /// The soak golden's bars: p99 under one 120 Hz period, arena occupancy
    /// drift bounded.
    private func judgeSoak(seconds: Double) {
        guard let golden = loadGolden("soak") else { return }
        let p99 = stats.percentile(0.99) * 1000
        let used = Double(streamer.arena.usedBytes)
        let expected = Double(streamer.liveStarCount * 16)
        let drift = expected > 0 ? abs(used - expected) / expected : 0
        let passed = p99 < golden.parameter("p99Ms") && drift < golden.parameter("arenaDrift")
        Console.line(String(format: "soak golden: p99 %.2f ms against %.1f, arena drift %.4f against %.2f: %@",
                            p99, golden.parameter("p99Ms"), drift, golden.parameter("arenaDrift"),
                            passed ? "pass" : "fail"))
        if !passed { exitCodeOnQuit = 1 }
    }

    private var exitCodeOnQuit: Int32 = 0

    // MARK: Zoom soak

    /// Three scripted round trips between the zoom clamps in map mode.
    private func stepZoomSoak() {
        guard var run = zoomSoak, !run.finishing else { return }
        let targets = [StarConstants.zoomClampMin.value * 5, StarConstants.zoomClampMax.value]
        let target = targets[run.leg % 2 == 0 ? 0 : 1]
        if rig.scale.target != target {
            rig.scale.retarget(target)
        }
        if abs(log(rig.scale.current / target)) < 0.02 {
            run.leg += 1
            if run.leg >= ZoomSoak.legs {
                run.finishing = true
                zoomSoak = run
                finishZoomSoak()
                return
            }
        }
        zoomSoak = run
    }

    private func encodeLuminanceProbe(_ commandBuffer: MTLCommandBuffer, hdr: MTLTexture, scale: Double) {
        guard hdr.mipmapLevelCount > 1, let blit = commandBuffer.makeBlitCommandEncoder() else { return }
        let top = hdr.mipmapLevelCount - 1
        let probe = context.makeBuffer(bytes: 8, label: "luminance probe", shared: true)
        blit.generateMipmaps(for: hdr)
        blit.copy(from: hdr, sourceSlice: 0, sourceLevel: top, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
                  sourceSize: MTLSize(width: 1, height: 1, depth: 1),
                  to: probe, destinationOffset: 0, destinationBytesPerRow: 8, destinationBytesPerImage: 8)
        blit.endEncoding()
        let store = zoomSamples
        commandBuffer.addCompletedHandler { _ in
            let halves = probe.contents().assumingMemoryBound(to: Float16.self)
            let luminance = 0.2126729 * Double(halves[0]) + 0.7151522 * Double(halves[1]) + 0.0721750 * Double(halves[2])
            store.append(scale: scale, luminance: luminance)
        }
    }

    private func finishZoomSoak() {
        recentCommandBuffers.last?.waitUntilCompleted()
        for line in stats.summary(seconds: 0, targetFps: configuration.fpsCap) {
            Console.line(line)
        }
        let samples = zoomSamples.drain()
        var worstStep = 0.0
        for i in 1..<max(samples.count, 2) where i < samples.count {
            let a = samples[i - 1], b = samples[i]
            // Detrend the inverse square falloff of the whole sky with the
            // pivot distance, which is the view scale in map mode; what
            // remains is lod discontinuity. Only meaningful once the pivot
            // is far enough that the sky is far field.
            guard a.scale > 50, b.scale > 50, a.luminance > 1e-9 else { continue }
            let detrended = b.luminance * (b.scale * b.scale) / (a.scale * a.scale)
            worstStep = max(worstStep, abs(detrended - a.luminance) / a.luminance)
        }
        let p99 = stats.percentile(0.99) * 1000
        var passed = true
        if let golden = loadGolden("zoom_soak") {
            passed = p99 < golden.parameter("p99Ms") && worstStep < golden.parameter("luminanceStep")
            Console.line(String(format: "zoom_soak golden: p99 %.2f ms against %.1f, worst step %.4f against %.2f: %@",
                                p99, golden.parameter("p99Ms"), worstStep, golden.parameter("luminanceStep"),
                                passed ? "pass" : "fail"))
        }
        exit(passed ? 0 : 1)
    }

    private func loadGolden(_ name: String) -> Golden? {
        guard let json = ShaderSource.golden(name) else { return nil }
        return try? Golden.load(json: json)
    }

    // MARK: Frame helpers

    private func buildDebugBuffer() -> Int {
        let count = streamer.live.count
        guard count > 0 else { return 0 }
        let bytes = count * 16
        if debugBuffer == nil || debugBuffer!.length < bytes {
            debugBuffer = context.makeBuffer(bytes: max(bytes, 4096), label: "sector bounds", shared: true)
        }
        let cell = StarConstants.cellPc.value
        let pointer = debugBuffer!.contents().assumingMemoryBound(to: SIMD4<Float>.self)
        for (index, sector) in streamer.live.values.enumerated() {
            let origin = SIMD3(Double(sector.coordinate.x), Double(sector.coordinate.y),
                               Double(sector.coordinate.z)) * cell - rig.position
            pointer[index] = SIMD4(Float(origin.x), Float(origin.y), Float(origin.z), Float(sector.lambda))
        }
        return count
    }

    private func hudState() -> HudState {
        HudState(seedString: configuration.seedString,
                 preset: configuration.preset.rawValue,
                 mode: configuration.mode.rawValue,
                 camera: rig.mode.rawValue,
                 viewScale: rig.scale.current,
                 position: rig.position,
                 fps: stats.fps,
                 cpuMilliseconds: stats.cpuDisplayed * 1000,
                 gpuMilliseconds: stats.gpuDisplayed * 1000,
                 liveSectors: streamer.live.count,
                 liveStars: streamer.liveStarCount,
                 queueDepth: streamer.queueDepth,
                 arenaUsed: UInt64(streamer.arena.usedBytes),
                 arenaCapacity: UInt64(streamer.arena.capacity),
                 cascadeSplats: cascadeStream.splatCount,
                 streamingPaused: streamer.paused,
                 paused: paused)
    }

    /// End a soak through the requested path. The key paths inject a real
    /// event so the responder chain runs exactly as it does for a person.
    private func quit() {
        if exitCodeOnQuit != 0 {
            Exit.fail("soak golden failed", code: exitCodeOnQuit)
        }
        let app = NSApplication.shared
        switch quitPath {
        case .direct:
            app.terminate(nil)
        case .escape, .menu:
            let escape = quitPath == .escape
            let characters = escape ? "\u{1B}" : "q"
            guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: escape ? [] : [.command],
                                               timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: view.window?.windowNumber ?? 0, context: nil,
                                               characters: characters, charactersIgnoringModifiers: characters,
                                               isARepeat: false, keyCode: escape ? 53 : 12) else {
                Exit.operational("Could not synthesize the \(quitPath.rawValue) key event.")
            }
            Console.line("quitting through \(quitPath.rawValue)")
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                Exit.fail("The \(self.quitPath.rawValue) quit path did not end the program within two seconds.", code: 1)
            }
            app.sendEvent(event)
        }
    }

    /// Wait for in flight work so the process exits with nothing queued.
    func shutdown() {
        view.isPaused = true
        view.delegate = nil
        recentCommandBuffers.last?.waitUntilCompleted()
    }

    // MARK: Picking

    private func pickRay(cursor: CGPoint?) -> (origin: SIMD3<Double>, direction: SIMD3<Double>) {
        let bounds = view.bounds
        let cx = cursor.map { Double($0.x / max(bounds.width, 1)) * 2 - 1 } ?? 0
        let cy = cursor.map { Double($0.y / max(bounds.height, 1)) * 2 - 1 } ?? 0
        let tanHalf = tan(StarConstants.fovYDegrees.value * .pi / 360)
        let aspect = Double(bounds.width / max(bounds.height, 1))
        let direction = simd_normalize(rig.forward + rig.right * (cx * tanHalf * aspect) + rig.up * (cy * tanHalf))
        return (rig.position, direction)
    }

    private func updatePick(cursor: CGPoint?, now: Double) {
        guard now - lastPickTime > 0.15 else { return }
        lastPickTime = now
        let ray = pickRay(cursor: cursor)
        pick = Picking.pick(origin: ray.origin, direction: ray.direction, streamer: streamer,
                            cascadeCells: cascadeStream.cells, viewScale: rig.scale.current)
    }

    // MARK: InputHandler

    func keyPressed(_ key: Key) {
        switch key {
        case .escape:
            NSApplication.shared.terminate(nil)
        case .space:
            paused.toggle()
        case .reseed:
            reseed()
        case .screenshot:
            screenshotRequested = true
        case .hud:
            hudVisible.toggle()
        case .debug:
            debugView.toggle()
        case .modeToggle:
            updatePick(cursor: view.cursor, now: CACurrentMediaTime() + 1)
            rig.toggleMode(pick: pick)
        case .focus:
            updatePick(cursor: view.cursor, now: CACurrentMediaTime() + 1)
            if let pick { rig.focus(on: pick) }
        }
    }

    func dragged(deltaX: Float, deltaY: Float) {
        rig.drag(deltaX: Double(deltaX), deltaY: Double(deltaY))
    }

    func scrolled(delta: Float, cursor: CGPoint?) {
        // A detent is about forty scroll points; zooming in re-aims at the
        // pick under the cursor.
        let notches = Double(delta) / 40
        rig.scale.detents(notches)
        if notches > 0 {
            updatePick(cursor: cursor, now: CACurrentMediaTime())
        }
    }

    private func reseed() {
        var generator = SystemRandomNumberGenerator()
        let seed = String(format: "%08x", UInt32.random(in: 0..<UInt32.max, using: &generator))
        configuration.seedString = seed
        recentCommandBuffers.last?.waitUntilCompleted()
        streamer = Streamer(context: context, configuration: configuration)
        cascadeStream = CascadeStream(context: context, configuration: configuration)
        let spawn = Spawn.position(configuration: configuration)
        rig = CameraRig(mode: rig.mode, position: spawn, scale: rig.scale.current)
        pick = nil
        Console.line("seed \(seed)")
    }
}

/// Collects zoom soak luminance probes off the main thread.
final class ZoomSampleStore: @unchecked Sendable {
    private let lock = NSLock()
    private var samples: [(scale: Double, luminance: Double)] = []

    func append(scale: Double, luminance: Double) {
        lock.lock()
        samples.append((scale, luminance))
        lock.unlock()
    }

    func drain() -> [(scale: Double, luminance: Double)] {
        lock.lock()
        defer { lock.unlock() }
        return samples
    }
}
