/// One repository's API and where its generated files go. Every path is relative to the repository's root.
public struct Config: Sendable {
  /// The calls an app makes, each with a client function, in the order the files list them. A method the apps never
  /// call is left out, with its types.
  public var methods: [Method]
  /// The names of the types the apps decode or encode besides the methods' inputs and outputs (a refusal's body).
  public var types: [String]
  /// Every method's path relative to the server's base URL ("v1/"); a leading slash is dropped.
  public var pathPrefix: String
  /// The schema's folder: Swift files, read with its subfolders, whose structs declare the API's types
  /// (`struct Note { var id: String }`). Each generated file's header names it ("Schema/").
  public var schemaDir: String
  /// The Swift file, which the server and the Swift apps compile: the types under `enum API`, and the client
  /// functions, an extension of `protocol APITransport` ("Sources/API/API.generated.swift").
  public var swiftFile: String
  /// Where the Kotlin goes, nil when the repository has no Android app: then no Kotlin is written.
  public var kotlin: Kotlin?

  public init(
    methods: [Method], types: [String], pathPrefix: String, schemaDir: String, swiftFile: String,
    kotlin: Kotlin?
  ) {
    self.methods = methods
    self.types = types
    self.pathPrefix = pathPrefix
    self.schemaDir = schemaDir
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

/// One call: POST pathPrefix + name with the input as JSON, answered with the output. The input and the output are
/// the names of structs of the schema.
public struct Method: Sendable {
  public var name: String
  public var input: String
  public var output: String
  /// Sent as GET pathPrefix + name with no body (a response a cache in front of the server can answer): the input has
  /// no fields, and the client function takes none. Swift only: no Android app has called one.
  public var isGet: Bool

  public init(name: String, input: String, output: String, isGet: Bool = false) {
    self.name = name
    self.input = input
    self.output = output
    self.isGet = isGet
  }
}

/// What swift-rpc cannot write, in words that name the type and the field.
public struct Refusal: Error, Equatable, CustomStringConvertible {
  public let description: String

  init(_ what: String) {
    description = "swift-rpc: " + what
  }
}
