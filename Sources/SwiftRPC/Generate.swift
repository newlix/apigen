import Foundation

/// A Config that `checked` took. The schema's reader and the two writers take this and never a Config, so no
/// schema is read and nothing is written for a Config that is refused.
struct CheckedConfig {
  let methods: [Method]
  let otherTypes: [String]
  let pathPrefix: String
  let schemaFolder: String
  let swiftFile: String
  let kotlin: KotlinTarget?
}

/// The Kotlin file with its methods, every one a post: a get has no Kotlin client.
struct KotlinTarget {
  let file: String
  let package: String
  let posts: [Post]
}

struct Post {
  let name: String
  let input: String
  let output: String
}

/// The generated files by their paths, from the schema's sources given by their paths.
func generated(_ config: CheckedConfig, sources: [String: String]) throws(Refusal) -> [String:
  String]
{
  var named: [NamedType] = []
  for method in config.methods {
    switch method {
    case .post(let name, let input, let output):
      named.append(NamedType(name: input, namedBy: "the method \(name)'s input"))
      named.append(NamedType(name: output, namedBy: "the method \(name)'s output"))
    case .get(let name, let output):
      named.append(NamedType(name: output, namedBy: "the method \(name)'s output"))
    }
  }
  named += config.otherTypes.map { NamedType(name: $0, namedBy: "a name in otherTypes") }
  let files = sources.sorted { $0.key < $1.key }.map { (file: $0.key, text: $0.value) }
  let found = try structures(named: named, sources: files, schemaFolder: config.schemaFolder)
  var written = [
    config.swiftFile: swiftText(
      methods: config.methods, pathPrefix: config.pathPrefix, schemaFolder: config.schemaFolder,
      structures: found)
  ]
  if let kotlin = config.kotlin {
    written[kotlin.file] = kotlinText(
      kotlin, pathPrefix: config.pathPrefix, schemaFolder: config.schemaFolder, structures: found)
  }
  return written
}

func checked(_ config: Config) throws(Refusal) -> CheckedConfig {
  var required = [("schemaFolder", config.schemaFolder), ("swiftFile", config.swiftFile)]
  if let kotlin = config.kotlin {
    required += [("kotlin.file", kotlin.file), ("kotlin.package", kotlin.package)]
  }
  for (name, value) in required where value.isEmpty {
    throw Refusal("\(name) is required")
  }
  if !config.schemaFolder.hasSuffix("/") {
    throw Refusal(
      "schemaFolder \(config.schemaFolder) does not end in /, as a folder's path is written here")
  }
  if !config.swiftFile.hasSuffix(".swift") {
    throw Refusal("swiftFile \(config.swiftFile) does not end in .swift")
  }
  if let kotlin = config.kotlin {
    if !kotlin.file.hasSuffix(".kt") {
      throw Refusal("kotlin.file \(kotlin.file) does not end in .kt")
    }
    let names = kotlin.package.split(separator: ".", omittingEmptySubsequences: false).map(
      String.init)
    if !names.allSatisfy({ isIdentifier($0) && !kotlinKeywords.contains($0) }) {
      throw Refusal(
        "kotlin.package \(kotlin.package) is not names joined by dots (app.api), each a letter then letters, digits and _, and no word Kotlin reserves"
      )
    }
  }
  if (folders(of: config.swiftFile) ?? []).starts(
    with: folders(of: config.schemaFolder) ?? [config.schemaFolder])
  {
    throw Refusal(
      "swiftFile \(config.swiftFile) is inside schemaFolder \(config.schemaFolder), where it would be read as schema; write it where the server and the apps compile it"
    )
  }
  let prefix = config.pathPrefix
  let prefixFolders = prefix.split(separator: "/").map(String.init)
  if let odd = prefixFolders.first(where: { folder in
    folder == "." || folder == ".."
      || !folder.allSatisfy { (identifierCharacters + "-.").contains($0) }
  }) {
    throw Refusal(
      "pathPrefix \"\(prefix)\" has the folder \"\(odd)\"; a folder of it is letters, digits, - _ and ."
    )
  }
  let written = prefixFolders.map { $0 + "/" }.joined()
  if prefix != written {
    throw Refusal(
      "pathPrefix \"\(prefix)\" is written \"\(written)\": relative to the server's base URL, each folder ending in a slash"
    )
  }
  var functions: [String: String] = [:]
  var posts: [Post] = []
  for method in config.methods {
    if !isIdentifier(method.name) {
      throw Refusal(
        "the method name \"\(method.name)\" is not a letter then letters, digits and _, as a path and a function name are"
      )
    }
    if let other = functions.updateValue(method.name, forKey: lowercasingFirst(method.name)) {
      throw Refusal(
        "the methods \(other) and \(method.name) have one client function, \(lowercasingFirst(method.name))"
      )
    }
    switch method {
    case .post(let name, let input, let output):
      posts.append(Post(name: name, input: input, output: output))
    case .get(let name, _):
      if config.kotlin != nil {
        throw Refusal(
          "\(name) is a get method, which has no Kotlin client; set kotlin to nil, or make it a post"
        )
      }
    }
  }
  return CheckedConfig(
    methods: config.methods, otherTypes: config.otherTypes, pathPrefix: config.pathPrefix,
    schemaFolder: config.schemaFolder, swiftFile: config.swiftFile,
    kotlin: config.kotlin.map { KotlinTarget(file: $0.file, package: $0.package, posts: posts) })
}

private let letters = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ"
private let identifierCharacters = letters + "0123456789_"

private func isIdentifier(_ name: String) -> Bool {
  guard let first = name.first, letters.contains(first) else { return false }
  return name.allSatisfy { identifierCharacters.contains($0) }
}

/// The folders a relative path goes through from the root, each "." and ".." taken out, so two spellings of one
/// place compare equal; nil when it leaves the root.
private func folders(of path: String) -> [String]? {
  var folders: [String] = []
  for part in path.split(separator: "/") where part != "." {
    if part != ".." {
      folders.append(String(part))
    } else if folders.popLast() == nil {
      return nil
    }
  }
  return folders
}

/// The generated files by their paths, from the Swift files under root's schemaFolder and its subfolders. What it
/// cannot write it refuses by throwing a Refusal.
public func generate(_ config: Config, root: URL) throws -> [String: String] {
  let checked = try checked(config)
  let sources = try schemaSources(
    under: root.appending(path: checked.schemaFolder), named: checked.schemaFolder)
  return try generated(checked, sources: sources)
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
    throw Refusal(
      "schemaFolder \(name) is no folder under \(folder.deletingLastPathComponent().path)")
  }
  var sources: [String: String] = [:]
  for path in try FileManager.default.subpathsOfDirectory(atPath: folder.path)
  where path.hasSuffix(".swift") {
    let data = try Data(contentsOf: folder.appending(path: path))
    guard let text = String(data: data, encoding: .utf8) else {
      throw Refusal("the file is not UTF-8 text", file: name + path, line: 1)
    }
    sources[name + path] = text
  }
  return sources
}
