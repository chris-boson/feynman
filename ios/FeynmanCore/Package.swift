// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "FeynmanCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "FeynmanCore", targets: ["FeynmanCore"])],
    targets: [
        .target(name: "FeynmanCore", resources: [.process("Resources")]),
        .testTarget(name: "FeynmanCoreTests", dependencies: ["FeynmanCore"], resources: [.process("Resources")]),
    ]
)
