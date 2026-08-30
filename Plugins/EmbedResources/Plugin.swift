import Foundation
import PackagePlugin

/// Embeds shader sources, the generated constants header, and golden
/// definitions into the library as string literals, so the built binary is
/// self contained and the shaders can be compiled by the runtime Metal
/// compiler.
@main
struct EmbedResources: BuildToolPlugin {
    func createBuildCommands(context: PluginContext, target: Target) throws -> [Command] {
        guard let target = target as? SwiftSourceModuleTarget else { return [] }
        let shaders = target.directoryURL.appending(path: "Shaders")
        let goldens = context.package.directoryURL.appending(path: "goldens")
        let directories = [shaders, goldens]
        let inputs = directories.flatMap { directory -> [URL] in
            let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path())) ?? []
            return names.sorted().map { directory.appending(path: $0) }
        }
        let output = context.pluginWorkDirectoryURL.appending(path: "EmbeddedResources.swift")
        return [
            .buildCommand(
                displayName: "Embedding shaders and goldens",
                executable: try context.tool(named: "EmbedResourcesTool").url,
                arguments: [output.path()] + directories.map { $0.path() },
                inputFiles: inputs,
                outputFiles: [output]
            )
        ]
    }
}
