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
    /// conserves light exactly by construction.
    public let weight: Double

    public init(level: Int, cell: SIMD3<Int64>, sizePc: Double, center: SIMD3<Double>,
                power: Double, weight: Double) {
        self.level = level
        self.cell = cell
        self.sizePc = sizePc
        self.center = center
        self.power = power
        self.weight = weight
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
    public static let rootHalfCells: Int64 = 4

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

    /// The cell's density field value: the center for fine levels, a cell
    /// mean for coarse ones, where a center sample would alias away anything
    /// thinner than the cell, a 300 pc disk inside a 32 kpc cell included.
    public static func cellG(field: DensityField, level: Int, cell: SIMD3<Int64>) -> Double {
        let size = cellSize(level: level)
        let origin = SIMD3(Double(cell.x), Double(cell.y), Double(cell.z)) * size
        if level < Int(StarConstants.cascadeSampleLevel.value) {
            return field.g(origin + SIMD3(repeating: 0.5 * size))
        }
        return field.cellMean(origin: origin, size: size,
                              samplesPerAxis: Int(StarConstants.cascadeSamplesPerAxis.value))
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

    /// The emitted set for a camera position. A cell splits when it is both
    /// big on screen and dense enough to hold structure; both gates are
    /// smooth ramps, and a child's branch weight is its ancestors' split
    /// product, so weights telescope to one along any chain and the handoff
    /// conserves light exactly. `powerFor` supplies cell powers so a caller
    /// can cache the field work across rebuilds.
    public static func census(camera: SIMD3<Double>, mode: FieldMode,
                              powerFor: (Int, SIMD3<Int64>) -> Double) -> [CascadeCell] {
        var result: [CascadeCell] = []
        result.reserveCapacity(65536)
        let cap = Int(StarConstants.cascadeSplatCap.value)
        let top = Int(StarConstants.cascadeKMax.value)
        let root = cameraCell(camera, level: top)
        let refineSurface = StarConstants.cascadeRefineSurface.value
        let split0 = splitAngle(mode: mode)
        let split1 = split0 * (1 + StarConstants.lodFadeFrac.value)
        func visit(level: Int, cell: SIMD3<Int64>, branchWeight: Double) {
            guard result.count < cap else { return }
            let size = cellSize(level: level)
            let cellCenter = center(level: level, cell: cell)
            let cellPower = powerFor(level, cell)
            var split = 0.0
            if level > 0 {
                let angle = apparentAngle(center: cellCenter, size: size, camera: camera)
                let surfaceBrightness = cellPower / (size * size)
                split = ramp(angle, from: split0, to: split1)
                    * ramp(surfaceBrightness, from: refineSurface * 0.5, to: refineSurface)
            }
            if split < 1 {
                result.append(CascadeCell(level: level, cell: cell, sizePc: size, center: cellCenter,
                                          power: cellPower, weight: branchWeight * (1 - split)))
            }
            if split > 0 {
                let child = cell &* 2
                for dz in Int64(0)...1 {
                    for dy in Int64(0)...1 {
                        for dx in Int64(0)...1 {
                            visit(level: level - 1, cell: child &+ SIMD3(dx, dy, dz),
                                  branchWeight: branchWeight * split)
                        }
                    }
                }
            }
        }
        for dz in -rootHalfCells...rootHalfCells {
            for dy in -rootHalfCells...rootHalfCells {
                for dx in -rootHalfCells...rootHalfCells {
                    visit(level: top, cell: root &+ SIMD3(dx, dy, dz), branchWeight: 1)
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
