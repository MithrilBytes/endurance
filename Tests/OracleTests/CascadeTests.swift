import Foundation
import Testing
@testable import Oracle

@Suite struct CascadeTests {
    @Test func budgetIsBounded() {
        // The split threshold sets the census: a few thousand splats at any
        // camera position, never past the buffer cap.
        let field = DensityField(mode: .uniform, seed: 1)
        for camera in [SIMD3(123.4, -567.8, 9.0), SIMD3(0.0, 0.0, 0.0), SIMD3(90000.0, 40000.0, -70000.0)] {
            let count = Cascade.cells(field: field, camera: camera).count
            #expect(count > 4000 && count < Int(StarConstants.cascadeSplatCap.value), "census \(count)")
        }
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

    @Test func weightsTelescopeToOneAtEveryPoint() {
        // Conservation by construction: the emitted cells covering any point
        // carry weights that sum to exactly one, because each split hands
        // its branch weight to its children.
        let camera = SIMD3(40.0, -20.0, 10.0)
        let field = DensityField(mode: .uniform, seed: 1)
        let cells = Cascade.cells(field: field, camera: camera)
        var stream = Substream(cellKey: 21, index: 2)
        for _ in 0..<100 {
            let radius = 50.0 * pow(4000.0, stream.uniform())
            let z = stream.uniform() * 2 - 1
            let phi = stream.uniform() * 2 * .pi
            let r = (1 - z * z).squareRoot()
            let point = camera + SIMD3(r * cos(phi), r * sin(phi), z) * radius
            var total = 0.0
            for entry in cells {
                let size = Cascade.cellSize(level: entry.level)
                let origin = SIMD3(Double(entry.cell.x), Double(entry.cell.y), Double(entry.cell.z)) * size
                if point.x >= origin.x && point.x < origin.x + size
                    && point.y >= origin.y && point.y < origin.y + size
                    && point.z >= origin.z && point.z < origin.z + size {
                    total += entry.weight
                }
            }
            #expect(abs(total - 1) < 1e-9, "weight \(total) at radius \(radius)")
        }
    }

    @Test func nearCellsSplitAndFarCellsDoNot() {
        let camera = SIMD3<Double>(0, 0, 0)
        let uniformField = DensityField(mode: .uniform, seed: 1)
        let cells = Cascade.cells(field: uniformField, camera: camera)
        let splitAngle = StarConstants.cascadeSplitDegrees.value * .pi / 180
        let band = splitAngle * (1 + StarConstants.lodFadeFrac.value)
        for entry in cells where entry.level > 0 && entry.weight == 1 && entry.selfGate {
            let size = Cascade.cellSize(level: entry.level)
            let center = (SIMD3(Double(entry.cell.x), Double(entry.cell.y), Double(entry.cell.z)) + 0.5) * size
            let angle = Cascade.apparentAngle(center: center, size: size, camera: camera)
            #expect(angle <= band + 1e-9, "level \(entry.level) cell at angle \(angle)")
        }
    }

    @Test func liveWeightMatchesTheCensusAndMovesContinuously() {
        let field = DensityField(mode: .uniform, seed: 1)
        let camera = SIMD3(40.0, -20.0, 10.0)
        let cells = Cascade.cells(field: field, camera: camera)
        var stream = Substream(cellKey: 33, index: 7)
        for _ in 0..<200 {
            let entry = cells[Int(stream.uniform() * Double(cells.count))]
            let live = Cascade.liveWeight(level: entry.level, cell: entry.cell, selfGate: entry.selfGate,
                                          camera: camera, mode: .uniform)
            #expect(abs(live - entry.weight) < 1e-12)
            let nudged = Cascade.liveWeight(level: entry.level, cell: entry.cell, selfGate: entry.selfGate,
                                            camera: camera + SIMD3(0.5, -0.3, 0.2), mode: .uniform)
            #expect(abs(nudged - entry.weight) < 0.02, "weight moved \(abs(nudged - entry.weight))")
        }
    }

    @Test func exclusionRetiresTheNearCascade() {
        #expect(Cascade.exclusion(distance: 50, radius: 192) == 0)
        #expect(Cascade.exclusion(distance: 500, radius: 192) == 1)
        #expect(Cascade.exclusion(distance: 500, radius: 0) == 1)
    }

    @Test func spiralCellMeanSeesTheThinDisk() {
        // A coarse cell straddling the plane must see the disk its center
        // sample misses; the analytic z integral is what carries it.
        let field = DensityField(mode: .spiral, seed: 1)
        let size = Cascade.cellSize(level: 8)
        let mean = field.cellMean(origin: SIMD3(-size / 2, -size / 2, -size / 2), size: size, samplesPerAxis: 4)
        let centerOnly = field.g(SIMD3(0, 0, 0))
        #expect(mean > 0.001)
        // The mean dilutes the disk over the cell height instead of missing
        // or overcounting it.
        #expect(mean < centerOnly)
    }

    @Test func chromaMatchesTheRecordedConstants() {
        let chroma = Calibration.cascadeChroma()
        #expect(abs(chroma.x - StarConstants.cascadeChromaR.value) < 1e-9)
        #expect(abs(chroma.y - StarConstants.cascadeChromaG.value) < 1e-9)
        #expect(abs(chroma.z - StarConstants.cascadeChromaB.value) < 1e-9)
    }

    @Test func aggregateLightIsInsensitiveToTheCamera() {
        // Moving the camera shifts which cells carry the light but not how
        // much light there is, up to the reach of the root region.
        let field = DensityField(mode: .uniform, seed: 1)
        func total(_ camera: SIMD3<Double>) -> Double {
            Cascade.cells(field: field, camera: camera).reduce(0.0) { $0 + $1.power * $1.weight }
        }
        let a = total(SIMD3(0, 0, 0))
        let b = total(SIMD3(48, 16, -16))
        #expect(abs(a / b - 1) < 0.01, "totals \(a) and \(b)")
    }
}
