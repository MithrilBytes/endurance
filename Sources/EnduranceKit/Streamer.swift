import Foundation
import Metal
import Oracle
import simd

/// Pass 1: streams sectors around the camera. Generation runs on a worker
/// queue under an amortized budget that rises with the backlog, so an idle
/// camera costs a trickle and a boost flight saturates the worker; sectors
/// are generated nearest first, land in the arena as a memcpy into shared
/// storage, and are evicted with hysteresis so boundaries never thrash.
@MainActor
public final class Streamer {
    public struct LiveSector {
        public let coordinate: SIMD3<Int64>
        public let range: VertexArena.Range
        public let count: Int
        public let lambda: Double
        /// The tick this sector landed on, for the fade in.
        public let landedFrame: UInt64
    }

    /// Per frame generation credit in seconds. The floor is the idle
    /// trickle; when the camera outruns it the refill grows with the
    /// backlog, aiming to clear the queue within `catchupFrames`, up to a
    /// ceiling of about one core at 120 Hz so a boost flight saturates the
    /// worker without hammering the machine. The balance cap bounds the
    /// burst after a stall to two frames at the ceiling.
    static let creditPerFrame = 0.0015
    static let creditCeiling = 0.007
    static let creditCap = 0.014
    static let catchupFrames = 4.0
    /// Generation jobs queued on the serial worker at once; deep enough
    /// that the worker never starves while the main actor is inside a
    /// frame, shallow enough that a direction change wastes at most a few
    /// milliseconds of generation.
    static let maxPending = 16

    public let arena: VertexArena
    private let seed: UInt64
    private let field: DensityField
    private let massFloor: Double
    private let viewRadius: Int
    private let sortedOffsets: [SIMD3<Int64>]
    private let worker = DispatchQueue(label: "endurance.stream", qos: .userInitiated)

    public private(set) var live: [SIMD3<Int64>: LiveSector] = [:]
    private var pending: Set<SIMD3<Int64>> = []
    private var credit = 0.0
    private var costEstimate = 0.001
    private var cameraSector = SIMD3<Int64>(Int64.max, Int64.max, Int64.max)
    private var deferredFrees: [(after: UInt64, range: VertexArena.Range)] = []
    public private(set) var frame: UInt64 = 0
    /// Frames actually committed to the GPU; ticks without a drawable do
    /// not advance it, so a deferred free can never race an in flight draw.
    private var committedFrame: UInt64 = 0
    public private(set) var paused = false
    public private(set) var droppedForSpace = 0
    /// Sectors wanted but not yet live, the hud's stream queue depth.
    public private(set) var queueDepth = 0

    public init(context: GpuContext, configuration: Configuration) {
        seed = configuration.seed
        field = DensityField(mode: configuration.mode, seed: configuration.seed)
        massFloor = configuration.massFloor
        viewRadius = configuration.viewRadius
        arena = VertexArena(context: context, capacity: Int(configuration.arenaBytes))
        let r = viewRadius
        var offsets: [SIMD3<Int64>] = []
        for x in -r...r {
            for y in -r...r {
                for z in -r...r where x * x + y * y + z * z <= r * r {
                    offsets.append(SIMD3(Int64(x), Int64(y), Int64(z)))
                }
            }
        }
        sortedOffsets = offsets.sorted {
            simd_length_squared(SIMD3<Double>(Double($0.x), Double($0.y), Double($0.z)))
                < simd_length_squared(SIMD3<Double>(Double($1.x), Double($1.y), Double($1.z)))
        }
    }

    public static func sector(of position: SIMD3<Double>) -> SIMD3<Int64> {
        let cell = StarConstants.cellPc.value
        return SIMD3(Int64((position.x / cell).rounded(.down)),
                     Int64((position.y / cell).rounded(.down)),
                     Int64((position.z / cell).rounded(.down)))
    }

    /// Advance one frame: refill credit, apply the streaming pause with
    /// hysteresis, evict, and dispatch nearest first generation within the
    /// budget.
    public func tick(cameraPosition: SIMD3<Double>, viewScale: Double) {
        frame += 1
        if paused {
            if viewScale < StarConstants.starsCutoffPc.value / StarConstants.starsCutoffHysteresis.value {
                paused = false
            }
        } else if viewScale > StarConstants.starsCutoffPc.value {
            paused = true
        }
        let center = Streamer.sector(of: cameraPosition)
        cameraSector = center

        // Evict beyond the view radius plus hysteresis. Frees are deferred
        // three frames so no in flight draw reads recycled memory.
        let evictRadius = Double(viewRadius) + 1.5
        for (coordinate, sector) in live {
            let delta = SIMD3(Double(coordinate.x - center.x), Double(coordinate.y - center.y), Double(coordinate.z - center.z))
            if simd_length(delta) > evictRadius {
                live[coordinate] = nil
                deferredFrees.append((after: committedFrame + 3, range: sector.range))
            }
        }

        var wantedNotLive = 0
        guard !paused else {
            queueDepth = 0
            return
        }
        for offset in sortedOffsets {
            let coordinate = center &+ offset
            if live[coordinate] == nil && !pending.contains(coordinate) { wantedNotLive += 1 }
        }
        queueDepth = wantedNotLive + pending.count

        let refill = min(max(Streamer.creditPerFrame,
                             Double(queueDepth) * costEstimate / Streamer.catchupFrames),
                         Streamer.creditCeiling)
        credit = min(credit + refill, Streamer.creditCap)
        pump()
    }

    /// Dispatch nearest first generation within the credit and queue depth.
    /// Runs on every tick and again on every landing, so the worker stays
    /// fed for a whole frame instead of a batch per tick.
    private func pump() {
        guard !paused else { return }
        for offset in sortedOffsets {
            guard credit >= costEstimate, pending.count < Streamer.maxPending else { return }
            let coordinate = cameraSector &+ offset
            guard live[coordinate] == nil, !pending.contains(coordinate) else { continue }
            pending.insert(coordinate)
            credit -= costEstimate
            dispatch(coordinate)
        }
    }

    private func dispatch(_ coordinate: SIMD3<Int64>) {
        let seed = seed
        let field = field
        let massFloor = massFloor
        worker.async {
            let clock = ContinuousClock()
            var realization: SectorRealization?
            let elapsed = clock.measure {
                realization = SectorGenerator.generate(seed: seed, coordinate: coordinate,
                                                       field: field, massFloor: massFloor)
            }
            let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) * 1e-18
            let generated = realization!
            Task { @MainActor in
                self.land(generated, cost: seconds)
            }
        }
    }

    private func distanceFromCenter(_ coordinate: SIMD3<Int64>) -> Double {
        simd_length(SIMD3(Double(coordinate.x - cameraSector.x),
                          Double(coordinate.y - cameraSector.y),
                          Double(coordinate.z - cameraSector.z)))
    }

    private func land(_ realization: SectorRealization, cost: Double) {
        pending.remove(realization.coordinate)
        // Correct the estimate and settle the difference against the credit.
        credit -= cost - costEstimate
        costEstimate = 0.8 * costEstimate + 0.2 * cost
        let center = cameraSector
        let delta = SIMD3(Double(realization.coordinate.x - center.x),
                          Double(realization.coordinate.y - center.y),
                          Double(realization.coordinate.z - center.z))
        guard simd_length(delta) <= Double(viewRadius) + 0.5, !paused else {
            pump()
            return
        }
        let bytes = realization.vertices.count * 16
        guard let range = arena.allocate(bytes: bytes) else {
            droppedForSpace += 1
            // Under pressure the farthest resident sector yields to a nearer
            // arrival: its range frees after the frames in flight, and the
            // next tick re-requests this sector, so residency converges to
            // nearest first instead of whoever landed before the arena
            // filled. The half sector of hysteresis stops a thrash between
            // two sectors at the same radius.
            let incoming = simd_length(SIMD3(Double(realization.coordinate.x - center.x),
                                             Double(realization.coordinate.y - center.y),
                                             Double(realization.coordinate.z - center.z)))
            let farthest = live.values.max { left, right in
                distanceFromCenter(left.coordinate) < distanceFromCenter(right.coordinate)
            }
            if let farthest, distanceFromCenter(farthest.coordinate) > incoming + 0.5 {
                live[farthest.coordinate] = nil
                deferredFrees.append((after: committedFrame + 3, range: farthest.range))
            }
            // No pump here: the retry waits for the next tick, because the
            // shed range frees only after the frames in flight and an eager
            // retry would fail again and shed more than the pressure needs.
            return
        }
        if bytes > 0 {
            realization.vertices.withUnsafeBytes { source in
                arena.buffer.contents().advanced(by: range.offset)
                    .copyMemory(from: source.baseAddress!, byteCount: bytes)
            }
        }
        live[realization.coordinate] = LiveSector(coordinate: realization.coordinate, range: range,
                                                  count: realization.vertices.count, lambda: realization.lambda,
                                                  landedFrame: frame)
        pump()
    }

    /// A sector's draw progress in [0, 1]: it matures over a quarter second
    /// after landing, and retires toward the eviction shell, so streaming
    /// churn during fast travel never steps the frame's luminance. The star
    /// vertex shapes the progress per star so displayed brightness, not
    /// linear flux, ramps evenly; a bright star saturates the tone map at a
    /// sliver of its flux and would otherwise pop. The offline fill path
    /// lands sectors mature, so bakes and stills see weight one inside the
    /// view radius.
    public static let fadeInFrames = 30.0

    public func fade(of sector: LiveSector, camera: SIMD3<Double>) -> Double {
        let age = min(Double(frame &- sector.landedFrame) / Streamer.fadeInFrames, 1)
        let cell = StarConstants.cellPc.value
        let center = (SIMD3(Double(sector.coordinate.x), Double(sector.coordinate.y),
                            Double(sector.coordinate.z)) + SIMD3(repeating: 0.5)) * cell
        let distance = simd_length(center - camera) / cell
        let far = 1 - Cascade.ramp(distance, from: Double(viewRadius) + 0.4, to: Double(viewRadius) + 1.4)
        return age * far
    }

    /// The caller commits a frame's command buffer; frees deferred past the
    /// frames that could still read them are applied here.
    public func frameCommitted() {
        committedFrame += 1
        while let first = deferredFrees.first, first.after <= committedFrame {
            arena.free(first.range)
            deferredFrees.removeFirst()
        }
    }

    /// Bytes evicted but not yet returned to the freelist, still counted in
    /// the arena's usage for the frames in flight.
    public var pendingFreeBytes: Int {
        deferredFrees.reduce(0) { $0 + $1.range.bytes }
    }

    public var liveStarCount: Int {
        live.values.reduce(0) { $0 + $1.count }
    }

    /// Wait until every wanted sector is live, for bakes and stills. The
    /// interactive budget does not apply; this is the offline path.
    public func fill(around position: SIMD3<Double>) {
        let center = Streamer.sector(of: position)
        for offset in sortedOffsets {
            let coordinate = center &+ offset
            guard live[coordinate] == nil else { continue }
            let realization = SectorGenerator.generate(seed: seed, coordinate: coordinate,
                                                       field: field, massFloor: massFloor)
            let bytes = realization.vertices.count * 16
            guard let range = arena.allocate(bytes: bytes) else {
                // Offline fills walk nearest first, so on pressure the
                // farthest resident is farther than everything still to
                // come; free it immediately (no frames are in flight) and
                // retry the allocation.
                var range = VertexArena.Range(offset: 0, bytes: 0)
                var landed = false
                while let farthest = live.values.max(by: { distanceFromCenter($0.coordinate) < distanceFromCenter($1.coordinate) }),
                      distanceFromCenter(farthest.coordinate) > distanceFromCenter(coordinate) + 0.5 {
                    live[farthest.coordinate] = nil
                    arena.free(farthest.range)
                    if let retry = arena.allocate(bytes: bytes) {
                        range = retry
                        landed = true
                        break
                    }
                }
                guard landed else {
                    droppedForSpace += 1
                    continue
                }
                if bytes > 0 {
                    realization.vertices.withUnsafeBytes { source in
                        arena.buffer.contents().advanced(by: range.offset)
                            .copyMemory(from: source.baseAddress!, byteCount: bytes)
                    }
                }
                live[coordinate] = LiveSector(coordinate: coordinate, range: range,
                                              count: realization.vertices.count, lambda: realization.lambda,
                                              landedFrame: frame &- UInt64(Streamer.fadeInFrames))
                continue
            }
            if bytes > 0 {
                realization.vertices.withUnsafeBytes { source in
                    arena.buffer.contents().advanced(by: range.offset)
                        .copyMemory(from: source.baseAddress!, byteCount: bytes)
                }
            }
            live[coordinate] = LiveSector(coordinate: coordinate, range: range,
                                          count: realization.vertices.count, lambda: realization.lambda,
                                          landedFrame: frame &- UInt64(Streamer.fadeInFrames))
        }
    }
}
