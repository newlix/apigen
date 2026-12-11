// swift-tools-version: 6.2
import PackageDescription

let strict: [SwiftSetting] = [.treatAllWarnings(as: .error)]

let package = Package(
  name: "App",
  platforms: [.macOS(.v14)],
  targets: [
    .target(name: "App", swiftSettings: strict),
    .target(name: "Server", dependencies: ["App"], swiftSettings: strict),
    .testTarget(name: "AppTests", dependencies: ["App"], swiftSettings: strict),
    .testTarget(name: "ServerTests", dependencies: ["App", "Server"], swiftSettings: strict),
  ]
)
