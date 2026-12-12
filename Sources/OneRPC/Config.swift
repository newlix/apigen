public struct Config: Sendable {
  public var methods: [Method]
  public var otherTypes: [String]
  public var pathPrefix: String
  public var schemaFolder: String
  public var swiftFile: String
  public var kotlin: Kotlin?
  public var server: Server?

  public init(
    methods: [Method], otherTypes: [String], pathPrefix: String, schemaFolder: String,
    swiftFile: String, kotlin: Kotlin?, server: Server?
  ) {
    self.methods = methods
    self.otherTypes = otherTypes
    self.pathPrefix = pathPrefix
    self.schemaFolder = schemaFolder
    self.swiftFile = swiftFile
    self.kotlin = kotlin
    self.server = server
  }
}

public struct Kotlin: Sendable {
  public var file: String
  public var package: String

  public init(file: String, package: String) {
    self.file = file
    self.package = package
  }
}

public struct Server: Sendable {
  public var file: String
  public var apiModule: String

  public init(file: String, apiModule: String) {
    self.file = file
    self.apiModule = apiModule
  }
}

public enum Method: Sendable {
  case post(name: String, input: String, output: String, access: Access)
  /// A GET, which a cache in front of the server can answer, so it is called signed out; it has no Kotlin client,
  /// as no Android app has called one.
  case get(name: String, output: String)

  var name: String {
    switch self {
    case .post(let name, _, _, _), .get(let name, _): name
    }
  }
}

public enum Access: Sendable {
  case signedOut
  case signedIn
}

public struct Refusal: Error, Equatable, CustomStringConvertible {
  public let description: String

  init(_ what: String) {
    description = "swift-onerpc: " + what
  }

  init(_ what: String, file: String, line: Int) {
    self.init("\(file):\(line): \(what)")
  }
}
