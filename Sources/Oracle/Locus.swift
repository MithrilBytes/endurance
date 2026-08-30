import Foundation
import simd

/// The Kim approximation to the CIE Planckian locus, valid 1667 to 25000 K,
/// and the conversion from xyY to linear Rec.709. Kim, B. et al., 2002. No
/// gamma is applied anywhere before the present pass; the pipeline is linear
/// HDR end to end.
public enum Locus {
    /// CIE 1931 chromaticity of a blackbody at the given temperature.
    /// Cubic rationals in 1/T for x, cubics in x for y, three ranges.
    public static func chromaticity(_ temperature: Double) -> (x: Double, y: Double) {
        let t = min(max(temperature, 1667.0), 25000.0)
        let u = 1000.0 / t
        let u2 = u * u
        let u3 = u2 * u
        let x: Double
        if t <= 4000.0 {
            x = -0.2661239 * u3 - 0.2343589 * u2 + 0.8776956 * u + 0.179910
        } else {
            x = -3.0258469 * u3 + 2.1070379 * u2 + 0.2226347 * u + 0.240390
        }
        let x2 = x * x
        let x3 = x2 * x
        let y: Double
        if t <= 2222.0 {
            y = -1.1063814 * x3 - 1.34811020 * x2 + 2.18555832 * x - 0.20219683
        } else if t <= 4000.0 {
            y = -0.9549476 * x3 - 1.37418593 * x2 + 2.09137015 * x - 0.16748867
        } else {
            y = 3.0817580 * x3 - 5.87338670 * x2 + 3.75112997 * x - 0.37001483
        }
        return (x, y)
    }

    /// Rows of the XYZ to linear Rec.709 matrix, BT.709 primaries, D65 white.
    /// ITU-R BT.709 and IEC 61966-2-1.
    static let toR = SIMD3(3.2404542, -1.5371385, -0.4985314)
    static let toG = SIMD3(-0.9692660, 1.8760108, 0.0415560)
    static let toB = SIMD3(0.0556434, -0.2040259, 1.0572252)

    /// BT.709 relative luminance coefficients, the Y row of RGB to XYZ.
    public static let luma = SIMD3(0.2126729, 0.7151522, 0.0721750)

    /// xyY with Y = 1 to linear Rec.709, negative lobes clipped and the
    /// result renormalized so relative luminance is exactly 1. Keeping Y at 1
    /// is what lets the vertex layout carry chroma and luminosity separately.
    public static func linearRec709(x: Double, y: Double) -> SIMD3<Double> {
        let xyz = SIMD3(x / y, 1.0, (1.0 - x - y) / y)
        var rgb = SIMD3(simd_dot(toR, xyz), simd_dot(toG, xyz), simd_dot(toB, xyz))
        rgb = simd_max(rgb, SIMD3<Double>(repeating: 0))
        let relative = simd_dot(luma, rgb)
        return rgb / relative
    }
}
