// swift-tools-version: 6.2
import PackageDescription

let strict: [SwiftSetting] = [.treatAllWarnings(as: .error)]

let package = Package(
  name: "OneRPC",
  platforms: [.macOS(.v13)],
  products: [
    .library(name: "OneRPC", targets: ["OneRPC"])
  ],
  dependencies: [
    .package(url: "https://github.com/swiftlang/swift-syntax.git", exact: "604.0.0")
  ],
  targets: [
    .target(
      name: "OneRPC",
      dependencies: [
        .product(name: "SwiftSyntax", package: "swift-syntax"),
        .product(name: "SwiftParser", package: "swift-syntax"),
        .product(name: "SwiftParserDiagnostics", package: "swift-syntax"),
      ],
      swiftSettings: strict),
    .testTarget(
      name: "OneRPCTests",
      dependencies: [
        "OneRPC",
        .product(name: "SwiftSyntax", package: "swift-syntax"),
        .product(name: "SwiftParser", package: "swift-syntax"),
      ],
      // the schemas of the integration files: read as syntax, compiled by no target
      exclude: ["Fixtures", "ReducedFixtures"],
      swiftSettings: strict),
    .testTarget(
      name: "AcceptanceTests", dependencies: ["OneRPC"], swiftSettings: strict),
  ]
)
