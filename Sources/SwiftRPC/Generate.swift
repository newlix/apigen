import Foundation

/// The generated files by their paths, from the schema's sources given by their paths.
func generate(_ config: Config, sources: [String: String]) throws(Refusal) -> [String: String] {
  var required = [("schemaDir", config.schemaDir), ("swiftFile", config.swiftFile)]
  if let kotlin = config.kotlin {
    required += [("kotlin.file", kotlin.file), ("kotlin.package", kotlin.package)]
  }
  for (name, value) in required where value.isEmpty {
    throw Refusal("\(name) is required")
  }
  if !config.schemaDir.hasSuffix("/") {
    throw Refusal(
      "schemaDir \(config.schemaDir) does not end in /, as a folder's path is written here")
  }
  if config.swiftFile == config.kotlin?.file {
    throw Refusal("swiftFile and kotlin.file are one path, \(config.swiftFile)")
  }
  if config.swiftFile.hasPrefix(config.schemaDir) {
    throw Refusal(
      "swiftFile \(config.swiftFile) is inside schemaDir \(config.schemaDir), where it would be read as schema; write it where the server and the apps compile it"
    )
  }
  var functions: [String: String] = [:]
  for method in config.methods {
    if !isIdentifier(method.name) {
      throw Refusal(
        "the method name \"\(method.name)\" is not a letter then letters, digits and _, as a path and a function name are"
      )
    }
    if let other = functions.updateValue(method.name, forKey: lowerFirst(method.name)) {
      throw Refusal(
        "the methods \(other) and \(method.name) have one client function, \(lowerFirst(method.name))"
      )
    }
  }
  let roots = config.methods.flatMap { [$0.input, $0.output] } + config.types
  let files = sources.sorted { $0.key < $1.key }.map { (file: $0.key, text: $0.value) }
  let found = try structures(roots: roots, sources: files, schemaDir: config.schemaDir)
  for method in config.methods where method.isGet {
    if found.first(where: { $0.name == method.input })?.fields.isEmpty != true {
      throw Refusal(
        "\(method.name) is a Get method, and its input \(method.input) has fields; a Get method's input is a struct with none"
      )
    }
    if config.kotlin != nil {
      throw Refusal(
        "\(method.name) is a Get method, which has no Kotlin client; set kotlin to nil, or isGet to false"
      )
    }
  }
  var written = [config.swiftFile: swift(config, structures: found)]
  if let kotlin = config.kotlin {
    written[kotlin.file] = kotlinText(config, package: kotlin.package, structures: found)
  }
  return written
}

private func isIdentifier(_ name: String) -> Bool {
  let letters = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ"
  guard let first = name.first, letters.contains(first) else { return false }
  return name.allSatisfy { letters.contains($0) || "0123456789_".contains($0) }
}

/// The generated files by their paths, the Swift file and the Kotlin file when the Config names one, from the Swift
/// files under root's schemaDir and its subfolders. The error is a Refusal naming what it cannot write: an incomplete
/// Config, a schemaDir that is no folder, a file that does not parse, a root or a field's type that is no struct of
/// the schema, a field the apps cannot read (a dictionary, a tuple, an attribute, no written type), a struct that is
/// more than stored properties, CodingKeys and nested structs, a struct that holds itself with no list between, a Date
/// that is not a field's `Date?`, a property CodingKeys leaves out, a name the generated files cannot take, two
/// structs of one name the API reaches, a Get method whose input has fields, and a Get method with Kotlin.
public func generate(_ config: Config, root: URL) throws -> [String: String] {
  try generate(
    config,
    sources: schemaSources(under: root.appending(path: config.schemaDir), named: config.schemaDir))
}

/// Writes every generated file under root, making its folders.
public func write(_ config: Config, root: URL) throws {
  for (path, content) in try generate(config, root: root) {
    let file = root.appending(path: path)
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(content.utf8).write(to: file)
  }
}

/// The paths, sorted, of the generated files that are missing under root or differ from what generate writes.
public func staleFiles(_ config: Config, root: URL) throws -> [String] {
  var paths: [String] = []
  for (path, content) in try generate(config, root: root) {
    let file = root.appending(path: path)
    guard FileManager.default.fileExists(atPath: file.path) else {
      paths.append(path)
      continue
    }
    if try Data(contentsOf: file) != Data(content.utf8) {
      paths.append(path)
    }
  }
  return paths.sorted()
}

/// Every Swift file under the folder and its subfolders, by its path with the folder's given name before it.
private func schemaSources(under folder: URL, named name: String) throws -> [String: String] {
  var isFolder: ObjCBool = false
  guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isFolder),
    isFolder.boolValue
  else {
    throw Refusal("schemaDir \(name) is no folder under \(folder.deletingLastPathComponent().path)")
  }
  var sources: [String: String] = [:]
  for path in try FileManager.default.subpathsOfDirectory(atPath: folder.path)
  where path.hasSuffix(".swift") {
    let data = try Data(contentsOf: folder.appending(path: path))
    guard let text = String(data: data, encoding: .utf8) else {
      throw Refusal("\(name + path) is not UTF-8 text")
    }
    sources[name + path] = text
  }
  return sources
}
