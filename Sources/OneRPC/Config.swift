public struct Config: Sendable {
  public var pathPrefix: String
  public var schemaFolder: String
  public var swiftFile: String
  public var kotlin: Kotlin?
  public var server: Server?

  public init(
    pathPrefix: String, schemaFolder: String, swiftFile: String, kotlin: Kotlin?, server: Server?
  ) {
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

public struct Refusal: Error, Equatable, CustomStringConvertible {
  public let description: String

  init(_ what: String) {
    description = "swift-onerpc: " + what
  }

  init(_ what: String, file: String, line: Int) {
    self.init("\(file):\(line): \(what)")
  }
}
