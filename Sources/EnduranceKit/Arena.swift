import Metal
import Oracle

/// The star vertex arena: one shared storage buffer, zero copy on Apple
/// silicon, managed by a freelist of per sector byte ranges, so sector churn
/// never reallocates GPU memory.
@MainActor
public final class VertexArena {
    public struct Range: Equatable, Sendable {
        public let offset: Int
        public let bytes: Int
    }

    public let buffer: MTLBuffer
    public let capacity: Int
    private var freeRanges: [Range]
    public private(set) var usedBytes = 0

    public init(context: GpuContext, capacity: Int) {
        self.capacity = capacity
        buffer = context.makeBuffer(bytes: capacity, label: "star arena", shared: true)
        freeRanges = [Range(offset: 0, bytes: capacity)]
    }

    /// First fit. Nil when no free range is large enough; the caller drops
    /// the sector and retries after the next eviction.
    public func allocate(bytes: Int) -> Range? {
        guard bytes > 0 else { return Range(offset: 0, bytes: 0) }
        for (index, candidate) in freeRanges.enumerated() where candidate.bytes >= bytes {
            let allocated = Range(offset: candidate.offset, bytes: bytes)
            if candidate.bytes == bytes {
                freeRanges.remove(at: index)
            } else {
                freeRanges[index] = Range(offset: candidate.offset + bytes, bytes: candidate.bytes - bytes)
            }
            usedBytes += bytes
            return allocated
        }
        return nil
    }

    /// Return a range to the freelist: sorted insert, then one coalescing
    /// pass over adjacent neighbours.
    public func free(_ range: Range) {
        guard range.bytes > 0 else { return }
        usedBytes -= range.bytes
        let position = freeRanges.firstIndex { $0.offset > range.offset } ?? freeRanges.count
        freeRanges.insert(range, at: position)
        var result: [Range] = []
        result.reserveCapacity(freeRanges.count)
        for candidate in freeRanges {
            if let last = result.last, last.offset + last.bytes == candidate.offset {
                result[result.count - 1] = Range(offset: last.offset, bytes: last.bytes + candidate.bytes)
            } else {
                result.append(candidate)
            }
        }
        freeRanges = result
    }

    /// Fragmentation diagnostic for the hud and the soak golden.
    public var largestFreeRange: Int {
        freeRanges.map(\.bytes).max() ?? 0
    }
}
