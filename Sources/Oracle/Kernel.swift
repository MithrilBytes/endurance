import Foundation

/// The deterministic kernel. All randomness flows from one 64 bit seed
/// through SplitMix64; the integer path is exact on every platform, and the
/// float pipeline downstream of it is pinned per architecture because libm's
/// transcendentals differ in the last bits.
public enum Kernel {
    /// SplitMix64 golden gamma. Steele, Lea and Flood 2014.
    public static let phi64: UInt64 = 0x9E37_79B9_7F4A_7C15

    /// SplitMix64 finalizer, Stafford's mix 13. Steele, Lea and Flood 2014.
    /// mix64(0) is 0, the finalizer's fixed point; every call site feeds it a
    /// value already xored or offset, so the point is never load bearing.
    @inline(__always)
    public static func mix64(_ x: UInt64) -> UInt64 {
        var z = x
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// FNV-1a over a byte sequence.
    public static func fnv1a64<S: Sequence>(_ bytes: S) -> UInt64 where S.Element == UInt8 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in bytes {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01B3
        }
        return hash
    }

    /// The root seed: a seed string is a complete save file.
    public static func seed64(_ seedString: String) -> UInt64 {
        mix64(fnv1a64(Array(seedString.utf8)))
    }

    /// Key for one lattice cell. Weak hashes on integer lattices produce
    /// visible planes of stars; this construction passes avalanche, and the
    /// planes inspection in the debug view exists to catch regressions by eye.
    @inline(__always)
    public static func latticeKey(_ domain: UInt64, _ x: Int64, _ y: Int64, _ z: Int64) -> UInt64 {
        let ux = UInt64(bitPattern: x)
        let uy = UInt64(bitPattern: y)
        let uz = UInt64(bitPattern: z)
        return mix64(domain ^ mix64(ux &* phi64
                                  ^ uy &* 0xC2B2_AE3D_27D4_EB4F
                                  ^ uz &* 0x1656_67B1_9E37_79F9))
    }

    /// Key for the sector at integer coordinates under the root seed.
    @inline(__always)
    public static func cellKey(seed: UInt64, _ x: Int64, _ y: Int64, _ z: Int64) -> UInt64 {
        latticeKey(seed, x, y, z)
    }
}

/// One consumer's private stream of uniforms. Every consumer of randomness
/// gets its own substream so no component can skew another; a star's
/// substream seed doubles as its 64 bit identity, the hook for hierarchical
/// generation later.
public struct Substream {
    public private(set) var state: UInt64
    public let identity: UInt64

    @inline(__always)
    public init(cellKey: UInt64, index: UInt64) {
        let start = Kernel.mix64(cellKey ^ index &* Kernel.phi64)
        state = start
        identity = start
    }

    @inline(__always)
    public mutating func next() -> UInt64 {
        state &+= Kernel.phi64
        return Kernel.mix64(state)
    }

    /// Uniform double in [0, 1) with 53 random bits.
    @inline(__always)
    public mutating func uniform() -> Double {
        Double(next() >> 11) * 0x1p-53
    }

    /// Poisson count by Knuth's product method, carried in log space: the
    /// count of unit rate exponential arrivals before their sum exceeds
    /// lambda, which is the same distribution as the product form but does
    /// not underflow at any lambda. Exact by construction, no normal
    /// approximation; cost is one uniform per expected star.
    public mutating func poisson(lambda: Double) -> Int {
        let cap = Int(StarConstants.poissonCountCap.value)
        var arrivals = 0.0
        var count = 0
        while count < cap {
            arrivals -= log(uniform())
            if !(arrivals <= lambda) { return count }
            count += 1
        }
        return count
    }
}
