import Foundation
import Oracle
import simd

/// Where the interactive camera wakes up. The origin can sit in a void, so
/// the spawn scans the density field on a deterministic grid and starts the
/// camera at the densest point found: you wake up in a filament, not in the
/// dark. A pure function of the seed and mode.
public enum Spawn {
    public static func position(configuration: Configuration) -> SIMD3<Double> {
        let field = DensityField(mode: configuration.mode, seed: configuration.seed)
        switch configuration.mode {
        case .uniform:
            return SIMD3(0, 0, 0)
        case .web:
            return argmax(field: field,
                          half: SIMD3(repeating: 1.5 * StarConstants.webWavelengthPc.value),
                          steps: 17)
        case .spiral:
            return argmax(field: field,
                          half: SIMD3(2 * StarConstants.diskScaleLength.value,
                                      2 * StarConstants.diskScaleLength.value,
                                      StarConstants.diskScaleHeight.value),
                          steps: 17)
        }
    }

    static func argmax(field: DensityField, half: SIMD3<Double>, steps: Int) -> SIMD3<Double> {
        var best = SIMD3<Double>(0, 0, 0)
        var bestG = -1.0
        for iz in 0..<steps {
            for iy in 0..<steps {
                for ix in 0..<steps {
                    let t = SIMD3(Double(ix), Double(iy), Double(iz)) / Double(steps - 1) * 2 - SIMD3(repeating: 1)
                    let p = t * half
                    let g = field.g(p)
                    if g > bestG {
                        bestG = g
                        best = p
                    }
                }
            }
        }
        return best
    }
}
