import Foundation
import simd

/// One far cascade splat: an analytic aggregate of a lattice cell's whole
/// population, computed without generating a single star.
public struct CascadeCell: Sendable {
    public let level: Int
    public let cell: SIMD3<Int64>
    public let sizePc: Double
    /// Cell center in world parsecs.
    public let center: SIMD3<Double>
    /// N0 times the mean luminosity times the cell mean of g times the cell
    /// volume, in solar luminosities. The renderer applies the exposure over
    /// distance squared, the same radiometry as a star.
    public let power: Double
    /// The lod cross fade at the build camera, in [0, 1]. Weights along any
    /// ancestor chain telescope to one, so the handoff between levels
    /// conserves light exactly by construction; the renderer recomputes the
    /// same weight live from the current camera, so it stays continuous
    /// between rebuilds.
    public let weight: Double
    /// Whether this cell itself is bright enough to split; the gate is a
    /// static property of the cell, which is what keeps it from popping.
    public let selfGate: Bool

    public init(level: Int, cell: SIMD3<Int64>, sizePc: Double, center: SIMD3<Double>,
                power: Double, weight: Double, selfGate: Bool) {
        self.level = level
        self.cell = cell
        self.sizePc = sizePc
        self.center = center
        self.power = power
        self.weight = weight
        self.selfGate = selfGate
    }
}

/// The far cascade: an octree on the sector lattice, levels doubling in cell
/// size up to a cell wider than a galaxy. A cell splits into its eight
/// children when its apparent angular size crosses the split threshold, and
/// the split is cross faded over a band so the zoom reads as continuous. A
/// pure function of (seed, camera); cheap enough that the oracle checks the
/// splats one by one.
public enum Cascade {
    /// Root region half width in top level cells; the reach of the far field.
    public static var rootHalfCells: Int64 { Int64(StarConstants.cascadeRootHalf.value) }

    public static func cellSize(level: Int) -> Double {
        StarConstants.cellPc.value * Double(1 << level)
    }

    /// A cell's center in world parsecs.
    public static func center(level: Int, cell: SIMD3<Int64>) -> SIMD3<Double> {
        let size = cellSize(level: level)
        let base = SIMD3(Double(cell.x), Double(cell.y), Double(cell.z))
        return (base + SIMD3(repeating: 0.5)) * size
    }

    /// The camera's cell index at a level.
    public static func cameraCell(_ camera: SIMD3<Double>, level: Int) -> SIMD3<Int64> {
        let size = cellSize(level: level)
        return SIMD3(Int64((camera.x / size).rounded(.down)),
                     Int64((camera.y / size).rounded(.down)),
                     Int64((camera.z / size).rounded(.down)))
    }

    /// The cell's density field value: always a cell mean, because a center
    /// sample aliases anything smaller than the cell into lattice blocks (a
    /// 300 pc disk inside a 32 kpc cell included) and a split then hands off
    /// between a parent and children that disagree about the same volume,
    /// which reads as seams along cell planes. Fine cells, which are smooth
    /// at cell scale, use fewer samples; the worker's power cache absorbs
    /// the cold cost.
    public static func cellG(field: DensityField, level: Int, cell: SIMD3<Int64>) -> Double {
        let size = cellSize(level: level)
        let origin = SIMD3(Double(cell.x), Double(cell.y), Double(cell.z)) * size
        let full = Int(StarConstants.cascadeSamplesPerAxis.value)
        let samples = level < Int(StarConstants.cascadeSampleLevel.value)
            ? max(full / 2, 2)
            : full
        return field.cellMean(origin: origin, size: size, samplesPerAxis: samples)
    }

    /// The analytic radiance numerator for one cell.
    public static func power(field: DensityField, level: Int, cell: SIMD3<Int64>) -> Double {
        let size = cellSize(level: level)
        return StarConstants.n0Density.value * Imf.meanLuminosity * cellG(field: field, level: level, cell: cell)
            * size * size * size
    }

    /// Smooth ramp from 0 at `from` to 1 at `to`.
    public static func ramp(_ x: Double, from: Double, to: Double) -> Double {
        guard to > from else { return x < from ? 0 : 1 }
        let t = min(max((x - from) / (to - from), 0), 1)
        return t * t * (3 - 2 * t)
    }

    /// Apparent angular size of a cell in radians, guarded inside the cell.
    public static func apparentAngle(center: SIMD3<Double>, size: Double, camera: SIMD3<Double>) -> Double {
        size / max(simd_length(center - camera), size * 0.5)
    }

    /// The resolved star exclusion for the near field, shared by the shader
    /// mirror and the oracle bake.
    public static func exclusion(distance: Double, radius: Double) -> Double {
        guard radius > 0 else { return 1 }
        return ramp(distance, from: radius * (1 - StarConstants.lodFadeFrac.value), to: radius)
    }

    /// The split threshold per field mode: a cell splits when its apparent
    /// size crosses it, cross faded over the band above it.
    public static func splitAngle(mode: FieldMode) -> Double {
        let degrees = mode == .spiral ? StarConstants.spiralSplitDegrees.value
                                      : StarConstants.cascadeSplitDegrees.value
        return degrees * .pi / 180
    }

    /// Emission margin: children exist slightly before their parent's fade
    /// band opens and parents linger slightly after handing off, so the set
    /// rebuilt on cell crossings always contains what the live weights need.
    static let emissionMargin = 1.2

    /// Whether a cell is bright enough to split: a binary, camera
    /// independent property, so gating can never pop.
    public static func gate(power: Double, size: Double) -> Bool {
        power / (size * size) >= StarConstants.cascadeRefineSurface.value
    }

    /// The live cross fade weight for an emitted cell: one minus its own
    /// angular ramp when it is gated, times every ancestor's angular ramp.
    /// Ancestors are lattice arithmetic, so the renderer evaluates the same
    /// product per frame from the current camera and the weight moves
    /// continuously between census rebuilds. Weights along any chain
    /// telescope to one, conserving light exactly.
    public static func liveWeight(level: Int, cell: SIMD3<Int64>, selfGate: Bool,
                                  camera: SIMD3<Double>, mode: FieldMode) -> Double {
        let split0 = splitAngle(mode: mode)
        let split1 = split0 * (1 + StarConstants.lodFadeFrac.value)
        var weight = 1.0
        if selfGate, level > 0 {
            let angle = apparentAngle(center: center(level: level, cell: cell),
                                      size: cellSize(level: level), camera: camera)
            weight = 1 - ramp(angle, from: split0, to: split1)
        }
        var ancestor = cell
        var ancestorLevel = level
        while ancestorLevel < Int(StarConstants.cascadeKMax.value), weight > 0 {
            ancestor = SIMD3(ancestor.x >> 1, ancestor.y >> 1, ancestor.z >> 1)
            ancestorLevel += 1
            let angle = apparentAngle(center: center(level: ancestorLevel, cell: ancestor),
                                      size: cellSize(level: ancestorLevel), camera: camera)
            weight *= ramp(angle, from: split0, to: split1)
        }
        // The root has no ancestors to ramp it in, so it fades by distance
        // to the root box edge; otherwise whole top level cells pop when the
        // camera crosses one of their boundaries.
        let rootSize = cellSize(level: Int(StarConstants.cascadeKMax.value))
        let rootOffset = (center(level: Int(StarConstants.cascadeKMax.value), cell: ancestor) - camera) / rootSize
        let chebyshev = max(abs(rootOffset.x), max(abs(rootOffset.y), abs(rootOffset.z)))
        let reach = Double(rootHalfCells) + 0.5
        weight *= 1 - ramp(chebyshev, from: reach * (1 - StarConstants.lodFadeFrac.value), to: reach)
        return weight
    }

    /// The emitted set for a camera position. A cell splits when it is both
    /// big on screen and, by the binary gate, dense enough to hold
    /// structure. `powerFor` supplies cell powers so a caller can cache the
    /// field work across rebuilds. Weights are evaluated at this camera;
    /// the renderer re-evaluates them live.
    public static func census(camera: SIMD3<Double>, mode: FieldMode,
                              powerFor: (Int, SIMD3<Int64>) -> Double) -> [CascadeCell] {
        var result: [CascadeCell] = []
        result.reserveCapacity(65536)
        let cap = Int(StarConstants.cascadeSplatCap.value)
        let top = Int(StarConstants.cascadeKMax.value)
        let root = cameraCell(camera, level: top)
        let split0 = splitAngle(mode: mode)
        let split1 = split0 * (1 + StarConstants.lodFadeFrac.value)
        func visit(level: Int, cell: SIMD3<Int64>) {
            guard result.count < cap else { return }
            let size = cellSize(level: level)
            let cellCenter = center(level: level, cell: cell)
            let cellPower = powerFor(level, cell)
            let gated = level > 0 && gate(power: cellPower, size: size)
            let angle = apparentAngle(center: cellCenter, size: size, camera: camera)
            let splits = gated && angle > split0 / Cascade.emissionMargin
            let handedOff = gated && angle > split1 * Cascade.emissionMargin
            if !handedOff {
                result.append(CascadeCell(level: level, cell: cell, sizePc: size, center: cellCenter,
                                          power: cellPower,
                                          weight: liveWeight(level: level, cell: cell, selfGate: gated,
                                                             camera: camera, mode: mode),
                                          selfGate: gated))
            }
            if splits {
                let child = cell &* 2
                for dz in Int64(0)...1 {
                    for dy in Int64(0)...1 {
                        for dx in Int64(0)...1 {
                            visit(level: level - 1, cell: child &+ SIMD3(dx, dy, dz))
                        }
                    }
                }
            }
        }
        // One cell of margin past the fade reach, so a census that lags the
        // camera by a rebuild still contains every root the live fade needs.
        let margin = rootHalfCells + 1
        for dz in -margin...margin {
            for dy in -margin...margin {
                for dx in -margin...margin {
                    visit(level: top, cell: root &+ SIMD3(dx, dy, dz))
                }
            }
        }
        return result
    }

    /// The full emitted set with powers computed directly, the oracle's slow
    /// exact path.
    public static func cells(field: DensityField, camera: SIMD3<Double>) -> [CascadeCell] {
        census(camera: camera, mode: field.mode) { level, cell in
            power(field: field, level: level, cell: cell)
        }
    }
}
