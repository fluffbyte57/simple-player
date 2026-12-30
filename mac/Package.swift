// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "SimplePlayer",
    platforms: [.macOS(.v13)],
    targets: [.executableTarget(name: "SimplePlayer", path: "Sources/SimplePlayer")]
)
