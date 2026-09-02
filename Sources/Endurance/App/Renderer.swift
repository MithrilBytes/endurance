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
        /// The worst wanted sector coverage seen after the fill in warmup;
        /// the stars keep displaying claim, as a number.
        var minCoverage = 1.0
    }

    private struct ZoomSample {
        let scale: Double
        let luminance: Double
    }

    private struct ZoomSoak {
        var leg = 0
        var targetLog = log(StarConstants.zoomClampMax.value)
        var samples: [ZoomSample] = []
        var finishing = false
        static let legs = 6
        /// e-folds of view scale per second; slow enough that every fade
        /// band spans many frames.
        static let logRate = 1.5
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
    private var cascadeHdr: MTLTexture?
    private var probeTarget: MTLTexture?
    private var probePresent: PresentPass?
    private var debugBuffers: [MTLBuffer] = []
    private var debugRing = 0
    private var pick: SIMD3<Double>?
    private var lastPickTime = 0.0
    private var hudLines: [String] = []
    private var lastHudUpdate = 0.0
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
        MainActor.assumeIsolated {
            hdr = nil
            cascadeHdr = nil
        }
    }

    nonisolated func draw(in view: MTKView) {
        MainActor.assumeIsolated { render() }
    }

    private func ensureTargets(width: Int, height: Int) -> (hdr: MTLTexture, cascade: MTLTexture) {
        if let hdr, let cascadeHdr, hdr.width == width, hdr.height == height {
            return (hdr, cascadeHdr)
        }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: StarPass.pixelFormat,
                                                                  width: width, height: height,
                                                                  mipmapped: zoomSoak != nil)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .private
        let texture = context.makeTexture(descriptor, label: "hdr")
        // The cascade is smooth glow; a quarter of the resolution costs
        // nothing visible and sixteen times less fill.
        let low = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: StarPass.pixelFormat,
                                                           width: max(width / 4, 1), height: max(height / 4, 1),
                                                           mipmapped: zoomSoak != nil)
        low.usage = [.renderTarget, .shaderRead]
        low.storageMode = .private
        let cascadeTexture = context.makeTexture(low, label: "cascade hdr")
        hdr = texture
        cascadeHdr = cascadeTexture
        return (texture, cascadeTexture)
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
        if var run = soak, !run.finishing, now - run.start > run.seconds * 0.2 {
            let coverage = 1 - Double(streamer.queueDepth) / Double(configuration.liveSectorCount)
            run.minCoverage = min(run.minCoverage, coverage)
            soak = run
        }

        // Waiting for a drawable or for the GPU to drain is scheduling, not
        // work; the frame cost excludes it.
        let beforeWait = CACurrentMediaTime()
        inflight.wait()
        guard let drawable = view.currentDrawable, let pass = view.currentRenderPassDescriptor else {
            inflight.signal()
            return
        }
        let afterWait = CACurrentMediaTime()
        let width = drawable.texture.width
        let height = drawable.texture.height
        // The HDR targets render at window point resolution and the present
        // pass takes them to the drawable, gargantua's posture: fill rate
        // goes into stars, not into pixels the tone map will average anyway.
        let backing = max(Int(view.window?.backingScaleFactor ?? 2), 1)
        let targets = ensureTargets(width: max(width / backing, 1), height: max(height / backing, 1))
        let target = targets.hdr
        let projection = rig.projectionMatrix(aspect: Float(width) / Float(height))
        let uniforms = FrameUniforms.make(
            viewProjection: projection * rig.viewMatrix(),
            starFade: streamer.paused ? 0 : starFade,
            cascadeDelta: SIMD3<Float>(cascadeStream.rebuildCamera - rig.position),
            exclusionRadius: Double(configuration.viewRadius) * StarConstants.cellPc.value,
            pixelsPerRadian: FrameUniforms.pixelsPerRadian(viewportHeight: target.height,
                                                           fovYDegrees: StarConstants.fovYDegrees.value),
            mode: configuration.mode)

        var debugCount = 0
        var debugBuffer: MTLBuffer?
        if debugView {
            (debugBuffer, debugCount) = buildDebugBuffer()
        }
        let commandBuffer = context.makeCommandBuffer(label: "frame")
        starPass.encode(commandBuffer, target: target, streamer: streamer, cascadeStream: cascadeStream,
                        cameraPosition: rig.position, uniforms: uniforms,
                        cascadeTarget: targets.cascade,
                        debugSectors: debugBuffer, debugCount: debugCount)
        if zoomSoak != nil {
            encodeLuminanceProbe(commandBuffer, hdr: target, cascade: targets.cascade, scale: rig.scale.current)
        }
        let scale = view.window?.backingScaleFactor ?? 2
        // The hud re-rasterizes through CoreText when its text changes, and
        // the position line changes every frame; four updates a second is
        // plenty to read and keeps the raster off the frame budget.
        if hudVisible, now - lastHudUpdate > 0.25 {
            lastHudUpdate = now
            hudLines = Hud.lines(hudState())
        }
        let hudTexture = hudVisible ? hudRenderer.texture(for: hudLines, scale: scale) : nil
        presentPass.encode(commandBuffer, pass: pass, hdr: target, cascade: targets.cascade,
                           hudTexture: hudTexture, targetWidth: width, targetHeight: height)
        if screenshotRequested {
            screenshotRequested = false
            let finishing = soak?.finishing ?? false
            capture.encodeScreenshot(commandBuffer, hdr: target, cascade: targets.cascade) { url in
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
        streamer.frameCommitted()
        recentCommandBuffers.append(commandBuffer)
        stats.recordWork(seconds: (beforeWait - now) + (CACurrentMediaTime() - afterWait))

        if var run = soak, !run.finishing, now - run.start >= run.seconds {
            run.finishing = true
            soak = run
            for line in stats.summary(seconds: now - run.start, targetFps: configuration.fpsCap) {
                Console.line(line)
            }
            Console.line("\(streamer.live.count) sectors and \(streamer.liveStarCount) stars live at the end, \(streamer.droppedForSpace) drops for space along the way")
            Console.line(String(format: "stream coverage never fell below %.3f after warmup", run.minCoverage))
            judgeSoak(seconds: now - run.start, minCoverage: run.minCoverage)
            screenshotRequested = true
        }
    }

    /// The soak golden's bars: frame cost p99 bounded, arena occupancy drift
    /// bounded, and the streamed ball's worst sector coverage held, so a
    /// flight that outruns generation fails loudly instead of thinning out.
    private func judgeSoak(seconds: Double, minCoverage: Double) {
        guard let golden = loadGolden("soak") else { return }
        let p99 = stats.frameCostP99 * 1000
        let used = Double(streamer.arena.usedBytes - streamer.pendingFreeBytes)
        let expected = Double(streamer.liveStarCount * 16)
        let drift = expected > 0 ? abs(used - expected) / expected : 0
        let passed = p99 < golden.parameter("p99Ms") && drift < golden.parameter("arenaDrift")
            && minCoverage >= golden.parameter("minCoverage")
        Console.line(String(format: "soak golden: frame cost p99 %.2f ms against %.1f, arena drift %.4f against %.2f, coverage %.3f against %.2f: %@",
                            p99, golden.parameter("p99Ms"), drift, golden.parameter("arenaDrift"),
                            minCoverage, golden.parameter("minCoverage"),
                            passed ? "pass" : "fail"))
        if !passed { exitCodeOnQuit = 1 }
    }

    private var exitCodeOnQuit: Int32 = 0

    // MARK: Zoom soak

    /// Three scripted round trips between the zoom clamps in map mode, the
    /// target gliding at a constant log rate so the damped scale follows at
    /// a bounded number of e-folds per frame.
    private func stepZoomSoak() {
        guard var run = zoomSoak, !run.finishing else { return }
        let low = log(StarConstants.zoomClampMin.value * 5)
        let high = log(StarConstants.zoomClampMax.value)
        let inward = run.leg % 2 == 0
        let dt = 1.0 / Double(configuration.fpsCap)
        run.targetLog += (inward ? -1 : 1) * ZoomSoak.logRate * dt
        run.targetLog = min(max(run.targetLog, low), high)
        rig.scale.retarget(exp(run.targetLog))
        let end = inward ? low : high
        if abs(run.targetLog - end) < 1e-9, abs(log(rig.scale.current) - end) < 0.02 {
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

    /// Tone map the frame into an offscreen target and reduce it to one
    /// pixel: the probe measures what a viewer sees, because the raw HDR
    /// mean is dominated by whichever bright star is arriving while the tone
    /// map compresses exactly that.
    private func encodeLuminanceProbe(_ commandBuffer: MTLCommandBuffer, hdr: MTLTexture,
                                      cascade: MTLTexture, scale: Double) {
        if probeTarget == nil || probeTarget!.width != hdr.width || probeTarget!.height != hdr.height {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float,
                                                                      width: hdr.width, height: hdr.height,
                                                                      mipmapped: true)
            descriptor.usage = [.renderTarget, .shaderRead]
            descriptor.storageMode = .private
            probeTarget = context.makeTexture(descriptor, label: "zoom probe")
        }
        if probePresent == nil {
            probePresent = PresentPass(context: context, pixelFormat: .rgba16Float)
        }
        guard let probeTarget, let probePresent else { return }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = probeTarget
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        probePresent.encode(commandBuffer, pass: pass, hdr: hdr, cascade: cascade, hudTexture: nil,
                            targetWidth: probeTarget.width, targetHeight: probeTarget.height)
        guard let blit = commandBuffer.makeBlitCommandEncoder() else { return }
        let probe = context.makeBuffer(bytes: 8, label: "luminance probe", shared: true)
        blit.generateMipmaps(for: probeTarget)
        blit.copy(from: probeTarget, sourceSlice: 0, sourceLevel: probeTarget.mipmapLevelCount - 1,
                  sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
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
        // An all dark run means the probe or the render broke; it must not
        // pass vacuously.
        if (samples.map(\.luminance).max() ?? 0) < 1e-6 {
            Console.line("zoom_soak: the luminance probe saw nothing; failing")
            exit(1)
        }
        let cutoff = StarConstants.starsCutoffPc.value
        // The first second is warmup: the opening cascade table lands while
        // the run is already moving.
        for i in 120..<max(samples.count, 121) where i < samples.count {
            let a = samples[i - 1], b = samples[i]
            // Raw consecutive steps, excluding the exposure crossfade band
            // around the star cutoff: the near field deliberately
            // underexposes the far aggregate, so luminance is designed to
            // change through the handoff; everywhere else a step is lod
            // machinery showing.
            let inBand = { (s: Double) in s > cutoff / 1.6 && s < cutoff * 1.6 }
            guard !inBand(a.scale), !inBand(b.scale), a.luminance > 1e-9 else { continue }
            guard (a.scale < cutoff) == (b.scale < cutoff) else { continue }
            let step = abs(b.luminance - a.luminance) / a.luminance
            if step > 0.03 {
                Console.line(String(format: "zoom step %.4f at s %.1f to %.1f, luminance %.3e to %.3e",
                                    step, a.scale, b.scale, a.luminance, b.luminance))
            }
            worstStep = max(worstStep, step)
        }
        let p99 = stats.frameCostP99 * 1000
        var passed = true
        if let golden = loadGolden("zoom_soak") {
            passed = p99 < golden.parameter("p99Ms") && worstStep < golden.parameter("luminanceStep")
            Console.line(String(format: "zoom_soak golden: frame cost p99 %.2f ms against %.1f, worst step %.4f against %.2f: %@",
                                p99, golden.parameter("p99Ms"), worstStep, golden.parameter("luminanceStep"),
                                passed ? "pass" : "fail"))
        }
        exit(passed ? 0 : 1)
    }

    private func loadGolden(_ name: String) -> Golden? {
        guard let json = ShaderSource.golden(name), let golden = try? Golden.load(json: json) else {
            Exit.operational("The \(name) golden is missing or does not parse; a soak cannot judge itself without it.")
        }
        return golden
    }

    // MARK: Frame helpers

    /// Three buffers deep for the frames in flight.
    private func buildDebugBuffer() -> (buffer: MTLBuffer?, count: Int) {
        let count = streamer.live.count
        guard count > 0 else { return (nil, 0) }
        let bytes = count * 16
        if debugBuffers.count < 3 || debugBuffers[0].length < bytes {
            debugBuffers = (0..<3).map { _ in
                context.makeBuffer(bytes: max(bytes, 16384), label: "sector bounds", shared: true)
            }
        }
        debugRing = (debugRing + 1) % debugBuffers.count
        let buffer = debugBuffers[debugRing]
        let cell = StarConstants.cellPc.value
        let pointer = buffer.contents().assumingMemoryBound(to: SIMD4<Float>.self)
        for (index, sector) in streamer.live.values.enumerated() {
            let origin = SIMD3(Double(sector.coordinate.x), Double(sector.coordinate.y),
                               Double(sector.coordinate.z)) * cell - rig.position
            pointer[index] = SIMD4(Float(origin.x), Float(origin.y), Float(origin.z), Float(sector.lambda))
        }
        return (buffer, count)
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
                 droppedForSpace: streamer.droppedForSpace,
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
