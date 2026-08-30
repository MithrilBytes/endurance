import Foundation
import Testing
@testable import Oracle

@Suite struct SectorTests {
    @Test func vertexLayoutIsSixteenBytes() {
        #expect(MemoryLayout<StarVertex>.size == 16)
        #expect(MemoryLayout<StarVertex>.stride == 16)
        #expect(MemoryLayout<StarVertex>.alignment == 2)
    }

    @Test func countsMeetTheGolden() throws {
        let golden = try Goldens.load("counts")
        let measured = Calibration.meanCount(seed: Goldens.seed, mode: .uniform,
                                             massFloor: golden.parameter("massFloor"),
                                             cubeSide: Int(golden.parameter("cubeSide")))
        #expect(golden.passes(measured), "mean count \(measured) against \(golden.expected)")
    }

    @Test func substreamsMeetTheGolden() throws {
        let golden = try Goldens.load("substreams")
        let field = DensityField(mode: .uniform, seed: Goldens.seed)
        let massFloor = golden.parameter("massFloor")
        let origin = SIMD3<Int64>(0, 0, 0)
        let derived = SectorGenerator.generate(seed: Goldens.seed, coordinate: origin,
                                               field: field, massFloor: massFloor)
        let perturbed = SectorGenerator.generate(seed: Goldens.seed, coordinate: origin,
                                                 field: field, massFloor: massFloor,
                                                 lambdaOverride: derived.lambda * golden.parameter("lambdaFactor"))
        #expect(!derived.vertices.isEmpty && !perturbed.vertices.isEmpty)
        #expect(derived.vertices.count != perturbed.vertices.count)
        let a = derived.vertices[0]
        let b = perturbed.vertices[0]
        var difference = 0.0
        withUnsafeBytes(of: a) { left in
            withUnsafeBytes(of: b) { right in
                for i in 0..<left.count where left[i] != right[i] { difference += 1 }
            }
        }
        #expect(golden.passes(difference), "star 0 differs in \(Int(difference)) bytes")
    }

    @Test func determinismMeetsTheGolden() throws {
        let golden = try Goldens.load("determinism")
        let digest = Calibration.determinismDigest(seed: Goldens.seed,
                                                   massFloor: golden.parameter("massFloor"),
                                                   halfSide: Int64(golden.parameter("halfSide")))
        #expect(golden.passes(digest: digest), "digest \(digest)")
    }

    @Test func voidsMeetTheGolden() throws {
        let golden = try Goldens.load("voids")
        let measured = Calibration.voidFraction(seed: Goldens.seed, mode: .web,
                                                massFloor: golden.parameter("massFloor"),
                                                cubeSide: Int(golden.parameter("cubeSide")))
        #expect(golden.passes(measured), "void fraction \(measured) against \(golden.expected)")
    }

    @Test func lambdaIsCapped() {
        // A sector forced beyond the cap generates at most the capped
        // expectation's tail.
        let field = DensityField(mode: .uniform, seed: 3)
        let sector = SectorGenerator.generate(seed: 3, coordinate: SIMD3(0, 0, 0), field: field,
                                              massFloor: 0.08, lambdaOverride: StarConstants.lambdaMax.value)
        #expect(Double(sector.vertices.count) < StarConstants.lambdaMax.value * 1.1)
    }

    @Test func positionsLandInsideTheSector() {
        let field = DensityField(mode: .web, seed: Goldens.seed)
        let sector = SectorGenerator.generate(seed: Goldens.seed, coordinate: SIMD3(0, 25, 0),
                                              field: field, massFloor: 0.55)
        #expect(!sector.vertices.isEmpty)
        for vertex in sector.vertices {
            for value in [vertex.px, vertex.py, vertex.pz] {
                #expect(Double(value) >= 0 && Double(value) <= StarConstants.cellPc.value)
            }
            #expect(vertex.flags == 0)
        }
    }

    @Test func luminositySpansItsOctaves() {
        // At mass floor 0.55 the range runs from about a twentieth solar to
        // the flux clamp of the brightest O stars.
        let field = DensityField(mode: .uniform, seed: Goldens.seed)
        let sector = SectorGenerator.generate(seed: Goldens.seed, coordinate: SIMD3(1, 2, 3),
                                              field: field, massFloor: 0.55)
        let logs = sector.vertices.map { Double($0.log2Luminosity) }
        #expect(logs.min()! > -6 && logs.max()! < 22)
    }

    @Test func realizationsAreReproducible() {
        let field = DensityField(mode: .web, seed: 555)
        let a = SectorGenerator.generate(seed: 555, coordinate: SIMD3(-7, 3, 12), field: field, massFloor: 0.3)
        let b = SectorGenerator.generate(seed: 555, coordinate: SIMD3(-7, 3, 12), field: field, massFloor: 0.3)
        #expect(a.vertices == b.vertices)
    }
}
