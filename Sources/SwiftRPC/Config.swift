/// One repository's API and where its generated files go. Every path is relative to the repository's root.
public struct Config: Sendable {
  /// The calls an app makes, each with a client function, in the order the files list them. A method the apps never
  /// call is left out, with its types.
  public var methods: [Method]
  /// The names of the types the apps decode or encode besides the methods' inputs and outputs (an error response's
  /// body).
  public var otherTypes: [String]
  /// Every method's path relative to the server's base URL: "" or folders each ending in a slash ("v1/").
  public var pathPrefix: String
  /// The schema's folder: Swift files, read with its subfolders, whose structs declare the API's types
  /// (`struct Note { var id: String }`). Each generated file's header names it ("Schema/").
  public var schemaFolder: String
  /// The Swift file, which the server and the Swift apps compile: the types under `enum API`, and the client
  /// functions, an extension of `protocol APITransport` ("Sources/API/API.generated.swift").
  public var swiftFile: String
  /// Where the Kotlin goes, nil when the repository has no Android app: then no Kotlin is written.
  public var kotlin: Kotlin?

  public init(
    methods: [Method], otherTypes: [String], pathPrefix: String, schemaFolder: String,
    swiftFile: String, kotlin: Kotlin?
  ) {
    self.methods = methods
    self.otherTypes = otherTypes
    self.pathPrefix = pathPrefix
    self.schemaFolder = schemaFolder
    self.swiftFile = swiftFile
    self.kotlin = kotlin
  }
}

/// The Kotlin file ("android/app/src/main/java/app/api/Api.generated.kt") and the package it declares.
public struct Kotlin: Sendable {
  public var file: String
  public var package: String

  public init(file: String, package: String) {
    self.file = file
    self.package = package
  }
}

/// One call. The input and the output are the names of structs of the schema.
public enum Method: Sendable {
  /// POST pathPrefix + name with the input as JSON, answered with the output.
  case post(name: String, input: String, output: String)
  /// GET pathPrefix + name with no body (a response a cache in front of the server can answer). Swift only: no
  /// Android app has called one.
  case get(name: String, output: String)

  var name: String {
    switch self {
    case .post(let name, _, _), .get(let name, _): name
    }
  }

  var output: String {
    switch self {
    case .post(_, _, let output), .get(_, let output): output
    }
  }
}

/// What swift-rpc cannot write, in words that name the type and the field.
public struct Refusal: Error, Equatable, CustomStringConvertible {
  public let description: String

  init(_ what: String) {
    description = "swift-rpc: " + what
  }

  /// A refusal of something the schema declares, opened by its place as a compiler writes one.
  init(file: String, line: Int, _ what: String) {
    self.init("\(file):\(line): \(what)")
  }
}
