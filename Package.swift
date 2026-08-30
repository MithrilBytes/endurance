// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "endurance",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "endurance", targets: ["Endurance"]),
        .library(name: "EnduranceKit", targets: ["EnduranceKit"]),
        .library(name: "Oracle", targets: ["Oracle"]),
    ],
    targets: [
        .target(name: "Oracle"),
        .target(
            name: "EnduranceKit",
            dependencies: ["Oracle"],
            exclude: ["Shaders"],
            linkerSettings: [
                .linkedFramework("Metal"),
                .linkedFramework("MetalFX"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("ImageIO"),
            ],
            plugins: ["EmbedResources"]
        ),
        .executableTarget(
            name: "Endurance",
            dependencies: ["EnduranceKit", "Oracle"],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("MetalKit"),
            ]
        ),
        .executableTarget(name: "EmbedResourcesTool"),
        .plugin(
            name: "EmbedResources",
            capability: .buildTool(),
            dependencies: ["EmbedResourcesTool"]
        ),
        .testTarget(name: "OracleTests", dependencies: ["Oracle"]),
        .testTarget(name: "StyleTests", dependencies: ["Oracle"]),
    ],
    swiftLanguageModes: [.v6]
)
