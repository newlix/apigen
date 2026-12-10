/// One repository's API and where its generated file goes. Every path is relative to the repository's root.
public struct Config: Sendable {
  /// The calls an app makes, each with a client function, in the order the file lists them. A method the apps never
  /// call is left out, with its types.
  public var methods: [Method]
  /// The names of the types the apps decode or encode besides the methods' inputs and outputs (a refusal's body).
  public var types: [String]
  /// Every method's path relative to the server's base URL ("v1/"); a leading slash is dropped.
  public var pathPrefix: String
  /// The folder of the Swift sources that declare the types, read with its subfolders and named in the header
  /// ("Sources/Wire/").
  public var swiftDir: String
  /// The Kotlin file ("android/app/src/main/java/app/api/Api.generated.kt") and its package.
  public var kotlinFile: String
  public var kotlinPackage: String

  public init(
    methods: [Method], types: [String], pathPrefix: String, swiftDir: String, kotlinFile: String,
    kotlinPackage: String
  ) {
    self.methods = methods
    self.types = types
    self.pathPrefix = pathPrefix
    self.swiftDir = swiftDir
    self.kotlinFile = kotlinFile
    self.kotlinPackage = kotlinPackage
  }
}

/// One call: POST pathPrefix + name with the input as JSON, answered with the output. The input and the output are
/// the names of structs declared under the Config's swiftDir.
public struct Method: Sendable {
  public var name: String
  public var input: String
  public var output: String

  public init(name: String, input: String, output: String) {
    self.name = name
    self.input = input
    self.output = output
  }
}

/// What apigen cannot write, in words that name the type and the field.
public struct Refusal: Error, Equatable, CustomStringConvertible {
  public let description: String

  init(_ what: String) {
    description = "apigen: " + what
  }
}
