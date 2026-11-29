// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Blueprint",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .library(name: "BlueprintCore", targets: ["BlueprintCore"]),
        .library(name: "BlueprintRenderer", targets: ["BlueprintRenderer"]),
        .executable(name: "BlueprintApp", targets: ["BlueprintApp"]),
        .executable(name: "blueprint", targets: ["BlueprintCLI"])
    ],
    targets: [
        .target(
            name: "BlueprintCore",
            dependencies: [],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .target(
            name: "BlueprintRenderer",
            dependencies: ["BlueprintCore"],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .executableTarget(
            name: "BlueprintApp",
            dependencies: ["BlueprintCore", "BlueprintRenderer"],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .executableTarget(
            name: "BlueprintCLI",
            dependencies: ["BlueprintCore"],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .testTarget(
            name: "BlueprintCoreTests",
            dependencies: ["BlueprintCore", "BlueprintRenderer"],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        )
    ]
)
