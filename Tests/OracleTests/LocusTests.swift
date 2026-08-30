import Foundation
import simd
import Testing
@testable import Oracle

@Suite struct LocusTests {
    /// The reference locus: Planck's law integrated against the CIE 1931
    /// table, with the CIE value of the second radiation constant.
    static let c2 = 1.4388e-2

    static func reference(_ temperature: Double) -> (x: Double, y: Double) {
        var big = (x: 0.0, y: 0.0, z: 0.0)
        for (nm, xbar, ybar, zbar) in CieData.cmf {
            let wavelength = nm * 1e-9
            let radiance = pow(wavelength, -5) / (exp(c2 / (wavelength * temperature)) - 1)
            big.x += radiance * xbar
            big.y += radiance * ybar
            big.z += radiance * zbar
        }
        let total = big.x + big.y + big.z
        return (big.x / total, big.y / total)
    }

    @Test func kimApproximationMeetsTheGolden() throws {
        let golden = try Goldens.load("locus")
        let tMin = golden.parameter("tMin")
        let tMax = golden.parameter("tMax")
        let steps = Int(golden.parameter("steps"))
        var worst = 0.0
        var worstT = 0.0
        for i in 0...steps {
            // A log spaced grid weights the cool end, where the fit is worst.
            let t = tMin * pow(tMax / tMin, Double(i) / Double(steps))
            let kim = Locus.chromaticity(t)
            let truth = LocusTests.reference(t)
            let deviation = max(abs(kim.x - truth.x), abs(kim.y - truth.y))
            if deviation > worst {
                worst = deviation
                worstT = t
            }
        }
        #expect(golden.passes(worst), "max deviation \(worst) at \(Int(worstT)) K against \(golden.toleranceDescription)")
    }

    @Test func illuminantAAnchor() {
        // Blackbody chromaticity near 2856 K is the one locus point with a
        // universally published value: CIE standard illuminant A.
        let (x, y) = Locus.chromaticity(2856)
        #expect(abs(x - 0.44758) < 2e-3)
        #expect(abs(y - 0.40745) < 2e-3)
    }

    @Test func inputClampsToTheValidRange() {
        let cold = Locus.chromaticity(500)
        let coldEdge = Locus.chromaticity(1667)
        #expect(cold.x == coldEdge.x && cold.y == coldEdge.y)
        let hot = Locus.chromaticity(90000)
        let hotEdge = Locus.chromaticity(25000)
        #expect(hot.x == hotEdge.x && hot.y == hotEdge.y)
    }

    @Test func conversionClipsAndRenormalizes() {
        // 25000 K lands outside the Rec.709 gamut on the blue side; after
        // clipping, relative luminance must still be exactly 1.
        let (x, y) = Locus.chromaticity(25000)
        let rgb = Locus.linearRec709(x: x, y: y)
        #expect(abs(simd_dot(Locus.luma, rgb) - 1) < 1e-12)
        // Independently derived endpoint.
        #expect(abs(rgb.x - 0.727281) < 5e-3)
        #expect(abs(rgb.z - 1.92732) < 5e-3)
    }
}
