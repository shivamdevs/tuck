// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Tuck",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "TuckCore", targets: ["TuckCore"]),
        // The app binary is TuckApp, not Tuck: on a case-insensitive disk
        // "Tuck" and the "tuck" CLI would be the same file.
        .executable(name: "TuckApp", targets: ["TuckApp"]),
        .executable(name: "tuck", targets: ["tuck"]),
    ],
    targets: [
        .target(
            name: "TuckCore",
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        .executableTarget(
            name: "TuckApp",
            dependencies: ["TuckCore"],
            linkerSettings: [
                .linkedFramework("Carbon"),
                .linkedFramework("LocalAuthentication"),
                .linkedFramework("ServiceManagement"),
            ]
        ),
        .executableTarget(
            name: "tuck",
            dependencies: ["TuckCore"],
            linkerSettings: [.linkedFramework("LocalAuthentication")]
        ),
        .testTarget(name: "TuckCoreTests", dependencies: ["TuckCore"]),
    ],
    swiftLanguageModes: [.v5]
)
