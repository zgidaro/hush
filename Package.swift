// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Hush",
    platforms: [.macOS(.v26)],
    targets: [
        // Logic with no UI, microphone or model in it, so it can be tested on its own.
        .target(name: "HushCore", swiftSettings: [.swiftLanguageMode(.v5)]),
        .systemLibrary(name: "CParakeet"),
        .systemLibrary(name: "CLlama"),
        .executableTarget(
            name: "Hush",
            dependencies: ["HushCore", "CParakeet", "CLlama"],
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [
                .unsafeFlags(["-Lvendor/lib"]),
                .linkedLibrary("c++"),
                .linkedFramework("Accelerate"), .linkedFramework("Metal"), .linkedFramework("MetalKit"),
            ]
        ),
        .testTarget(name: "HushCoreTests", dependencies: ["HushCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
