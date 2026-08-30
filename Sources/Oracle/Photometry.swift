import Foundation
import simd

/// One mass draw determines everything about a star: luminosity, radius,
/// temperature, chromaticity. Everything here is double precision; the
/// renderer consumes the packed results and never recomputes them.
public enum Photometry {
    /// The four segment mass luminosity law, coefficients solved for C0
    /// continuity at the knots and anchored at L(1) = 1 on the second
    /// segment. The ml_continuity golden holds the knots to a relative gap
    /// under 1e-6.
    public static let mlCoefficient1 = pow(StarConstants.mlKnot1.value,
                                           StarConstants.mlExponent2.value - StarConstants.mlExponent1.value)
    public static let mlCoefficient2 = 1.0
    public static let mlCoefficient3 = pow(StarConstants.mlKnot2.value,
                                           StarConstants.mlExponent2.value - StarConstants.mlExponent3.value)
    public static let mlCoefficient4 = mlCoefficient3 * pow(StarConstants.mlKnot3.value,
                                                            StarConstants.mlExponent3.value - StarConstants.mlExponent4.value)

    /// Coefficient and exponent of the mass luminosity segment containing
    /// the given mass.
    public static func mlSegment(mass m: Double) -> (coefficient: Double, exponent: Double) {
        if m < StarConstants.mlKnot1.value { return (mlCoefficient1, StarConstants.mlExponent1.value) }
        if m < StarConstants.mlKnot2.value { return (mlCoefficient2, StarConstants.mlExponent2.value) }
        if m < StarConstants.mlKnot3.value { return (mlCoefficient3, StarConstants.mlExponent3.value) }
        return (mlCoefficient4, StarConstants.mlExponent4.value)
    }

    /// Luminosity in solar units.
    public static func luminosity(mass m: Double) -> Double {
        let (c, e) = mlSegment(mass: m)
        return c * pow(m, e)
    }

    /// The high mass radius coefficient, re-solved for continuity at the
    /// knot; 1.291659 against the cited 1.33.
    public static let mrHighCoefficient = StarConstants.mrLowCoefficient.value
        * pow(StarConstants.mrKnot.value, StarConstants.mrLowExponent.value - StarConstants.mrHighExponent.value)

    /// Radius in solar units. Demircan and Kahraman 1991.
    public static func radius(mass m: Double) -> Double {
        if m < StarConstants.mrKnot.value {
            return StarConstants.mrLowCoefficient.value * pow(m, StarConstants.mrLowExponent.value)
        }
        return mrHighCoefficient * pow(m, StarConstants.mrHighExponent.value)
    }

    /// Effective temperature in kelvin from Stefan and Boltzmann with the
    /// IAU nominal solar value, clamped. The clamp is stylized: it keeps O
    /// stars inside the range where the chromaticity fit behaves.
    public static func temperature(mass m: Double) -> Double {
        let l = luminosity(mass: m)
        let r = radius(mass: m)
        let t = StarConstants.tSun.value * pow(l / (r * r), 0.25)
        return min(max(t, StarConstants.tClampLow.value), StarConstants.tClampHigh.value)
    }

    /// Linear Rec.709 chromaticity normalized to Y = 1 for the given
    /// temperature, through the Kim locus. Hotter stars than CHROMA_T_MAX
    /// use its chromaticity while keeping their true luminosity.
    public static func chroma(temperature t: Double) -> SIMD3<Double> {
        let clamped = min(max(t, StarConstants.chromaTemperatureMin.value), StarConstants.chromaTemperatureMax.value)
        let (x, y) = Locus.chromaticity(clamped)
        return Locus.linearRec709(x: x, y: y)
    }

    /// The full chain from one mass: everything the vertex layout stores.
    public struct Star: Sendable {
        public let mass: Double
        public let luminosity: Double
        public let radius: Double
        public let temperature: Double
        public let chroma: SIMD3<Double>
    }

    public static func synthesize(mass m: Double) -> Star {
        let l = luminosity(mass: m)
        let r = radius(mass: m)
        let t = temperature(mass: m)
        return Star(mass: m, luminosity: l, radius: r, temperature: t, chroma: chroma(temperature: t))
    }
}
