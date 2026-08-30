import Foundation
import simd

/// The packed 16 byte vertex the arena stores and the draw pass consumes.
/// Position is relative to the sector origin in parsecs; half precision over
/// a 32 pc sector resolves to about 0.03 pc. Luminosity spans 21 octaves,
/// which is why it is stored in log2 and expanded in the vertex function.
public struct StarVertex: Sendable, Equatable {
    public var px: Float16
    public var py: Float16
    public var pz: Float16
    public var cr: Float16
    public var cg: Float16
    public var cb: Float16
    public var log2Luminosity: Float16
    public var flags: UInt16

    public init(px: Float16, py: Float16, pz: Float16,
                cr: Float16, cg: Float16, cb: Float16,
                log2Luminosity: Float16, flags: UInt16) {
        self.px = px
        self.py = py
        self.pz = pz
        self.cr = cr
        self.cg = cg
        self.cb = cb
        self.log2Luminosity = log2Luminosity
        self.flags = flags
    }
}

/// One realized sector: a pure function of (seed, address), never stored.
public struct SectorRealization: Sendable {
    public let coordinate: SIMD3<Int64>
    public let lambda: Double
    public let vertices: [StarVertex]

    public var originPc: SIMD3<Double> {
        SIMD3(Double(coordinate.x), Double(coordinate.y), Double(coordinate.z)) * StarConstants.cellPc.value
    }
}

/// Generates sectors from the deterministic kernel. Within a star, exactly
/// DRAWS_PER_STAR uniforms are consumed in a fixed order whether or not a
/// branch uses them, so a refactor cannot silently shift a stream; the
/// substreams golden enforces it.
public enum SectorGenerator {
    /// The expected rendered count for a sector, derived rather than tuned:
    /// density, cell volume, the mass function tail, and the density field
    /// at the sector center, capped at LAMBDA_MAX.
    public static func lambda(coordinate: SIMD3<Int64>, field: DensityField, massFloor: Double) -> Double {
        let cell = StarConstants.cellPc.value
        let center = (SIMD3(Double(coordinate.x), Double(coordinate.y), Double(coordinate.z)) + 0.5) * cell
        let expected = StarConstants.n0Density.value * cell * cell * cell
            * Imf.tailProbability(above: massFloor) * field.g(center)
        return min(expected, StarConstants.lambdaMax.value)
    }

    /// Substream indices: 0 draws the Poisson count, star i uses 16 + i.
    static let starSubstreamBase: UInt64 = 16

    /// `lambdaOverride` exists for the substreams golden, which perturbs the
    /// expected count to prove no star's draws depend on it.
    public static func generate(seed: UInt64, coordinate: SIMD3<Int64>, field: DensityField, massFloor: Double,
                                lambdaOverride: Double? = nil) -> SectorRealization {
        let cell = StarConstants.cellPc.value
        let key = Kernel.cellKey(seed: seed, coordinate.x, coordinate.y, coordinate.z)
        let origin = SIMD3(Double(coordinate.x), Double(coordinate.y), Double(coordinate.z)) * cell
        let center = origin + SIMD3(repeating: 0.5 * cell)
        let gCenter = field.g(center)
        let expected = lambdaOverride ?? min(StarConstants.n0Density.value * cell * cell * cell
                                             * Imf.tailProbability(above: massFloor) * gCenter,
                                             StarConstants.lambdaMax.value)
        var countStream = Substream(cellKey: key, index: 0)
        let count = countStream.poisson(lambda: expected)

        var vertices: [StarVertex] = []
        vertices.reserveCapacity(count)
        for star in 0..<count {
            var stream = Substream(cellKey: key, index: starSubstreamBase + UInt64(star))
            // The fixed draw order: nine candidate coordinates, three
            // acceptance draws, one mass draw, three spares.
            var draws = [Double](repeating: 0, count: Int(StarConstants.drawsPerStar.value))
            for i in draws.indices { draws[i] = stream.uniform() }

            // Fixed count rejection against g: three candidates, accept the
            // first with u below g at the candidate over g at the center
            // plus 0.1, else keep the third. This sharpens filaments below
            // sector resolution at bounded, deterministic cost.
            var chosen = 2
            let ceiling = gCenter + 0.1
            for candidate in 0..<3 {
                let fraction = SIMD3(draws[candidate * 3], draws[candidate * 3 + 1], draws[candidate * 3 + 2])
                let world = origin + fraction * cell
                if draws[9 + candidate] < field.g(world) / ceiling {
                    chosen = candidate
                    break
                }
            }
            let fraction = SIMD3(draws[chosen * 3], draws[chosen * 3 + 1], draws[chosen * 3 + 2])
            let local = fraction * cell

            let mass = Imf.sample(draws[12], floor: massFloor)
            let star = Photometry.synthesize(mass: mass)
            vertices.append(StarVertex(
                px: Float16(local.x), py: Float16(local.y), pz: Float16(local.z),
                cr: Float16(star.chroma.x), cg: Float16(star.chroma.y), cb: Float16(star.chroma.z),
                log2Luminosity: Float16(log2(star.luminosity)),
                flags: 0))
        }
        return SectorRealization(coordinate: coordinate, lambda: expected, vertices: vertices)
    }

    /// The packed bytes of a realization, little endian field order, for
    /// hashing and upload. The layout is asserted to be exactly 16 bytes
    /// with no padding.
    public static func packed(_ realization: SectorRealization) -> [UInt8] {
        precondition(MemoryLayout<StarVertex>.stride == 16 && MemoryLayout<StarVertex>.size == 16)
        return realization.vertices.withUnsafeBytes { Array($0) }
    }
}
