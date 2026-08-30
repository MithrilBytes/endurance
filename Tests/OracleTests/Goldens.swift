import Foundation
import Oracle

/// Loads golden definitions straight from goldens/ at the repository root,
/// so the tests and the claims they enforce live in the same reviewable
/// place the validate command reads.
enum Goldens {
    static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()

    static func load(_ name: String) throws -> Golden {
        let url = root.appending(path: "goldens/\(name).json")
        return try Golden.load(json: String(contentsOf: url, encoding: .utf8))
    }

    /// The seed every seeded golden runs under.
    static let seedString = "andromeda"
    static var seed: UInt64 { Kernel.seed64(seedString) }
}
