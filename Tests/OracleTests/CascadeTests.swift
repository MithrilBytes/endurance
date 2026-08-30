import Foundation
import Testing
@testable import Oracle

@Suite struct CascadeTests {
    @Test func budgetIsFixed() {
        let field = DensityField(mode: .uniform, seed: 1)
        let cells = Cascade.cells(field: field, camera: SIMD3(123.4, -567.8, 9.0))
        let perLevel = Int(Cascade.regionCells * Cascade.regionCells * Cascade.regionCells)
        #expect(cells.count == perLevel * (Int(StarConstants.cascadeKMax.value) + 1))
    }

    @Test func powerMatchesTheFormula() {
        let field = DensityField(mode: .uniform, seed: 1)
        for level in [0, 4, 11] {
            let size = Cascade.cellSize(level: level)
            let power = Cascade.power(field: field, level: level, cell: SIMD3(2, -3, 5))
            let expected = StarConstants.n0Density.value * Imf.meanLuminosity * size * size * size
            #expect(abs(power / expected - 1) < 1e-12)
        }
    }

    @Test func crossFadeHandsOffExactly() {
        // A parent's fade in must equal one minus the mean of its children's
        // fade outs, so each level takes over exactly the radiance the finer
        // one drops. Verified through the public weight at points where the
        // parent's own fade out is one.
        let camera = SIMD3(40.0, -20.0, 10.0)
        for level in 1...4 {
            let size = Cascade.cellSize(level: level)
            let center = camera + SIMD3(1.9 * size, 0.4 * size, -0.6 * size)
            let quarter = size / 4
            var handedOff = 0.0
            for dz in [-quarter, quarter] {
                for dy in [-quarter, quarter] {
                    for dx in [-quarter, quarter] {
                        let child = center + SIMD3(dx, dy, dz)
                        let offset = (child - camera) / (size / 2)
                        let chebyshev = max(abs(offset.x), max(abs(offset.y), abs(offset.z)))
                        let half = Double(Cascade.regionCells) / 2
                        handedOff += Cascade.ramp(chebyshev, from: half * (1 - StarConstants.lodFadeFrac.value), to: half)
                    }
                }
            }
            let weight = Cascade.weight(level: level, center: center, camera: camera, starsExclusionRadiusPc: 0)
            #expect(abs(weight - handedOff / 8) < 1e-12)
        }
    }

    @Test func pointwiseWeightStaysWithinRampGranularity() {
        // The per point sum is not exactly one: a parent takes over its
        // children's handoff uniformly across its volume while the handoff
        // varies per child. The excursion is bounded by ramp granularity;
        // frame luminance, the quantity the lod_step golden bars, is the
        // aggregate the other tests hold.
        let field = DensityField(mode: .uniform, seed: 1)
        let camera = SIMD3(40.0, -20.0, 10.0)
        let cells = Cascade.cells(field: field, camera: camera)
        var stream = Substream(cellKey: 21, index: 2)
        for _ in 0..<200 {
            let radius = 40.0 * pow(400.0, stream.uniform())
            let z = stream.uniform() * 2 - 1
            let phi = stream.uniform() * 2 * .pi
            let r = (1 - z * z).squareRoot()
            let point = camera + SIMD3(r * cos(phi), r * sin(phi), z) * radius
            var total = 0.0
            for cell in cells {
                let half = cell.sizePc / 2
                let delta = point - cell.center
                if abs(delta.x) <= half && abs(delta.y) <= half && abs(delta.z) <= half {
                    total += Cascade.weight(level: cell.level, center: cell.center,
                                            camera: camera, starsExclusionRadiusPc: 0)
                }
            }
            #expect(total > 0.3 && total < 1.7, "weight \(total) at radius \(radius)")
        }
    }

    @Test func weightIsZeroDeepInsideAFinerLevel() {
        let center = SIMD3(48.0, 48.0, 48.0)
        let weight = Cascade.weight(level: 3, center: center, camera: center, starsExclusionRadiusPc: 0)
        #expect(weight == 0)
    }

    @Test func starExclusionFadesTheCascadeOut() {
        let camera = SIMD3<Double>(0, 0, 0)
        let near = SIMD3(50.0, 0, 0)
        let faded = Cascade.weight(level: 0, center: near, camera: camera, starsExclusionRadiusPc: 192)
        let free = Cascade.weight(level: 0, center: near, camera: camera, starsExclusionRadiusPc: 0)
        #expect(faded == 0)
        #expect(free > 0)
    }

    @Test func chromaMatchesTheRecordedConstants() {
        let chroma = Calibration.cascadeChroma()
        #expect(abs(chroma.x - StarConstants.cascadeChromaR.value) < 1e-9)
        #expect(abs(chroma.y - StarConstants.cascadeChromaG.value) < 1e-9)
        #expect(abs(chroma.z - StarConstants.cascadeChromaB.value) < 1e-9)
    }

    @Test func aggregateLightIsInsensitiveToTheCameraCell() {
        // Moving the camera inside the finest cells shifts which cells carry
        // the light but not how much light there is.
        let field = DensityField(mode: .uniform, seed: 1)
        func total(_ camera: SIMD3<Double>) -> Double {
            Cascade.cells(field: field, camera: camera).reduce(0.0) { sum, cell in
                sum + cell.power * Cascade.weight(level: cell.level, center: cell.center,
                                                  camera: camera, starsExclusionRadiusPc: 0)
            }
        }
        let a = total(SIMD3(0, 0, 0))
        let b = total(SIMD3(48, 16, -16))
        #expect(abs(a / b - 1) < 0.01, "totals \(a) and \(b)")
    }
}
