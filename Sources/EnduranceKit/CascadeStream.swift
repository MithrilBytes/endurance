import Foundation
import Metal
import Oracle
import simd

/// Swift mirror of CascadeFrame in Shaders/Common.h: twelve current
/// fractions, twelve build fractions, the parity words.
public struct CascadeFrameUniforms: Sendable {
    public var currentFrac = [SIMD4<Float>](repeating: SIMD4(0, 0, 0, 0), count: 12)
    public var buildFrac = [SIMD4<Float>](repeating: SIMD4(0, 0, 0, 0), count: 12)
    public var parity = SIMD4<UInt32>(0, 0, 0, 0)

    public init() {}

    public func packedBytes() -> [UInt8] {
        var out = [UInt8]()
        out.reserveCapacity(400)
        currentFrac.withUnsafeBytes { out.append(contentsOf: $0) }
        buildFrac.withUnsafeBytes { out.append(contentsOf: $0) }
        withUnsafeBytes(of: parity) { out.append(contentsOf: $0) }
        return out
    }
}

/// Keeps the far cascade's splat buffer current: the octree census is
/// re-emitted on the worker queue when the camera crosses a finest level
/// cell, with cell powers cached worker side across rebuilds so a warm
/// rebuild is enumeration and weights, not field work. Packing happens on
/// the worker too; the main actor's install is a memcpy and a swap. Double
/// buffered so the draw pass never reads a half written table. Splats are
/// 24 bytes: position relative to the rebuild camera, cell size, radiance
/// power, and the cell level with its split gate; the cross fade weight is
/// evaluated live in the vertex function.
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
    /// The build camera's cell per level, the octree frame of reference the
    /// live weights derive ancestors in.
    private var buildCamCells: [SIMD3<Int64>] = []
    private let mode: FieldMode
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
        mode = configuration.mode
        field = DensityField(mode: configuration.mode, seed: configuration.seed)
        cap = configuration.cascadeSplatCap
        let bytes = cap * CascadeStream.splatStride
        // Three buffers because up to three frames are in flight: the one
        // being written must never be one a submitted frame still reads.
        buffers = [
            context.makeBuffer(bytes: bytes, label: "cascade splats a", shared: true),
            context.makeBuffer(bytes: bytes, label: "cascade splats b", shared: true),
            context.makeBuffer(bytes: bytes, label: "cascade splats c", shared: true),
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
            packed.append(Float(splat.level | (splat.selfGate ? 16 : 0)))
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
        let inactive = (activeIndex + 1) % buffers.count
        packed.withUnsafeBytes { source in
            if source.count > 0 {
                buffers[inactive].contents().copyMemory(from: source.baseAddress!, byteCount: source.count)
            }
        }
        activeIndex = inactive
        splatCount = built.count
        cells = built
        rebuildCamera = camera
        buildCamCells = (0...Int(StarConstants.cascadeKMax.value)).map { Cascade.cameraCell(camera, level: $0) }
        builtCell = cell
        building = false
    }

    /// The per frame octree frame of reference for the live weights: per
    /// level, the current and build camera offsets from the build camera's
    /// cell origin (small numbers at any absolute position), the build cell
    /// parity bits, and the mode's split angle in the first slot's w.
    public func frameUniforms(currentCamera: SIMD3<Double>) -> CascadeFrameUniforms {
        var uniforms = CascadeFrameUniforms()
        guard !buildCamCells.isEmpty else { return uniforms }
        var parity = SIMD3<UInt32>(0, 0, 0)
        for level in 0...Int(StarConstants.cascadeKMax.value) {
            let size = Cascade.cellSize(level: level)
            let cell = buildCamCells[level]
            let origin = SIMD3(Double(cell.x), Double(cell.y), Double(cell.z)) * size
            let current = currentCamera - origin
            let build = rebuildCamera - origin
            uniforms.currentFrac[level] = SIMD4(Float(current.x), Float(current.y), Float(current.z), 0)
            uniforms.buildFrac[level] = SIMD4(Float(build.x), Float(build.y), Float(build.z), 0)
            parity.x |= UInt32(cell.x & 1) << level
            parity.y |= UInt32(cell.y & 1) << level
            parity.z |= UInt32(cell.z & 1) << level
        }
        uniforms.currentFrac[0].w = Float(Cascade.splitAngle(mode: mode))
        uniforms.parity = SIMD4(parity.x, parity.y, parity.z, 0)
        return uniforms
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
