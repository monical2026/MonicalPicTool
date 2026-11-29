// swift-tools-version: 5.10
import PackageDescription

let package = Package(
  name: "MonicalPicTool", platforms: [.macOS(.v14)],
  targets: [
    .executableTarget(name: "MonicalPicTool"),
    .testTarget(name: "MonicalPicToolTests", dependencies: ["MonicalPicTool"]),
  ])
