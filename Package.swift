// swift-tools-version: 6.2
// apigen in Swift: the Swift file and the Kotlin file of an API, from a schema of Swift structs. The Go module beside
// it (go.mod) writes the same from Go types.
import PackageDescription

let strict: [SwiftSetting] = [.treatAllWarnings(as: .error)]

let package = Package(
  name: "apigen",
  platforms: [.macOS(.v13)],
  products: [
    .library(name: "APIGen", targets: ["APIGen"])
  ],
  dependencies: [
    .package(url: "https://github.com/swiftlang/swift-syntax.git", exact: "604.0.0")
  ],
  targets: [
    .target(
      name: "APIGen",
      dependencies: [
        .product(name: "SwiftSyntax", package: "swift-syntax"),
        .product(name: "SwiftParser", package: "swift-syntax"),
      ],
      path: "swift/Sources/APIGen", swiftSettings: strict),
    .testTarget(
      name: "APIGenTests", dependencies: ["APIGen"], path: "swift/Tests/APIGenTests",
      swiftSettings: strict),
  ]
)
