import Foundation
import Metal
import Oracle
import simd

/// Keeps the far cascade's splat buffer current: the octree census is
/// re-emitted on the worker queue when the camera crosses a finest level
/// cell, with cell powers cached worker side across rebuilds so a warm
/// rebuild is enumeration and weights, not field work. Packing happens on
/// the worker too; the main actor's install is a memcpy and a swap. Double
/// buffered so the draw pass never reads a half written table. Splats are
/// 24 bytes: position relative to the rebuild camera, cell size, radiance
/// power and lod weight.
@MainActor
public final class CascadeStream {
    public static let splatStride = 24

    struct CellKey: Hashable {
        let level: Int
        let cell: SIMD3<Int64>
    }

    /// Worker confined power cache; only the worker queue touches it.
    private final class PowerCache: @unchecked Sendable {
        var powers: [CellKey: Double] = [:]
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
    private let cache = PowerCache()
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

    /// Runs on the worker queue: census with the worker's cache, then pack.
    private nonisolated static func build(field: DensityField, camera: SIMD3<Double>,
                                          cache: PowerCache, cap: Int) -> (cells: [CascadeCell], packed: [Float]) {
        var built = Cascade.census(camera: camera, mode: field.mode) { level, cell in
            let key = CellKey(level: level, cell: cell)
            if let cached = cache.powers[key] { return cached }
            let power = Cascade.power(field: field, level: level, cell: cell)
            cache.powers[key] = power
            return power
        }
        // The cache is bounded by forgetting everything when it outgrows
        // several censuses; the next rebuilds warm it again.
        if cache.powers.count > cap * 4 {
            cache.powers.removeAll(keepingCapacity: true)
        }
        if built.count > cap {
            built = Array(built.prefix(cap))
        }
        var packed = [Float]()
        packed.reserveCapacity(built.count * 6)
        for splat in built {
            let relative = splat.center - camera
            packed.append(Float(relative.x))
            packed.append(Float(relative.y))
            packed.append(Float(relative.z))
            packed.append(Float(splat.sizePc))
            packed.append(Float(splat.power))
            packed.append(Float(splat.weight))
        }
        return (built, packed)
    }

    /// Rebuild when the camera crosses a finest level cell. The whole table
    /// is a pure function of (seed, camera).
    public func tick(cameraPosition: SIMD3<Double>) {
        let cell = Cascade.cameraCell(cameraPosition, level: 0)
        guard cell != builtCell, !building else { return }
        building = true
        let field = field
        let cache = cache
        let cap = cap
        worker.async {
            let built = CascadeStream.build(field: field, camera: cameraPosition, cache: cache, cap: cap)
            Task { @MainActor in
                self.install(built.cells, packed: built.packed, camera: cameraPosition, cell: cell)
            }
        }
    }

    private func install(_ built: [CascadeCell], packed: [Float],
                         camera: SIMD3<Double>, cell: SIMD3<Int64>?) {
        let inactive = 1 - activeIndex
        packed.withUnsafeBytes { source in
            if source.count > 0 {
                buffers[inactive].contents().copyMemory(from: source.baseAddress!, byteCount: source.count)
            }
        }
        activeIndex = inactive
        splatCount = built.count
        cells = built
        rebuildCamera = camera
        builtCell = cell
        building = false
    }

    /// Synchronous build for bakes, stills and validate; runs the build on
    /// the worker queue so the cache stays confined to it.
    public func fill(cameraPosition: SIMD3<Double>) {
        let field = field
        let cache = cache
        let cap = cap
        var built: (cells: [CascadeCell], packed: [Float])?
        worker.sync {
            built = CascadeStream.build(field: field, camera: cameraPosition, cache: cache, cap: cap)
        }
        install(built!.cells, packed: built!.packed, camera: cameraPosition,
                cell: Cascade.cameraCell(cameraPosition, level: 0))
    }
}
