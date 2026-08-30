import Foundation
import Metal
import Oracle
import simd

/// Keeps the far cascade's splat buffer current: the octree census is
/// re-emitted on the worker queue when the camera crosses a finest level
/// cell, with cell powers cached across rebuilds so a warm rebuild is
/// enumeration and weights, not field work. Double buffered so the draw
/// pass never reads a half written table. Splats are 24 bytes: position
/// relative to the rebuild camera, cell size, radiance power and lod weight.
@MainActor
public final class CascadeStream {
    public static let splatStride = 24

    struct CellKey: Hashable {
        let level: Int
        let cell: SIMD3<Int64>
    }

    private let buffers: [MTLBuffer]
    private var activeIndex = 0
    public private(set) var splatCount = 0
    /// The camera position splat positions are relative to.
    public private(set) var rebuildCamera = SIMD3<Double>(0, 0, 0)
    /// The CPU copy of what the buffer holds, in buffer order, for picking
    /// and the oracle bake.
    public private(set) var cells: [CascadeCell] = []
    private var builtCell: SIMD3<Int64>?
    private var building = false
    private let field: DensityField
    private let cap: Int
    private var powerCache: [CellKey: Double] = [:]
    private let worker = DispatchQueue(label: "endurance.cascade", qos: .userInitiated)

    public init(context: GpuContext, configuration: Configuration) {
        field = DensityField(mode: configuration.mode, seed: configuration.seed)
        cap = configuration.cascadeSplatCap
        let bytes = cap * CascadeStream.splatStride
        buffers = [
            context.makeBuffer(bytes: bytes, label: "cascade splats a", shared: true),
            context.makeBuffer(bytes: bytes, label: "cascade splats b", shared: true),
        ]
    }

    public var activeBuffer: MTLBuffer { buffers[activeIndex] }

    static func build(field: DensityField, camera: SIMD3<Double>, cache: [CellKey: Double])
        -> (cells: [CascadeCell], fresh: [(CellKey, Double)]) {
        var localCache = cache
        var fresh: [(CellKey, Double)] = []
        let cells = Cascade.census(camera: camera, mode: field.mode) { level, cell in
            let key = CellKey(level: level, cell: cell)
            if let cached = localCache[key] { return cached }
            let power = Cascade.power(field: field, level: level, cell: cell)
            localCache[key] = power
            fresh.append((key, power))
            return power
        }
        return (cells, fresh)
    }

    /// Rebuild when the camera crosses a finest level cell. The whole table
    /// is a pure function of (seed, camera); the cache keeps a warm rebuild
    /// to enumeration cost.
    public func tick(cameraPosition: SIMD3<Double>) {
        let cell = Cascade.cameraCell(cameraPosition, level: 0)
        guard cell != builtCell, !building else { return }
        building = true
        let field = field
        let cache = powerCache
        worker.async {
            let built = CascadeStream.build(field: field, camera: cameraPosition, cache: cache)
            Task { @MainActor in
                self.install(built.cells, freshPowers: built.fresh, camera: cameraPosition, cell: cell)
            }
        }
    }

    private func install(_ built: [CascadeCell], freshPowers: [(CellKey, Double)],
                         camera: SIMD3<Double>, cell: SIMD3<Int64>?) {
        for (key, power) in freshPowers {
            powerCache[key] = power
        }
        // The cache is bounded by forgetting everything when it outgrows
        // several censuses; the next rebuilds warm it again.
        if powerCache.count > cap * 4 {
            powerCache.removeAll(keepingCapacity: true)
        }
        let clamped = built.count > cap ? Array(built.prefix(cap)) : built
        var packed = [Float]()
        packed.reserveCapacity(clamped.count * 6)
        for splat in clamped {
            let relative = splat.center - camera
            packed.append(Float(relative.x))
            packed.append(Float(relative.y))
            packed.append(Float(relative.z))
            packed.append(Float(splat.sizePc))
            packed.append(Float(splat.power))
            packed.append(Float(splat.weight))
        }
        let inactive = 1 - activeIndex
        packed.withUnsafeBytes { source in
            if source.count > 0 {
                buffers[inactive].contents().copyMemory(from: source.baseAddress!, byteCount: source.count)
            }
        }
        activeIndex = inactive
        splatCount = clamped.count
        cells = clamped
        rebuildCamera = camera
        builtCell = cell
        building = false
    }

    /// Synchronous build for bakes, stills and validate.
    public func fill(cameraPosition: SIMD3<Double>) {
        let built = CascadeStream.build(field: field, camera: cameraPosition, cache: powerCache)
        install(built.cells, freshPowers: built.fresh, camera: cameraPosition,
                cell: Cascade.cameraCell(cameraPosition, level: 0))
    }
}
