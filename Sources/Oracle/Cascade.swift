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
    /// N0 times the mean luminosity times g at the center times the cell
    /// volume, in solar luminosities. The renderer applies K_EXPOSURE over
    /// distance squared, the same radiometry as a star.
    public let power: Double
}

/// The far cascade: clipmap rings in three dimensions on the sector lattice,
/// levels doubling in cell size up to a cell wider than a galaxy. The cell
/// set is a pure function of (seed, camera cell); the cross fade weight is a
/// pure function of camera distance, evaluated per frame in the vertex
/// function and here for the oracle. Cheap enough that the oracle checks the
/// splats one by one.
public enum Cascade {
    /// Cells per region side, from the shell depth: three cells each way
    /// plus the camera cell plus one on each side, so the fade band at
    /// Chebyshev distance half times (1 - LOD_FADE_FRAC) to half is covered
    /// on both sides at any camera offset within its cell.
    public static let regionCells: Int64 = 2 * Int64(StarConstants.cascadeShellR.value) + 3

    public static func cellSize(level: Int) -> Double {
        StarConstants.cellPc.value * Double(1 << level)
    }

    /// The analytic radiance numerator for one cell.
    public static func power(field: DensityField, level: Int, cell: SIMD3<Int64>) -> Double {
        let size = cellSize(level: level)
        let center = (SIMD3(Double(cell.x), Double(cell.y), Double(cell.z)) + 0.5) * size
        return StarConstants.n0Density.value * Imf.meanLuminosity * field.g(center) * size * size * size
    }

    /// Smooth ramp from 0 at `from` to 1 at `to`.
    public static func ramp(_ x: Double, from: Double, to: Double) -> Double {
        guard to > from else { return x < from ? 0 : 1 }
        let t = min(max((x - from) / (to - from), 0), 1)
        return t * t * (3 - 2 * t)
    }

    /// Chebyshev distance from the camera in the given cell size's units.
    static func chebyshev(_ center: SIMD3<Double>, _ camera: SIMD3<Double>, size: Double) -> Double {
        let offset = (center - camera) / size
        return max(abs(offset.x), max(abs(offset.y), abs(offset.z)))
    }

    /// The fade out toward a level's region edge, a ramp over the outer
    /// LOD_FADE_FRAC of the region half width.
    static func fadeOut(_ chebyshev: Double) -> Double {
        let half = Double(regionCells) / 2
        return 1.0 - ramp(chebyshev, from: half * (1 - StarConstants.lodFadeFrac.value), to: half)
    }

    /// The cross fade weight for a cell: a fade out toward this level's
    /// region edge, times a fade in that is one minus the mean of the eight
    /// children's fade outs, so each parent takes over exactly the radiance
    /// its children hand off and the total is conserved wherever g is smooth
    /// inside a cell. The star exclusion fades the cascade out where
    /// resolved stars carry the light; that swap is honest to about a
    /// thousandth of a percent because the mean luminosity is dominated by
    /// the same bright tail the sectors resolve.
    public static func weight(level: Int, center: SIMD3<Double>, camera: SIMD3<Double>,
                              starsExclusionRadiusPc: Double) -> Double {
        let size = cellSize(level: level)
        let out = level == Int(StarConstants.cascadeKMax.value)
            ? 1.0
            : fadeOut(chebyshev(center, camera, size: size))
        var inner = 1.0
        if level > 0 {
            let quarter = size / 4
            var handedOff = 0.0
            for dz in [-quarter, quarter] {
                for dy in [-quarter, quarter] {
                    for dx in [-quarter, quarter] {
                        let child = center + SIMD3(dx, dy, dz)
                        handedOff += 1.0 - fadeOut(chebyshev(child, camera, size: size / 2))
                    }
                }
            }
            inner = handedOff / 8
        }
        var weight = out * inner
        if starsExclusionRadiusPc > 0, weight > 0 {
            let distance = simd_length(center - camera)
            weight *= ramp(distance, from: starsExclusionRadiusPc * (1 - StarConstants.lodFadeFrac.value),
                           to: starsExclusionRadiusPc)
        }
        return weight
    }

    /// Every cell of every level's region for the given camera position.
    /// Regions are centered on the camera cell; the set only changes when
    /// the camera crosses a level cell boundary. Order is deterministic:
    /// level ascending, then z, y, x.
    public static func cells(field: DensityField, camera: SIMD3<Double>) -> [CascadeCell] {
        var result: [CascadeCell] = []
        result.reserveCapacity(Int(regionCells * regionCells * regionCells) * (Int(StarConstants.cascadeKMax.value) + 1))
        for level in 0...Int(StarConstants.cascadeKMax.value) {
            let size = cellSize(level: level)
            let cameraCell = SIMD3<Int64>(
                Int64((camera.x / size).rounded(.down)),
                Int64((camera.y / size).rounded(.down)),
                Int64((camera.z / size).rounded(.down)))
            let origin = cameraCell &- SIMD3<Int64>(repeating: (regionCells - 1) / 2)
            for dz in 0..<regionCells {
                for dy in 0..<regionCells {
                    for dx in 0..<regionCells {
                        let cell = origin &+ SIMD3(dx, dy, dz)
                        let center = (SIMD3(Double(cell.x), Double(cell.y), Double(cell.z)) + 0.5) * size
                        result.append(CascadeCell(
                            level: level, cell: cell, sizePc: size, center: center,
                            power: power(field: field, level: level, cell: cell)))
                    }
                }
            }
        }
        return result
    }
}
