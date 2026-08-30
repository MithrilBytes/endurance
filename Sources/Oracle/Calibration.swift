import CryptoKit
import Foundation
import simd

/// Freeze time measurement machinery. Everything here is deterministic: the
/// calibration streams hang off a fixed seed string, so the recorded
/// constants and the goldens that guard them recompute to the same values on
/// the same architecture.
public enum Calibration {
    public static let seedString = "calibration"

    static func stream(_ index: UInt64) -> Substream {
        Substream(cellKey: Kernel.seed64(seedString), index: index)
    }

    /// Monte Carlo mean of the raw web density over a box of the given half
    /// width, WEB_MEAN_NORM's source of truth. The box spans many base
    /// wavelengths so the estimate is effectively ergodic.
    public static func webMeanRaw(seed: UInt64, samples: Int, halfWidthPc: Double = 70400) -> Double {
        let field = DensityField(mode: .web, seed: seed)
        var stream = stream(1)
        var sum = 0.0
        for _ in 0..<samples {
            let p = SIMD3((stream.uniform() * 2 - 1) * halfWidthPc,
                          (stream.uniform() * 2 - 1) * halfWidthPc,
                          (stream.uniform() * 2 - 1) * halfWidthPc)
            sum += field.webRaw(p)
        }
        return sum / Double(samples)
    }

    /// Distribution of the squared ridged sum, for choosing WEB_FLOOR: the
    /// fraction of sampled space that a floor would zero out.
    public static func webFloorQuantiles(seed: UInt64, samples: Int, halfWidthPc: Double = 70400) -> [Double] {
        let field = DensityField(mode: .web, seed: seed)
        var stream = stream(2)
        var values: [Double] = []
        values.reserveCapacity(samples)
        for _ in 0..<samples {
            let p = SIMD3((stream.uniform() * 2 - 1) * halfWidthPc,
                          (stream.uniform() * 2 - 1) * halfWidthPc,
                          (stream.uniform() * 2 - 1) * halfWidthPc)
            let v = field.webRidgedSum(p)
            values.append(v * v)
        }
        values.sort()
        return stride(from: 0.1, through: 0.9, by: 0.1).map { q in
            values[min(Int(Double(samples - 1) * q), samples - 1)]
        }
    }

    /// Monte Carlo mean of the raw spiral density over its normalization
    /// box, SPIRAL_MEAN_NORM's source of truth.
    public static func spiralMeanRaw(samples: Int) -> Double {
        var stream = stream(3)
        let r = StarConstants.spiralNormBoxRadiusPc.value
        let h = StarConstants.spiralNormBoxHeightPc.value
        var sum = 0.0
        for _ in 0..<samples {
            let p = SIMD3((stream.uniform() * 2 - 1) * r,
                          (stream.uniform() * 2 - 1) * r,
                          (stream.uniform() * 2 - 1) * h)
            sum += DensityField.spiralRaw(p)
        }
        return sum / Double(samples)
    }

    /// Mean star count per sector over a cube of sectors, for the counts
    /// golden. With the uniform field the analytic value is lambda itself.
    public static func meanCount(seed: UInt64, mode: FieldMode, massFloor: Double, cubeSide: Int) -> Double {
        let field = DensityField(mode: mode, seed: seed)
        let half = Int64(cubeSide / 2)
        var total = 0
        for z in -half..<(Int64(cubeSide) - half) {
            for y in -half..<(Int64(cubeSide) - half) {
                for x in -half..<(Int64(cubeSide) - half) {
                    total += SectorGenerator.generate(seed: seed, coordinate: SIMD3(x, y, z),
                                                      field: field, massFloor: massFloor).vertices.count
                }
            }
        }
        return Double(total) / Double(cubeSide * cubeSide * cubeSide)
    }

    /// Fraction of empty sectors over a cube of sectors, for the voids
    /// golden.
    public static func voidFraction(seed: UInt64, mode: FieldMode, massFloor: Double, cubeSide: Int) -> Double {
        let field = DensityField(mode: mode, seed: seed)
        let half = Int64(cubeSide / 2)
        var empty = 0
        for z in -half..<(Int64(cubeSide) - half) {
            for y in -half..<(Int64(cubeSide) - half) {
                for x in -half..<(Int64(cubeSide) - half) {
                    if SectorGenerator.generate(seed: seed, coordinate: SIMD3(x, y, z),
                                                field: field, massFloor: massFloor).vertices.isEmpty {
                        empty += 1
                    }
                }
            }
        }
        return Double(empty) / Double(cubeSide * cubeSide * cubeSide)
    }

    /// SHA-256 of the packed star buffers, the determinism golden's digest.
    /// Three cubes of sectors two deep around a center, in lexicographic
    /// order: the uniform field at the origin exercises the whole synthesis
    /// chain, the web field at the origin pins down deterministic emptiness
    /// (the origin is a void for the golden seed), and the web field around
    /// sector (0, 25, 0) sits on a filament and exercises the rejection path.
    public static let digestRegions: [(mode: FieldMode, center: SIMD3<Int64>)] = [
        (.uniform, SIMD3(0, 0, 0)),
        (.web, SIMD3(0, 0, 0)),
        (.web, SIMD3(0, 25, 0)),
    ]

    public static func determinismDigest(seed: UInt64, massFloor: Double, halfSide: Int64) -> String {
        var hasher = SHA256()
        for region in digestRegions {
            let field = DensityField(mode: region.mode, seed: seed)
            for x in -halfSide...halfSide {
                for y in -halfSide...halfSide {
                    for z in -halfSide...halfSide {
                        let sector = SectorGenerator.generate(seed: seed, coordinate: region.center &+ SIMD3(x, y, z),
                                                              field: field, massFloor: massFloor)
                        hasher.update(data: Data(SectorGenerator.packed(sector)))
                    }
                }
            }
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// The luminosity weighted population mean chromaticity over the mass
    /// function, CASCADE_CHROMA's source of truth: the integral of chroma
    /// times luminosity times the mass density, over the integral of
    /// luminosity times the mass density, by midpoint quadrature on a log
    /// mass grid.
    public static func cascadeChroma(steps: Int = 65536) -> SIMD3<Double> {
        let logMin = log(Imf.massMin)
        let logMax = log(Imf.massMax)
        let dLog = (logMax - logMin) / Double(steps)
        var weighted = SIMD3<Double>(repeating: 0)
        var totalLight = 0.0
        for i in 0..<steps {
            let m = exp(logMin + (Double(i) + 0.5) * dLog)
            let alpha = m < Imf.massBreak ? StarConstants.imfAlphaLow.value : StarConstants.imfAlphaHigh.value
            let coefficient = m < Imf.massBreak ? 1.0 : Imf.highCoefficient
            // Density in mass times the log grid measure dm = m dLog.
            let density = coefficient * pow(m, 1 - alpha) * dLog
            let star = Photometry.synthesize(mass: m)
            let light = star.luminosity * density
            weighted += star.chroma * light
            totalLight += light
        }
        return weighted / totalLight
    }
}
