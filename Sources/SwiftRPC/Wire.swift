/// What a field's type is to the apps. The generator switches on it and names each case, so the compiler asks about
/// a case added later.
enum FieldType: Equatable {
  /// A `Date?`: the milliseconds since 1970 on the wire; no time is null or no key. A time is a whole field's type:
  /// a list of times or an optional one cannot be built.
  case time
  case value(Wire)

  /// The struct the type holds through optionals alone, which Swift stores inside the holder.
  var structureOutsideLists: String? {
    switch self {
    case .time: nil
    case .value(let value): value.structureOutsideLists
    }
  }

  /// The struct a field holds under its lists and optionals, if it holds one.
  var structure: String? {
    switch self {
    case .time: nil
    case .value(let value): value.structure
    }
  }
}

/// A field's type that is no time, and each type inside its lists and optionals.
indirect enum Wire: Equatable {
  case string
  case bool
  case int
  case int64
  case double
  case structure(String)
  case list(Wire)
  case optional(Wire)

  /// The struct the type holds through optionals alone, which Swift stores inside the holder.
  var structureOutsideLists: String? {
    switch self {
    case .structure(let name): name
    case .optional(let inner): inner.structureOutsideLists
    case .string, .bool, .int, .int64, .double, .list: nil
    }
  }

  /// The struct the type holds under its lists and optionals, if it holds one.
  var structure: String? {
    switch self {
    case .structure(let name): name
    case .list(let inner), .optional(let inner): inner.structure
    case .string, .bool, .int, .int64, .double: nil
    }
  }
}

struct Field: Equatable {
  /// The apps' property name, the schema property's own.
  let name: String
  /// Whether the schema writes the name between backticks, as Swift must for a keyword.
  let isEscaped: Bool
  let jsonName: String
  let type: FieldType
}

struct Structure: Equatable {
  let name: String
  let fields: [Field]

  var hasTime: Bool { fields.contains { $0.type == .time } }
}

/// The names a struct of the API cannot take: the types a field's type is read as, and what the generated files
/// declare or name without its module or package. WireTests reads the names out of the generated files and fails
/// while one of them is not here.
let takenNames: Set<String> = [
  // the Swift file
  "String", "Bool", "Int", "Int64", "Double", "Date", "API", "APITransport", "CodingKeys",
  "CodingKey", "Decoder", "Encoder", "Codable", "Hashable", "Sendable", "Foundation", "Type",
  "Protocol",
  // the Kotlin file
  "Boolean", "Long", "List", "Json", "KSerializer", "SerialName", "Serializable",
  "SerialDescriptor", "PrimitiveSerialDescriptor", "PrimitiveKind", "JsonDecoder", "ApiJson",
  "ApiTimeSerializer", "ApiTransport", "API_PATH_PREFIX",
]

/// A type the Config names, with the Config's own words for where: "the method PutNote's input".
struct NamedType {
  let name: String
  let namedBy: String
}

/// Every struct reachable from the roots, each after the structs it holds, so the generated file reads leaves first.
func structures(named: [NamedType], sources: [(file: String, text: String)], schemaFolder: String)
  throws(Refusal)
  -> [Structure]
{
  var walk = Walk(schemaFolder: schemaFolder)
  for source in sources {
    let found = try declarations(in: source.text, file: source.file)
    for declared in found.structs {
      walk.declared[declared.name, default: []].append(declared)
    }
    for added in found.extensions where walk.extensions[added.name] == nil {
      walk.extensions[added.name] = added
    }
  }
  for type in named {
    guard let declaration = try walk.declaration(named: type.name) else {
      throw Refusal(
        "\(type.namedBy) is \(type.name), and no struct \(type.name) is declared under \(schemaFolder)"
      )
    }
    try walk.visit(declaration)
  }
  if let cycle = cycle(in: walk.found), let first = try walk.declaration(named: cycle[0]) {
    throw Refusal(
      "\(cycle.joined(separator: " holds ")) with no list between, and a Swift struct cannot hold itself; hold it in a list",
      file: first.file, line: first.line)
  }
  return walk.found
}

/// The first struct that holds itself through fields and optionals alone, with the structs on the way back to it.
private func cycle(in structures: [Structure]) -> [String]? {
  var held: [String: [String]] = [:]
  for structure in structures {
    held[structure.name] = structure.fields.compactMap { $0.type.structureOutsideLists }
  }
  var done: Set<String> = []
  func search(_ name: String, path: [String]) -> [String]? {
    if let start = path.firstIndex(of: name) {
      return Array(path[start...]) + [name]
    }
    if done.contains(name) {
      return nil
    }
    for inner in held[name] ?? [] {
      if let found = search(inner, path: path + [name]) {
        return found
      }
    }
    done.insert(name)
    return nil
  }
  for structure in structures {
    if let found = search(structure.name, path: []) {
      return found
    }
  }
  return nil
}

private struct Walk {
  let schemaFolder: String
  var declared: [String: [StructDeclaration]] = [:]
  /// The first extension of each name.
  var extensions: [String: Extension] = [:]
  var seen: Set<String> = []
  var found: [Structure] = []

  /// The one struct of the name, nil when the sources declare none. Two of one name are refused when the API reaches
  /// the name, as the apps name each type once.
  func declaration(named name: String) throws(Refusal) -> StructDeclaration? {
    guard let all = declared[name], let first = all.first else { return nil }
    if all.count > 1 {
      let others = all.dropFirst().map { "\($0.file):\($0.line)" }.joined(separator: " and at ")
      throw Refusal(
        "\(name) is declared here and at \(others); the apps name each type once", file: first.file,
        line: first.line)
    }
    return first
  }

  mutating func visit(_ declaration: StructDeclaration) throws(Refusal) {
    let name = declaration.name
    let file = declaration.file
    if seen.contains(name) {
      return
    }
    seen.insert(name)
    if name.contains("`") {
      throw Refusal(
        "a struct of the API is named \(name), a word Swift reserves; give it another name",
        file: file, line: declaration.line)
    }
    if let added = extensions[name] {
      throw Refusal(
        "\(name) is extended; a schema struct is declared in one place, its CodingKeys inside it",
        file: added.file, line: added.line)
    }
    if takenNames.contains(name) {
      throw Refusal(
        "a struct of the API is named \(name), a name the generated files use; give it another name",
        file: file, line: declaration.line)
    }
    if let problem = declaration.problems.first {
      throw Refusal(problem.text, file: file, line: problem.line)
    }
    var fields: [Field] = []
    for property in declaration.properties {
      if fields.contains(where: { $0.name == property.name }) {
        throw Refusal("\(name) declares \(property.name) twice", file: file, line: property.line)
      }
      if property.name == "CodingKeys" {
        throw Refusal(
          "\(name).CodingKeys is a property; the generated type's CodingKeys has that name, so give it another",
          file: file, line: property.line)
      }
      let type = try fieldType(of: property, in: declaration)
      if let inner = type.structure, let held = try self.declaration(named: inner) {
        try visit(held)
      }
      let jsonName = try jsonName(of: property, in: declaration)
      if let other = fields.first(where: { $0.jsonName == jsonName }) {
        throw Refusal(
          "\(name).\(other.name) and \(name).\(property.name) have one JSON name, \"\(jsonName)\"",
          file: file, line: keyLine(of: property, in: declaration))
      }
      fields.append(
        Field(name: property.name, isEscaped: property.isEscaped, jsonName: jsonName, type: type))
    }
    if let keys = declaration.codingKeys {
      for key in keys where !declaration.properties.contains(where: { $0.name == key.name }) {
        throw Refusal(
          "\(name)'s CodingKeys has a case \(key.name), and \(name) has no field \(key.name)",
          file: file, line: key.line)
      }
    }
    found.append(Structure(name: name, fields: fields))
  }

  /// The line that gives the property its JSON name: its case in CodingKeys, else its own.
  private func keyLine(of property: Property, in declaration: StructDeclaration) -> Int {
    declaration.codingKeys?.first { $0.name == property.name }?.line ?? property.line
  }

  private func jsonName(of property: Property, in declaration: StructDeclaration) throws(Refusal)
    -> String
  {
    let field = "\(declaration.name).\(property.name)"
    func refusal(_ text: String) -> Refusal {
      Refusal(text, file: declaration.file, line: keyLine(of: property, in: declaration))
    }
    guard let keys = declaration.codingKeys else { return property.name }
    guard let key = keys.first(where: { $0.name == property.name }) else {
      throw refusal(
        "\(field) has no case in \(declaration.name)'s CodingKeys, so it is not on the wire; give it a case, or take it out of the schema struct"
      )
    }
    guard let jsonName = key.jsonName else {
      throw refusal(
        "\(field)'s case in CodingKeys has the raw value \(key.rawText); write one string literal with no backslash and no interpolation"
      )
    }
    if jsonName.isEmpty || jsonName.contains(where: { "\"$".contains($0) }) {
      throw refusal(
        "\(field)'s JSON name \"\(jsonName)\" is empty or holds a quote or a dollar sign, which the generated files cannot write as it is"
      )
    }
    return jsonName
  }

  private func fieldType(of property: Property, in declaration: StructDeclaration) throws(Refusal)
    -> FieldType
  {
    let field = "\(declaration.name).\(property.name)"
    if let attribute = property.attributes.first {
      throw Refusal(
        "\(field) has the attribute \(attribute); a field is written var \(property.name): Type alone",
        file: declaration.file, line: property.line)
    }
    guard let written = property.type else {
      throw Refusal(
        "\(field) has no type written after its own name; write it (var \(property.name): Int)",
        file: declaration.file, line: property.line)
    }
    if written == .optional(.date) {
      return .time
    }
    return .value(
      try wire(
        written,
        at: Place(
          file: declaration.file, line: property.line, field: field, typeText: property.typeText,
          isTop: true, isInList: false)))
  }

  /// Where in a field's type a conversion stands, for a refusal's words.
  private struct Place {
    let file: String
    let line: Int
    let field: String
    let typeText: String
    var isTop: Bool
    var isInList: Bool
  }

  private func wire(_ written: WrittenType, at place: Place) throws(Refusal) -> Wire {
    var inside = place
    inside.isTop = false
    func refusal(_ text: String) -> Refusal {
      Refusal(
        "\(place.field) has type \(place.typeText)\(text)", file: place.file, line: place.line)
    }
    switch written {
    case .string: return .string
    case .bool: return .bool
    case .int: return .int
    case .int64: return .int64
    case .double: return .double
    case .list(let inner):
      inside.isInList = true
      return .list(try wire(inner, at: inside))
    case .optional(let inner): return .optional(try wire(inner, at: inside))
    case .named(let name):
      guard try declaration(named: name) != nil else {
        throw refusal(", and no struct \(name) is declared under \(schemaFolder); \(typeRule)")
      }
      return .structure(name)
    case .other:
      throw refusal(", which the apps cannot read; \(typeRule)")
    case .date:
      // a field's own Date? is a time, returned before this; a Date anywhere else is none
      if place.isTop {
        throw refusal("; a time is a field of type Date?, nil for no time")
      }
      if place.isInList {
        throw refusal(
          ", a list of times, which the apps cannot read; write a list of a struct that holds the Date?"
        )
      }
      throw refusal("; a time is a field of type Date? with nothing more around it")
    }
  }

  private var typeRule: String {
    "a field's type is String, Bool, Int, Int64, Double, Date?, T?, [T] or a struct declared under \(schemaFolder)"
  }
}
