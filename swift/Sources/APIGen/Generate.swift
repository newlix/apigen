import Foundation

/// The Kotlin file by its path, from the Swift sources given by their paths.
func generate(_ config: Config, sources: [String: String]) throws(Refusal) -> [String: String] {
  for (name, value) in [
    ("swiftDir", config.swiftDir), ("kotlinFile", config.kotlinFile),
    ("kotlinPackage", config.kotlinPackage),
  ] where value.isEmpty {
    throw Refusal("\(name) is required")
  }
  for method in config.methods where !isIdentifier(method.name) {
    throw Refusal(
      "the method name \"\(method.name)\" is not a letter then letters, digits and _, as a path and a function name are"
    )
  }
  let roots = config.methods.flatMap { [$0.input, $0.output] } + config.types
  let files = sources.sorted { $0.key < $1.key }.map { (file: $0.key, text: $0.value) }
  let found = try structures(roots: roots, sources: files, swiftDir: config.swiftDir)
  return [config.kotlinFile: kotlin(config, structures: found)]
}

private func isIdentifier(_ name: String) -> Bool {
  let letters = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ"
  guard let first = name.first, letters.contains(first) else { return false }
  return name.allSatisfy { letters.contains($0) || "0123456789_".contains($0) }
}

/// The Kotlin file by its path, from the Swift files under root's swiftDir and its subfolders. The error is a Refusal
/// naming what it cannot write: an incomplete Config, a swiftDir that is no folder, a file that does not parse, a root
/// or a field's type that is no struct of the sources, a field the apps cannot read (a dictionary, a tuple, an
/// attribute, no written type), a struct whose JSON is not its stored properties' (generic, lazy, #if, its own
/// init(from:) or encode(to:)), a Date that is not a field's `Date?`, a property CodingKeys leaves out, a name the
/// Kotlin file cannot take, and two structs of one name the API reaches.
public func generate(_ config: Config, root: URL) throws -> [String: String] {
  try generate(
    config,
    sources: swiftSources(under: root.appending(path: config.swiftDir), named: config.swiftDir))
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
private func swiftSources(under folder: URL, named name: String) throws -> [String: String] {
  var isFolder: ObjCBool = false
  guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isFolder),
    isFolder.boolValue
  else {
    throw Refusal("swiftDir \(name) is no folder under \(folder.deletingLastPathComponent().path)")
  }
  let prefix = name.hasSuffix("/") ? name : name + "/"
  var sources: [String: String] = [:]
  for path in try FileManager.default.subpathsOfDirectory(atPath: folder.path)
  where path.hasSuffix(".swift") {
    sources[prefix + path] = try String(contentsOf: folder.appending(path: path), encoding: .utf8)
  }
  return sources
}
