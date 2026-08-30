import Foundation
import Oracle

/// Development commands behind the freeze ceremony: `calibrate` prints the
/// measured constants a GEN_VERSION bump would re-record, `freeze` prints
/// the golden values that depend on them. Neither touches the GPU.
enum Dev {
    static func calibrate(_ options: Options) {
        let seed = Kernel.seed64(options.seedString)
        print("IMF_P1 \(Imf.lowSegmentProbability)")
        print("IMF_MEAN_L \(Imf.meanLuminosity)")
        print("ML_COEFFS \(Photometry.mlCoefficient1) 1 \(Photometry.mlCoefficient3) \(Photometry.mlCoefficient4)")
        print("MR_HIGH_COEFF \(Photometry.mrHighCoefficient)")
        print("P(m>1.0) \(Imf.tailProbability(above: 1.0))")
        print("P(m>0.55) \(Imf.tailProbability(above: 0.55))")
        print("P(m>0.30) \(Imf.tailProbability(above: 0.30))")
        let chroma = Calibration.cascadeChroma()
        print("CASCADE_CHROMA \(chroma.x) \(chroma.y) \(chroma.z)")
        let quantiles = Calibration.webFloorQuantiles(seed: seed, samples: 400_000)
        print("v^2 deciles \(quantiles.map { String(format: "%.4f", $0) }.joined(separator: " "))")
        print("WEB_MEAN_RAW \(Calibration.webMeanRaw(seed: seed, samples: 4_000_000))")
        print("SPIRAL_MEAN_RAW \(Calibration.spiralMeanRaw(samples: 4_000_000))")
    }

    static func freeze(_ options: Options) {
        let seed = Kernel.seed64(options.seedString)
        print("lambda(0.55) \(0.12 * 32768 * Imf.tailProbability(above: 0.55))")
        print("counts mean uniform 4096 \(Calibration.meanCount(seed: seed, mode: .uniform, massFloor: 0.55, cubeSide: 16))")
        print("determinism digest \(Calibration.determinismDigest(seed: seed, massFloor: 0.55, halfSide: 2))")
        print("voids fraction 32^3 \(Calibration.voidFraction(seed: seed, mode: .web, massFloor: 0.55, cubeSide: 32))")
    }
}
