import Foundation
import Testing
@testable import Oracle

@Suite struct KernelTests {
    @Test func mix64MatchesSplitMix64() {
        // The first output of SplitMix64 seeded with zero is the finalizer
        // applied to the golden gamma. Steele, Lea and Flood 2014.
        #expect(Kernel.mix64(Kernel.phi64) == 0xE220_A839_7B1D_CDAF)
        #expect(Kernel.mix64(0) == 0)
    }

    @Test func fnv1a64MatchesReferenceVectors() {
        #expect(Kernel.fnv1a64([]) == 0xcbf2_9ce4_8422_2325)
        #expect(Kernel.fnv1a64(Array("a".utf8)) == 0xaf63_dc4c_8601_ec8c)
    }

    @Test func mix64Avalanches() {
        // Flipping any input bit should flip close to half the output bits.
        let x: UInt64 = 12345
        let base = Kernel.mix64(x)
        var totalFlipped = 0
        for bit in 0..<64 {
            totalFlipped += (Kernel.mix64(x ^ (1 << bit)) ^ base).nonzeroBitCount
        }
        let mean = Double(totalFlipped) / 64
        #expect(mean > 28 && mean < 36)
    }

    @Test func latticeKeyHasNoPlanes() {
        // Neighbouring sectors along each axis must decorrelate; a weak hash
        // shows up as repeated high bits down an axis.
        var seen = Set<UInt64>()
        for i in Int64(-50)...50 {
            seen.insert(Kernel.cellKey(seed: 1, i, 0, 0))
            seen.insert(Kernel.cellKey(seed: 1, 0, i, 0))
            seen.insert(Kernel.cellKey(seed: 1, 0, 0, i))
        }
        #expect(seen.count == 301)
    }

    @Test func substreamIdentityIsItsSeed() {
        let stream = Substream(cellKey: 99, index: 16)
        #expect(stream.identity == Kernel.mix64(99 ^ 16 &* Kernel.phi64))
    }

    @Test func uniformsStayInUnitInterval() {
        var stream = Substream(cellKey: 7, index: 3)
        for _ in 0..<10000 {
            let u = stream.uniform()
            #expect(u >= 0 && u < 1)
        }
    }

    @Test func poissonMatchesItsMoments() {
        var stream = Substream(cellKey: 42, index: 5)
        for lambda in [8.0, 830.0] {
            let n = lambda < 100 ? 100_000 : 4_000
            var sum = 0.0
            var sumSquares = 0.0
            for _ in 0..<n {
                let k = Double(stream.poisson(lambda: lambda))
                sum += k
                sumSquares += k * k
            }
            let mean = sum / Double(n)
            let variance = sumSquares / Double(n) - mean * mean
            let meanError = 4 * (lambda / Double(n)).squareRoot()
            #expect(abs(mean - lambda) < meanError)
            #expect(abs(variance / lambda - 1) < 0.1)
        }
    }

    @Test func poissonZeroLambdaIsZero() {
        var stream = Substream(cellKey: 1, index: 0)
        #expect(stream.poisson(lambda: 0) == 0)
    }
}
