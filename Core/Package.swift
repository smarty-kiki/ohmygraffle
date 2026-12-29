// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "OhMyGraffleCore",
    platforms: [
        .iOS(.v17),
        .macOS(.v14)
    ],
    products: [
        .library(name: "OhMyGraffleCore", targets: ["OhMyGraffleCore"])
    ],
    targets: [
        .target(
            name: "OhMyGraffleCore",
            path: "Sources/OhMyGraffleCore"
        ),
        .testTarget(
            name: "OhMyGraffleCoreTests",
            dependencies: ["OhMyGraffleCore"],
            path: "Tests/OhMyGraffleCoreTests"
        )
    ],
    swiftLanguageVersions: [.v5]
)
