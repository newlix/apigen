// swift-tools-version: 6.2
import PackageDescription

// the generated file and the wire tests compile with no warning, as an app's gate would have them
let strict: [SwiftSetting] = [.treatAllWarnings(as: .error)]

let package = Package(
  name: "App",
  platforms: [.macOS(.v14)],
  targets: [
    .target(name: "App", swiftSettings: strict),
    .testTarget(name: "AppTests", dependencies: ["App"], swiftSettings: strict),
  ]
)
