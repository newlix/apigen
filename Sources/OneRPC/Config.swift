public struct Config: Sendable {
  public var pathPrefix: String
  public var schemaFolder: String
  public var swiftFolder: String
  public var kotlin: Kotlin?
  public var server: Server?

  public init(
    pathPrefix: String, schemaFolder: String, swiftFolder: String, kotlin: Kotlin?, server: Server?
  ) {
    self.pathPrefix = pathPrefix
    self.schemaFolder = schemaFolder
    self.swiftFolder = swiftFolder
    self.kotlin = kotlin
    self.server = server
  }
}

public struct Kotlin: Sendable {
  public var sourceRoot: String
  public var package: String

  public init(sourceRoot: String, package: String) {
    self.sourceRoot = sourceRoot
    self.package = package
  }
}

public struct Server: Sendable {
  public var folder: String
  public var apiModule: String

  public init(folder: String, apiModule: String) {
    self.folder = folder
    self.apiModule = apiModule
  }
}

public struct Refusal: Error, Equatable, CustomStringConvertible {
  public let description: String

  init(_ what: String) {
    description = "OneRPC: " + what
  }

  init(_ what: String, file: String, line: Int) {
    self.init("\(file):\(line): \(what)")
  }
}
