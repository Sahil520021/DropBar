// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "DropBar",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "DropBar"),
        .testTarget(name: "DropBarTests", dependencies: ["DropBar"])
    ]
)
