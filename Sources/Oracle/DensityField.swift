import Foundation
import simd

public enum FieldMode: String, CaseIterable, Sendable {
    case web, spiral, uniform
}

/// The density field g(x), normalized so its spatial mean is 1. It modulates
/// the sector mean and is the entire difference between a boring star
/// sprinkle and structure.
public struct DensityField: Sendable {
    public let mode: FieldMode
    public let seed: UInt64

    /// Lattice domain keys, one per web octave, derived from the seed so a
    /// reseed reshapes the filaments.
    let octaveKeys: [UInt64]

    /// ASCII "webfield": the domain separator for the noise lattice, so the
    /// noise can never collide with sector substreams.
    static let webDomain: UInt64 = 0x7765_6266_6965_6C64

    public init(mode: FieldMode, seed: UInt64) {
        self.mode = mode
        self.seed = seed
        let octaves = Int(StarConstants.webOctaves.value)
        octaveKeys = (0..<octaves).map { Kernel.mix64(seed ^ (DensityField.webDomain &+ UInt64($0)) &* Kernel.phi64) }
    }

    public func g(_ p: SIMD3<Double>) -> Double {
        switch mode {
        case .uniform: return 1
        case .web: return webG(p)
        case .spiral: return DensityField.spiralG(p)
        }
    }

    // MARK: The web

    /// Quintic fade, C2 at the lattice.
    @inline(__always)
    static func fade(_ t: Double) -> Double {
        t * t * t * (t * (t * 6 - 15) + 10)
    }

    /// Value noise in [0, 1): hashed lattice corners, trilinear with quintic
    /// fade.
    func valueNoise(_ q: SIMD3<Double>, octave: Int) -> Double {
        let key = octaveKeys[octave]
        let fx = q.x.rounded(.down), fy = q.y.rounded(.down), fz = q.z.rounded(.down)
        let ix = Int64(fx), iy = Int64(fy), iz = Int64(fz)
        let tx = DensityField.fade(q.x - fx)
        let ty = DensityField.fade(q.y - fy)
        let tz = DensityField.fade(q.z - fz)
        @inline(__always)
        func corner(_ dx: Int64, _ dy: Int64, _ dz: Int64) -> Double {
            Double(Kernel.latticeKey(key, ix &+ dx, iy &+ dy, iz &+ dz) >> 11) * 0x1p-53
        }
        let c000 = corner(0, 0, 0), c100 = corner(1, 0, 0)
        let c010 = corner(0, 1, 0), c110 = corner(1, 1, 0)
        let c001 = corner(0, 0, 1), c101 = corner(1, 0, 1)
        let c011 = corner(0, 1, 1), c111 = corner(1, 1, 1)
        let x00 = c000 + (c100 - c000) * tx
        let x10 = c010 + (c110 - c010) * tx
        let x01 = c001 + (c101 - c001) * tx
        let x11 = c011 + (c111 - c011) * tx
        let y0 = x00 + (x10 - x00) * ty
        let y1 = x01 + (x11 - x01) * ty
        return y0 + (y1 - y0) * tz
    }

    /// The ridged sum v in [0, 1]: per octave r = (1 - |2n - 1|) squared,
    /// weighted by gain per octave and normalized by the weight total.
    public func webRidgedSum(_ p: SIMD3<Double>) -> Double {
        let wavelength = StarConstants.webWavelengthPc.value
        let lacunarity = StarConstants.webLacunarity.value
        let gain = StarConstants.webGain.value
        var frequency = 1.0 / wavelength
        var amplitude = 1.0
        var sum = 0.0
        var norm = 0.0
        for octave in 0..<octaveKeys.count {
            let n = valueNoise(p * frequency, octave: octave)
            let ridge = 1.0 - abs(2.0 * n - 1.0)
            sum += amplitude * ridge * ridge
            norm += amplitude
            frequency *= lacunarity
            amplitude *= gain
        }
        return sum / norm
    }

    /// The web density: proportional to max(0, v squared minus the floor),
    /// divided by the recorded Monte Carlo mean so the spatial mean is 1.
    func webG(_ p: SIMD3<Double>) -> Double {
        let v = webRidgedSum(p)
        return max(0, v * v - StarConstants.webFloor.value) / StarConstants.webMeanNorm.value
    }

    /// The raw web density before normalization, for calibration.
    public func webRaw(_ p: SIMD3<Double>) -> Double {
        let v = webRidgedSum(p)
        return max(0, v * v - StarConstants.webFloor.value)
    }

    // MARK: The spiral

    /// The raw spiral density before normalization: exponential disk, two
    /// painted logarithmic arms, Gaussian bulge. A density painting, not a
    /// density wave. Independent of the seed; the galaxy's shape is the same
    /// in every universe, only its stars differ.
    public static func spiralRaw(_ p: SIMD3<Double>) -> Double {
        let scaleLength = StarConstants.diskScaleLength.value
        let scaleHeight = StarConstants.diskScaleHeight.value
        let radius = (p.x * p.x + p.y * p.y).squareRoot()
        let disk = exp(-radius / scaleLength - abs(p.z) / scaleHeight)
        let pitch = StarConstants.armPitchDegrees.value * .pi / 180
        let theta = atan2(p.y, p.x)
        let phase = Double(StarConstants.armCount.value) * (theta - log(max(radius, 1.0) / scaleLength) / tan(pitch))
        let profile = pow(0.5 + 0.5 * cos(phase), StarConstants.armSharpness.value)
        let contrast = StarConstants.armContrast.value
        // The raised cosine squared has spatial mean 3/8; folding it in keeps
        // the arm term from changing the disk's total light.
        let arms = (1 + (contrast - 1) * profile) / (1 + (contrast - 1) * 0.375)
        let sigma = StarConstants.bulgeSigmaPc.value
        let r2 = radius * radius + p.z * p.z
        let bulge = StarConstants.bulgeWeight.value * exp(-r2 / (2 * sigma * sigma))
        return disk * arms + bulge
    }

    static func spiralG(_ p: SIMD3<Double>) -> Double {
        spiralRaw(p) / StarConstants.spiralMeanNorm.value
    }
}
