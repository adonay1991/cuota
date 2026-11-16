// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Cuota",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "CuotaCore"),
        .executableTarget(
            name: "Cuota",
            dependencies: ["CuotaCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(name: "CuotaCoreTests", dependencies: ["CuotaCore"]),
    ]
)
