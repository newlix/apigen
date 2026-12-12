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

  /// Every fault found, one per line, by its file's path and its line; those of the schema as a whole come last.
  init(_ faults: [Fault]) {
    let inOrder = faults.enumerated().sorted { first, second in
      let (a, b) = (first.element, second.element)
      guard let fileA = a.file else { return b.file == nil && first.offset < second.offset }
      guard let fileB = b.file else { return true }
      return (fileA, a.line, first.offset) < (fileB, b.line, second.offset)
    }
    description = inOrder.map { Refusal($0.element.text).description }.joined(separator: "\n")
  }
}

/// One thing refused: of a file's line, or with no file of the Config or of the schema as a whole.
struct Fault: Equatable {
  let file: String?
  let line: Int
  /// With its place before it: "Schema/A.swift:3: A.b has …".
  let text: String

  init(_ what: String) {
    file = nil
    line = 0
    text = what
  }

  init(_ what: String, file: String, line: Int, column: Int? = nil) {
    self.file = file
    self.line = line
    text = "\(file):\(line):\(column.map { "\($0):" } ?? "") \(what)"
  }
}
