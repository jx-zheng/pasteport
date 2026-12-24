// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "PasteportCore",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "PasteportCore", targets: ["PasteportCore"])
    ],
    targets: [
        .target(
            name: "PasteportCore",
            path: "Sources/PasteportCore"
        ),
        .testTarget(
            name: "PasteportCoreTests",
            dependencies: ["PasteportCore"],
            path: "Tests/PasteportCoreTests"
        )
    ]
)
