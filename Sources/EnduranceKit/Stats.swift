import Foundation

/// Frame timing measurement. Pure bookkeeping; the hud formats it and the
/// soak harness summarizes it.
public struct FrameStats: Sendable {
    public var frames: UInt64 = 0
    public var lastCpuInterval: Double = 0
    public var fpsWindowStart: Double = 0
    public var fpsWindowFrames: Int = 0
    public var fps: Double = 0
    public var gpuWindowMax: Double = 0
    public var gpuDisplayed: Double = 0
    public var cpuWindowSum: Double = 0
    public var cpuDisplayed: Double = 0
    public private(set) var intervals: [Double] = []
    public private(set) var gpuTimes: [Double] = []
    public private(set) var workTimes: [Double] = []
    public var recording = false

    public init() {}

    public mutating func recordFrame(now: Double, previous: Double?) {
        frames += 1
        if let previous {
            lastCpuInterval = now - previous
            cpuWindowSum += lastCpuInterval
            if recording { intervals.append(lastCpuInterval) }
        }
        if fpsWindowStart == 0 { fpsWindowStart = now }
        fpsWindowFrames += 1
        if now - fpsWindowStart >= 0.5 {
            fps = Double(fpsWindowFrames) / (now - fpsWindowStart)
            cpuDisplayed = cpuWindowSum / Double(fpsWindowFrames)
            cpuWindowSum = 0
            fpsWindowStart = now
            fpsWindowFrames = 0
            gpuDisplayed = gpuWindowMax
            gpuWindowMax = 0
        }
    }

    public mutating func recordGpu(seconds: Double) {
        gpuWindowMax = max(gpuWindowMax, seconds)
        if recording { gpuTimes.append(seconds) }
    }

    /// Main thread time spent producing the frame, everything from input to
    /// commit; the compositor's vsync wait is not the app's work.
    public mutating func recordWork(seconds: Double) {
        if recording { workTimes.append(seconds) }
    }

    public func percentile(_ p: Double) -> Double {
        Self.percentile(intervals, p)
    }

    public static func percentile(_ values: [Double], _ p: Double) -> Double {
        let sorted = values.sorted()
        guard !sorted.isEmpty else { return 0 }
        return sorted[min(Int(Double(sorted.count - 1) * p), sorted.count - 1)]
    }

    /// The p99 cost of producing a frame: the slower of the app's main
    /// thread work and the GPU, whichever bounds the achievable rate.
    public var frameCostP99: Double {
        max(Self.percentile(workTimes, 0.99), Self.percentile(gpuTimes, 0.99))
    }

    /// Summary of a recorded run, one value per line, for the soak harness.
    public func summary(seconds: Double, targetFps: Int) -> [String] {
        let budget = 1.0 / Double(targetFps)
        let late = intervals.filter { $0 > budget * 1.5 }.count
        let meanFps = intervals.isEmpty ? 0 : Double(intervals.count) / intervals.reduce(0, +)
        let gpuMean = gpuTimes.isEmpty ? 0 : gpuTimes.reduce(0, +) / Double(gpuTimes.count)
        return [
            String(format: "frames %d in %.1f s", intervals.count, seconds),
            String(format: "mean fps %.1f", meanFps),
            String(format: "frame interval p50 %.2f ms, p99 %.2f ms, max %.2f ms",
                   percentile(0.5) * 1000, percentile(0.99) * 1000, (intervals.max() ?? 0) * 1000),
            String(format: "frames later than 1.5 x budget: %d", late),
            String(format: "gpu time mean %.2f ms, max %.2f ms", gpuMean * 1000, (gpuTimes.max() ?? 0) * 1000),
            String(format: "frame cost p99 %.2f ms (work p99 %.2f ms, gpu p99 %.2f ms)",
                   frameCostP99 * 1000, Self.percentile(workTimes, 0.99) * 1000, Self.percentile(gpuTimes, 0.99) * 1000),
        ]
    }
}
