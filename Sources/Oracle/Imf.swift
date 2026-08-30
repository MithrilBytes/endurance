import Foundation

/// The Kroupa initial mass function: two power law segments, continuous at
/// the break, truncated to [0.08, 60] solar masses. Sampling is by closed
/// form inverse transform from a single uniform.
public enum Imf {
    static var alphaLow: Double { StarConstants.imfAlphaLow.value }
    static var alphaHigh: Double { StarConstants.imfAlphaHigh.value }
    public static var massMin: Double { StarConstants.imfMassMin.value }
    public static var massBreak: Double { StarConstants.imfMassBreak.value }
    public static var massMax: Double { StarConstants.imfMassMax.value }

    /// Integral of m to the minus alpha over [a, b], alpha not 1.
    static func segmentIntegral(_ a: Double, _ b: Double, alpha: Double) -> Double {
        (pow(b, 1 - alpha) - pow(a, 1 - alpha)) / (1 - alpha)
    }

    /// Continuity at the break sets the high segment's coefficient relative
    /// to the low segment's: 0.5 to the power alphaHigh minus alphaLow.
    static let highCoefficient = pow(StarConstants.imfMassBreak.value,
                                     StarConstants.imfAlphaHigh.value - StarConstants.imfAlphaLow.value)

    /// Unnormalized segment weights with the low coefficient set to 1.
    static let lowWeight = segmentIntegral(StarConstants.imfMassMin.value, StarConstants.imfMassBreak.value,
                                           alpha: StarConstants.imfAlphaLow.value)
    static let highWeight = highCoefficient * segmentIntegral(StarConstants.imfMassBreak.value, StarConstants.imfMassMax.value,
                                                              alpha: StarConstants.imfAlphaHigh.value)
    static let totalWeight = lowWeight + highWeight

    /// P1: the probability a draw lands in the low segment.
    public static let lowSegmentProbability = lowWeight / totalWeight

    /// P(m > floor) under the full mass function.
    public static func tailProbability(above floor: Double) -> Double {
        if floor <= massMin { return 1 }
        if floor >= massMax { return 0 }
        if floor < massBreak {
            let low = segmentIntegral(floor, massBreak, alpha: alphaLow)
            return (low + highWeight) / totalWeight
        }
        return highCoefficient * segmentIntegral(floor, massMax, alpha: alphaHigh) / totalWeight
    }

    /// Invert one power law segment: t in [0, 1] to a mass in [a, b].
    static func invertSegment(_ t: Double, _ a: Double, _ b: Double, alpha: Double) -> Double {
        let e = 1 - alpha
        let pa = pow(a, e)
        let pb = pow(b, e)
        return pow(pa + t * (pb - pa), 1 / e)
    }

    /// Inverse transform of the mass function truncated below at `floor`,
    /// from one uniform. The truncation to the bright tail is the single
    /// largest stylization in the program, and it is named: everything below
    /// the preset mass floor does not exist among resolved stars.
    public static func sample(_ u: Double, floor massFloor: Double) -> Double {
        let floorMass = max(massFloor, massMin)
        if floorMass >= massBreak {
            return invertSegment(u, floorMass, massMax, alpha: alphaHigh)
        }
        let low = segmentIntegral(floorMass, massBreak, alpha: alphaLow)
        let pLow = low / (low + highWeight)
        if u < pLow {
            return invertSegment(u / pLow, floorMass, massBreak, alpha: alphaLow)
        }
        return invertSegment((u - pLow) / (1 - pLow), massBreak, massMax, alpha: alphaHigh)
    }

    /// E[L]: the mean luminosity per star over the whole mass function, by
    /// exact piecewise power law integration over the combined knots of the
    /// mass function and the mass luminosity law. About 652 solar; the mean
    /// is dominated by the rare bright end.
    public static let meanLuminosity: Double = {
        let knots = [massMin, StarConstants.mlKnot1.value, massBreak,
                     StarConstants.mlKnot2.value, StarConstants.mlKnot3.value, massMax]
        var total = 0.0
        for i in 0..<(knots.count - 1) {
            let a = knots[i], b = knots[i + 1]
            let mid = 0.5 * (a + b)
            let alpha = mid < massBreak ? alphaLow : alphaHigh
            let coefficient = mid < massBreak ? 1.0 : highCoefficient
            let (c, e) = Photometry.mlSegment(mass: mid)
            let power = e - alpha + 1
            total += coefficient * c * (pow(b, power) - pow(a, power)) / power
        }
        return total / totalWeight
    }()
}
