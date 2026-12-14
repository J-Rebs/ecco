// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Ecco",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .library(name: "EccoCore", targets: ["EccoCore"]),
        .executable(name: "Ecco", targets: ["EccoApp"]),
        .executable(name: "EccoTests", targets: ["EccoTests"])
    ],
    targets: [
        .target(
            name: "EccoCore",
            path: "Sources/EccoCore"
        ),
        .executableTarget(
            name: "EccoApp",
            dependencies: ["EccoCore"],
            path: "Sources/EccoApp"
        ),
        .executableTarget(
            name: "EccoTests",
            dependencies: ["EccoCore"],
            path: "Sources/EccoTests"
        )
    ]
)
