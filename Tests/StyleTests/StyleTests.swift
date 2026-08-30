import Foundation
import Oracle
import Testing

/// Repository rule enforcement. These tests read the source tree directly.
enum Repo {
    static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()

    static let skippedDirectories: Set<String> = [".git", ".build", ".swiftpm", "Endurance.app"]
    static let textExtensions: Set<String> = ["swift", "metal", "h", "c", "md", "yml", "yaml", "json", "txt", "sh", ""]

    static func textFiles() -> [URL] {
        var files: [URL] = []
        let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey])!
        for case let url as URL in enumerator {
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey])
            if values?.isDirectory == true {
                if skippedDirectories.contains(url.lastPathComponent) { enumerator.skipDescendants() }
                continue
            }
            guard values?.isRegularFile == true, textExtensions.contains(url.pathExtension) else { continue }
            files.append(url)
        }
        return files.sorted { $0.path < $1.path }
    }

    static func read(_ relative: String) -> String? {
        try? String(contentsOf: root.appending(path: relative), encoding: .utf8)
    }

    static func swiftFiles(under relative: String) -> [URL] {
        textFiles().filter { $0.path.contains("/\(relative)/") && $0.pathExtension == "swift" }
    }
}

@Suite struct RepositoryRules {
    @Test func metalConstantsHeaderMatchesTheSwiftSourceOfTruth() {
        let checkedIn = Repo.read(MetalHeader.path)
        #expect(checkedIn != nil, "missing \(MetalHeader.path), run make constants")
        #expect(checkedIn == MetalHeader.render(), "\(MetalHeader.path) is stale, run make constants")
    }

    @Test func oracleNeverImportsMetal() {
        for file in Repo.swiftFiles(under: "Sources/Oracle") {
            let text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
            #expect(!text.contains("import Metal"), Comment(rawValue: file.lastPathComponent))
        }
    }

    @Test func passesComputeAndDoNotPresent() {
        for file in Repo.swiftFiles(under: "Sources/EnduranceKit") {
            let text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
            #expect(!text.contains("import AppKit"), Comment(rawValue: file.lastPathComponent))
        }
    }

    @Test func proseCarriesNoTypographicDashes() {
        // House rule: plain language, plain punctuation, everywhere.
        for file in Repo.textFiles() {
            let text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
            #expect(!text.contains("\u{2014}") && !text.contains("\u{2013}"),
                    Comment(rawValue: file.lastPathComponent))
        }
    }

    @Test func everyShaderLoopNamesItsCap() {
        for file in Repo.textFiles() where file.pathExtension == "metal" {
            let text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
            for line in text.split(separator: "\n") where line.contains("for (") || line.contains("while (") {
                #expect(line.contains("_CAP") || line.contains("_COUNT") || line.contains("_SIGMAS"),
                        Comment(rawValue: "\(file.lastPathComponent): \(line.trimmingCharacters(in: .whitespaces))"))
            }
        }
    }

    @Test func everyGoldenParses() throws {
        let goldens = Repo.root.appending(path: "goldens")
        let names = try FileManager.default.contentsOfDirectory(atPath: goldens.path())
        #expect(!names.isEmpty)
        for name in names where name.hasSuffix(".json") {
            let text = try String(contentsOf: goldens.appending(path: name), encoding: .utf8)
            let golden = try Golden.load(json: text)
            #expect(golden.name + ".json" == name)
        }
    }

    @Test func everyConstantCarriesItsStatusAndSource() {
        for entry in StarConstants.all {
            #expect(!entry.symbol.isEmpty && !entry.source.isEmpty)
        }
        let symbols = StarConstants.all.map(\.symbol)
        #expect(Set(symbols).count == symbols.count, "duplicate constant symbols")
    }
}
