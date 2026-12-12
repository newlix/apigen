// swift-tools-version: 6.2
import PackageDescription

let strict: [SwiftSetting] = [.treatAllWarnings(as: .error)]

/// The targets of one API whose server file has another shape: the generated API file, and the generated server
/// file beside Handlers.swift, written by hand, which conforms to its protocols and calls apiAnswer and the client.
func targets(of api: String) -> [Target] {
  [
    .target(name: api + "API", swiftSettings: strict),
    .target(
      name: api + "Server", dependencies: [.target(name: api + "API")], swiftSettings: strict),
  ]
}

let apis = [
  "GetsAlone", "SignedInAlone", "SignedOutAlone", "GetAndSignedIn", "SignedOutAndSignedIn",
]

let package = Package(
  name: "Reduced",
  platforms: [.macOS(.v14)],
  targets: apis.flatMap(targets)
)
