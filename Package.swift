// swift-tools-version: 6.2
// swift-rpc: the Swift file and the Kotlin file of an API, from a schema of Swift structs.
import PackageDescription

let strict: [SwiftSetting] = [.treatAllWarnings(as: .error)]

let package = Package(
  name: "swift-rpc",
  platforms: [.macOS(.v13)],
  products: [
    .library(name: "SwiftRPC", targets: ["SwiftRPC"])
  ],
  dependencies: [
    .package(url: "https://github.com/swiftlang/swift-syntax.git", exact: "604.0.0")
  ],
  targets: [
    .target(
      name: "SwiftRPC",
      dependencies: [
        .product(name: "SwiftSyntax", package: "swift-syntax"),
        .product(name: "SwiftParser", package: "swift-syntax"),
        .product(name: "SwiftParserDiagnostics", package: "swift-syntax"),
      ],
      swiftSettings: strict),
    .testTarget(
      name: "SwiftRPCTests",
      dependencies: [
        "SwiftRPC",
        .product(name: "SwiftSyntax", package: "swift-syntax"),
        .product(name: "SwiftParser", package: "swift-syntax"),
      ],
      swiftSettings: strict),
    .testTarget(
      name: "AcceptanceTests", dependencies: ["SwiftRPC"], swiftSettings: strict),
  ]
)
