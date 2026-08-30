import Foundation

/// Formats the hud lines. No drawing, no measuring.
public struct HudState: Sendable {
    public var seedString: String
    public var preset: String
    public var mode: String
    public var camera: String
    public var viewScale: Double
    public var position: SIMD3<Double>
    public var fps: Double
    public var cpuMilliseconds: Double
    public var gpuMilliseconds: Double
    public var liveSectors: Int
    public var liveStars: Int
    public var queueDepth: Int
    public var droppedForSpace: Int
    public var arenaUsed: UInt64
    public var arenaCapacity: UInt64
    public var cascadeSplats: Int
    public var streamingPaused: Bool
    public var paused: Bool

    public init(seedString: String, preset: String, mode: String, camera: String, viewScale: Double,
                position: SIMD3<Double>, fps: Double, cpuMilliseconds: Double, gpuMilliseconds: Double,
                liveSectors: Int, liveStars: Int, queueDepth: Int, droppedForSpace: Int,
                arenaUsed: UInt64, arenaCapacity: UInt64,
                cascadeSplats: Int, streamingPaused: Bool, paused: Bool) {
        self.seedString = seedString
        self.preset = preset
        self.mode = mode
        self.camera = camera
        self.viewScale = viewScale
        self.position = position
        self.fps = fps
        self.cpuMilliseconds = cpuMilliseconds
        self.gpuMilliseconds = gpuMilliseconds
        self.liveSectors = liveSectors
        self.liveStars = liveStars
        self.queueDepth = queueDepth
        self.droppedForSpace = droppedForSpace
        self.arenaUsed = arenaUsed
        self.arenaCapacity = arenaCapacity
        self.cascadeSplats = cascadeSplats
        self.streamingPaused = streamingPaused
        self.paused = paused
    }
}

public enum Hud {
    static func scale(_ s: Double) -> String {
        s >= 1000 ? String(format: "%.1f kpc", s / 1000) : String(format: "%.1f pc", s)
    }

    public static func lines(_ state: HudState) -> [String] {
        let stars = NumberFormatter.localizedString(from: NSNumber(value: state.liveStars), number: .decimal)
        let status = state.paused ? "paused" : "running"
        var streaming = state.streamingPaused ? "streaming paused past the cutoff" : "queue \(state.queueDepth)"
        if state.droppedForSpace > 0 {
            streaming += "  dropped \(state.droppedForSpace)"
        }
        return [
            "endurance  seed \(state.seedString)  \(state.preset)  \(state.mode)  \(status)",
            String(format: "%@ camera  s %@  at %.0f %.0f %.0f pc", state.camera, scale(state.viewScale),
                   state.position.x, state.position.y, state.position.z),
            String(format: "%.1f fps  frame %.2f ms  gpu %.2f ms", state.fps, state.cpuMilliseconds, state.gpuMilliseconds),
            "\(state.liveSectors) sectors  \(stars) stars  \(streaming)",
            "arena \(formatBytes(state.arenaUsed)) of \(formatBytes(state.arenaCapacity))  cascade \(state.cascadeSplats) splats",
        ]
    }
}
