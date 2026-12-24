// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "JuroEngine",
    platforms: [.macOS(.v14)],
    products: [.library(name: "JuroEngine", targets: ["JuroEngine"])],
    targets: [
        .target(name: "JuroEngine"),
        .testTarget(name: "JuroEngineTests", dependencies: ["JuroEngine"])
    ]
)
