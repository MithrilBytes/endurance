import Foundation
import Oracle
import simd

if CommandLine.arguments.dropFirst().first == "constants" {
    FileHandle.standardOutput.write(Data(MetalHeader.render().utf8))
    exit(0)
}

// Placeholder entry point while the oracle is built out; the calibrate
// command measures the freeze constants.
if CommandLine.arguments.dropFirst().first == "calibrate" {
    let seed = Kernel.seed64("andromeda")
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

if CommandLine.arguments.dropFirst().first == "freeze" {
    let seed = Kernel.seed64("andromeda")
    print("lambda(0.55) \(0.12 * 32768 * Imf.tailProbability(above: 0.55))")
    let clock = ContinuousClock()
    let countsTime = clock.measure {
        print("counts mean uniform 4096 \(Calibration.meanCount(seed: seed, mode: .uniform, massFloor: 0.55, cubeSide: 16))")
    }
    print("counts seconds \(countsTime)")
    let digestTime = clock.measure {
        print("determinism digest \(Calibration.determinismDigest(seed: seed, massFloor: 0.55, halfSide: 2))")
    }
    print("digest seconds \(digestTime)")
    let voidsTime = clock.measure {
        print("voids fraction 32^3 \(Calibration.voidFraction(seed: seed, mode: .web, massFloor: 0.55, cubeSide: 32))")
    }
    print("voids seconds \(voidsTime)")
}
