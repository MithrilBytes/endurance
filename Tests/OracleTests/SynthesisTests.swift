import Foundation
import simd
import Testing
@testable import Oracle

@Suite struct ImfTests {
    /// The analytic CDF of the two segment mass function.
    func cdf(_ m: Double) -> Double {
        if m <= Imf.massMin { return 0 }
        if m >= Imf.massMax { return 1 }
        if m < Imf.massBreak {
            return Imf.segmentIntegral(Imf.massMin, m, alpha: StarConstants.imfAlphaLow.value) / Imf.totalWeight
        }
        let low = Imf.lowWeight
        let high = Imf.highCoefficient * Imf.segmentIntegral(Imf.massBreak, m, alpha: StarConstants.imfAlphaHigh.value)
        return (low + high) / Imf.totalWeight
    }

    @Test func ksDistanceMeetsTheGolden() throws {
        let golden = try Goldens.load("imf")
        let samples = Int(golden.parameter("samples"))
        var stream = Substream(cellKey: Kernel.seed64(Calibration.seedString), index: 4)
        var masses = [Double](repeating: 0, count: samples)
        for i in masses.indices { masses[i] = Imf.sample(stream.uniform(), floor: 0) }
        masses.sort()
        var distance = 0.0
        for (i, m) in masses.enumerated() {
            let c = cdf(m)
            distance = max(distance, abs(c - Double(i) / Double(samples)))
            distance = max(distance, abs(Double(i + 1) / Double(samples) - c))
        }
        #expect(golden.passes(distance), "KS distance \(distance) against \(golden.toleranceDescription)")
    }

    @Test func lowSegmentProbabilityIsTheDerivedValue() {
        // Independently derived by closed form integration.
        #expect(abs(Imf.lowSegmentProbability - 0.7608823653770327) < 1e-12)
    }

    @Test func tailProbabilitiesMatchTheDerivedValues() {
        #expect(abs(Imf.tailProbability(above: 1.0) - 0.096829947169525) < 1e-12)
        #expect(abs(Imf.tailProbability(above: 0.55) - 0.21119680503413765) < 1e-12)
        #expect(abs(Imf.tailProbability(above: 0.30) - 0.4110633593643512) < 1e-12)
        #expect(Imf.tailProbability(above: 0.08) == 1)
        #expect(Imf.tailProbability(above: 60) == 0)
    }

    @Test func meanLuminosityIsTheDerivedValue() {
        #expect(abs(Imf.meanLuminosity / 651.755729265366 - 1) < 1e-12)
    }

    @Test func truncatedSamplingRespectsTheFloor() {
        var stream = Substream(cellKey: 11, index: 8)
        for _ in 0..<10000 {
            let m = Imf.sample(stream.uniform(), floor: 0.55)
            #expect(m >= 0.55 && m <= Imf.massMax)
        }
    }

    @Test func sampleIsMonotoneInTheUniform() {
        var previous = 0.0
        for i in 0...1000 {
            let m = Imf.sample(Double(i) / 1000 * 0.999999, floor: 0)
            #expect(m >= previous)
            previous = m
        }
    }
}

@Suite struct PhotometryTests {
    @Test func continuityMeetsTheGolden() throws {
        let golden = try Goldens.load("ml_continuity")
        var gap = 0.0
        let pairs: [(Double, Double, Double, Double, Double)] = [
            (StarConstants.mlKnot1.value, Photometry.mlCoefficient1, StarConstants.mlExponent1.value,
             Photometry.mlCoefficient2, StarConstants.mlExponent2.value),
            (StarConstants.mlKnot2.value, Photometry.mlCoefficient2, StarConstants.mlExponent2.value,
             Photometry.mlCoefficient3, StarConstants.mlExponent3.value),
            (StarConstants.mlKnot3.value, Photometry.mlCoefficient3, StarConstants.mlExponent3.value,
             Photometry.mlCoefficient4, StarConstants.mlExponent4.value),
        ]
        for (knot, cLow, eLow, cHigh, eHigh) in pairs {
            let below = cLow * pow(knot, eLow)
            let above = cHigh * pow(knot, eHigh)
            gap = max(gap, abs(below - above) / below)
        }
        #expect(golden.passes(gap), "relative gap \(gap) against \(golden.toleranceDescription)")
    }

    @Test func coefficientsMatchTheDerivedValues() {
        #expect(abs(Photometry.mlCoefficient1 - 0.238175110010341) < 1e-12)
        #expect(abs(Photometry.mlCoefficient3 - 2.0.squareRoot()) < 1e-15)
        #expect(abs(Photometry.mlCoefficient4 - 31726.4676571471) < 1e-9)
        #expect(abs(Photometry.mrHighCoefficient - 1.29165943194629) < 1e-12)
    }

    @Test func luminosityIsAnchoredAtTheSun() {
        #expect(Photometry.luminosity(mass: 1) == 1)
    }

    @Test func radiusIsContinuousAtTheKnot() {
        let knot = StarConstants.mrKnot.value
        let below = StarConstants.mrLowCoefficient.value * pow(knot, StarConstants.mrLowExponent.value)
        let above = Photometry.mrHighCoefficient * pow(knot, StarConstants.mrHighExponent.value)
        #expect(abs(below - above) / below < 1e-12)
    }

    @Test func temperatureMatchesTheDerivedAnchors() {
        // Independently derived from the continuous laws.
        #expect(abs(Photometry.temperature(mass: 0.08) - 3023.18140096719) < 0.01)
        #expect(abs(Photometry.temperature(mass: 1) - 5606.26199752613) < 0.01)
        #expect(abs(Photometry.temperature(mass: 2) - 8380.04758050431) < 0.01)
    }

    @Test func temperatureClampBindsOnlyAtTheTop() {
        // The honest temperature crosses 45000 K at 33.32 solar masses.
        #expect(Photometry.temperature(mass: 33.0) < 45000)
        #expect(Photometry.temperature(mass: 33.7) == 45000)
        #expect(Photometry.temperature(mass: 60) == 45000)
        #expect(Photometry.temperature(mass: 0.08) > 2400)
    }

    @Test func chromaIsNormalizedToUnitLuminance() {
        for t in [2400.0, 3800, 5772, 9000, 25000, 45000] {
            let chroma = Photometry.chroma(temperature: t)
            #expect(abs(simd_dot(Locus.luma, chroma) - 1) < 1e-12)
            #expect(chroma.min() >= 0)
        }
    }

    @Test func hotStarsShareTheCeilingChromaticity() {
        #expect(Photometry.chroma(temperature: 45000) == Photometry.chroma(temperature: 25000))
    }
}
