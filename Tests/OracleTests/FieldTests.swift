import Foundation
import Testing
@testable import Oracle

@Suite struct FieldTests {
    @Test func webMeanMeetsTheGolden() throws {
        let golden = try Goldens.load("web_mean")
        let measured = Calibration.webMeanRaw(seed: Goldens.seed, samples: Int(golden.parameter("samples")))
        #expect(golden.passes(measured), "raw web mean \(measured) against \(golden.expected)")
    }

    @Test func normalizedWebMeanIsOne() {
        let field = DensityField(mode: .web, seed: Goldens.seed)
        var stream = Substream(cellKey: Kernel.seed64(Calibration.seedString), index: 6)
        var sum = 0.0
        let n = 400_000
        for _ in 0..<n {
            let p = SIMD3((stream.uniform() * 2 - 1) * 70400,
                          (stream.uniform() * 2 - 1) * 70400,
                          (stream.uniform() * 2 - 1) * 70400)
            sum += field.g(p)
        }
        #expect(abs(sum / Double(n) - 1) < 0.02)
    }

    @Test func ridgedSumStaysInBounds() {
        let field = DensityField(mode: .web, seed: 123)
        var stream = Substream(cellKey: 5, index: 1)
        for _ in 0..<20000 {
            let p = SIMD3((stream.uniform() * 2 - 1) * 50000,
                          (stream.uniform() * 2 - 1) * 50000,
                          (stream.uniform() * 2 - 1) * 50000)
            let v = field.webRidgedSum(p)
            #expect(v >= 0 && v <= 1)
        }
    }

    @Test func webIsSeedDependent() {
        let a = DensityField(mode: .web, seed: 1)
        let b = DensityField(mode: .web, seed: 2)
        let p = SIMD3(700.0, -300, 1500)
        #expect(a.webRidgedSum(p) != b.webRidgedSum(p))
    }

    @Test func spiralMeanMatchesTheRecordedConstant() {
        let measured = Calibration.spiralMeanRaw(samples: 400_000)
        #expect(abs(measured / StarConstants.spiralMeanNorm.value - 1) < 0.02)
    }

    @Test func spiralShowsItsStructure() {
        // Density on an arm ridge beats the interarm at the same radius, and
        // the disk midplane beats altitude.
        let inPlane = DensityField.spiralRaw(SIMD3(2600, 0, 0))
        let above = DensityField.spiralRaw(SIMD3(2600, 0, 900))
        #expect(inPlane > above)
        let center = DensityField.spiralRaw(SIMD3(0, 0, 0))
        let edge = DensityField.spiralRaw(SIMD3(12000, 0, 0))
        #expect(center > edge)
    }

    @Test func uniformIsExactlyOne() {
        let field = DensityField(mode: .uniform, seed: 9)
        #expect(field.g(SIMD3(1e6, -2e5, 3e4)) == 1)
    }

    @Test func noiseIsContinuousAcrossLatticeBoundaries() {
        // Quintic fade means no jump at integer lattice points of any octave.
        let field = DensityField(mode: .web, seed: 77)
        let wavelength = StarConstants.webWavelengthPc.value
        let epsilon = 1e-7
        for i in 0..<20 {
            let boundary = Double(i - 10) * wavelength
            let below = field.webRidgedSum(SIMD3(boundary - epsilon, 137.5, -841.25))
            let above = field.webRidgedSum(SIMD3(boundary + epsilon, 137.5, -841.25))
            #expect(abs(below - above) < 1e-4)
        }
    }
}
