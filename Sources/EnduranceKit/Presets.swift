import Foundation
import Oracle

public enum Preset: String, CaseIterable, Sendable {
    case small
    case standard = "default"
    case max
}

extension Preset {
    /// The mass floor the preset renders above, in solar masses. The
    /// truncation below it is the single largest stylization in the program.
    public var massFloor: Double {
        switch self {
        case .small: return 1.00
        case .standard: return 0.55
        case .max: return 0.30
        }
    }

    /// View radius in sectors, spherical.
    public var viewRadius: Int {
        switch self {
        case .small: return 4
        case .standard: return 6
        case .max: return 7
        }
    }
}

/// How the camera starts.
public enum CameraMode: String, Sendable {
    case flight, map
}

/// Everything the renderer needs to size its resources, resolved from the
/// preset and the command line. These are consequences of N0, CELL and the
/// mass function, not knobs.
public struct Configuration: Sendable {
    public var preset: Preset
    public var seedString: String
    public var mode: FieldMode
    public var cameraMode: CameraMode
    public var fpsCap: Int

    public init(preset: Preset, seedString: String, mode: FieldMode, cameraMode: CameraMode, fpsCap: Int) {
        self.preset = preset
        self.seedString = seedString
        self.mode = mode
        self.cameraMode = cameraMode
        self.fpsCap = fpsCap
    }

    public var seed: UInt64 { Kernel.seed64(seedString) }
    public var massFloor: Double { preset.massFloor }
    public var viewRadius: Int { preset.viewRadius }

    /// Sectors inside the spherical view radius.
    public var liveSectorCount: Int {
        let r = viewRadius
        var count = 0
        for x in -r...r {
            for y in -r...r {
                for z in -r...r where x * x + y * y + z * z <= r * r {
                    count += 1
                }
            }
        }
        return count
    }

    /// Expected rendered stars per sector at field mean, the derived lambda.
    public var lambda: Double {
        let cell = StarConstants.cellPc.value
        return StarConstants.n0Density.value * cell * cell * cell * Imf.tailProbability(above: massFloor)
    }

    public var expectedStars: Double {
        lambda * Double(liveSectorCount)
    }

    /// The arena is sized to the expectation with headroom for Poisson and
    /// density field variance, clamped so the whole configuration stays
    /// inside the memory budget cap; under real pressure the streamer sheds
    /// its farthest sectors instead.
    public var arenaBytes: UInt64 {
        let wanted = UInt64(expectedStars * StarConstants.arenaHeadroom.value) * 16
        let cap = UInt64(StarConstants.memoryBudgetCapBytes.value)
        let others = UInt64(cascadeSplatCap) * 24 * 3 + UInt64(liveSectorCount) * 16 * 3
        return min(wanted, cap > others ? cap - others : wanted)
    }

    public var cascadeSplatCap: Int {
        Int(StarConstants.cascadeSplatCap.value)
    }

    /// Named allocations the configuration implies, before any are made.
    public var allocations: [(name: String, bytes: UInt64)] {
        [
            ("star arena", arenaBytes),
            ("cascade splats", UInt64(cascadeSplatCap) * 24 * 3),
            ("sector origins", UInt64(liveSectorCount) * 16 * 3),
        ]
    }

    public var bytes: UInt64 {
        allocations.reduce(0) { $0 + $1.bytes }
    }
}
