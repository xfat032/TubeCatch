// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TubeCatch",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "TubeCatchCore", targets: ["TubeCatchCore"]),
        .executable(name: "TubeCatch", targets: ["TubeCatch"])
    ],
    targets: [
        .target(name: "TubeCatchCore"),
        .executableTarget(
            name: "TubeCatch",
            dependencies: ["TubeCatchCore"],
            resources: [
                .process("Resources")
            ]
        ),
        .testTarget(
            name: "TubeCatchCoreTests",
            dependencies: ["TubeCatchCore"]
        ),
        .testTarget(
            name: "TubeCatchAppTests",
            dependencies: ["TubeCatch", "TubeCatchCore"]
        )
    ]
)
