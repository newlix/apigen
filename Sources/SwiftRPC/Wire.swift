/// What a field's type is to the apps. The generator switches on it and names each case, so the compiler asks about
/// a case added later.
indirect enum Wire: Equatable {
  case string
  case bool
  case int
  case int64
  case double
  /// A `Date?`: the milliseconds since 1970 on the wire; no time is null or no key.
  case time
  case structure(String)
  case list(Wire)
  case optional(Wire)

  /// The struct the type holds through optionals alone, which Swift stores inside the holder.
  var heldWithNoList: String? {
    switch self {
    case .structure(let name): name
    case .optional(let inner): inner.heldWithNoList
    case .string, .bool, .int, .int64, .double, .time, .list: nil
    }
  }

  /// The struct a field holds under its lists and optionals, if it holds one.
  var structure: String? {
    switch self {
    case .structure(let name): name
    case .list(let inner), .optional(let inner): inner.structure
    case .string, .bool, .int, .int64, .double, .time: nil
    }
  }
}

struct Field: Equatable {
  /// The apps' property name, the schema property's own.
  let name: String
  /// Whether the schema writes the name between backticks, as Swift must for a keyword.
  let isEscaped: Bool
  let jsonName: String
  let type: Wire
}

struct Structure: Equatable {
  let name: String
  let fields: [Field]

  var hasTime: Bool { fields.contains { $0.type == .time } }
}

/// The names a struct of the API cannot take: the types a field's type is read as, and the types the generated files
/// name without their module or package.
let takenNames: Set<String> = [
  // the Swift file
  "String", "Bool", "Int", "Int64", "Double", "Date", "API", "APITransport", "CodingKeys",
  "CodingKey", "Decoder",
  "Encoder", "Codable", "Hashable", "Sendable", "Foundation", "Type", "Protocol",
  // the Kotlin file
  "Boolean", "Long", "List", "Json", "KSerializer", "SerialName", "Serializable",
  "SerialDescriptor",
  "PrimitiveSerialDescriptor", "PrimitiveKind", "JsonDecoder", "ApiJson", "ApiTimeSerializer",
  "ApiTransport",
]

/// Every struct reachable from the roots, each after the structs it holds, so the generated file reads leaves first.
func structures(roots: [String], sources: [(file: String, text: String)], schemaDir: String)
  throws(Refusal)
  -> [Structure]
{
  var walk = Walk(schemaDir: schemaDir)
  for source in sources {
    guard let found = scan(source.text, file: source.file) else {
      throw Refusal("\(source.file) does not parse as Swift")
    }
    for declared in found.structs {
      walk.declared[declared.name, default: []].append(declared)
    }
    for added in found.extensions where walk.extensions[added.name] == nil {
      walk.extensions[added.name] = added
    }
  }
  for root in roots {
    guard let declaration = try walk.declaration(named: root) else {
      throw Refusal("the root \(root) is not a struct declared under \(schemaDir)")
    }
    try walk.visit(declaration)
  }
  if let cycle = cycle(in: walk.found) {
    throw Refusal(
      "\(cycle.joined(separator: " holds ")) with no list between, and a Swift struct cannot hold itself; hold it in a list"
    )
  }
  return walk.found
}

/// The first struct that holds itself through fields and optionals alone, with the structs on the way back to it.
private func cycle(in structures: [Structure]) -> [String]? {
  var held: [String: [String]] = [:]
  for structure in structures {
    held[structure.name] = structure.fields.compactMap { $0.type.heldWithNoList }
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
  let schemaDir: String
  var declared: [String: [Declared]] = [:]
  /// The first extension of each name.
  var extensions: [String: Extension] = [:]
  var seen: Set<String> = []
  var found: [Structure] = []

  /// The one struct of the name, nil when the sources declare none. Two of one name are refused when the API reaches
  /// the name, as the apps name each type once.
  func declaration(named name: String) throws(Refusal) -> Declared? {
    guard let all = declared[name], let first = all.first else { return nil }
    if all.count > 1 {
      let places = all.map { "\($0.file):\($0.line)" }.joined(separator: " and at ")
      throw Refusal("\(name) is declared at \(places); the apps name each type once")
    }
    return first
  }

  mutating func visit(_ declaration: Declared) throws(Refusal) {
    let name = declaration.name
    if seen.contains(name) {
      return
    }
    seen.insert(name)
    if name.contains("`") {
      throw Refusal(
        "a struct of the API is named \(name) (\(declaration.file):\(declaration.line)), a word Swift reserves; give it another name"
      )
    }
    if let added = extensions[name] {
      throw Refusal(
        "\(name) is extended at \(added.file):\(added.line); a schema struct is declared in one place, its CodingKeys inside it"
      )
    }
    if takenNames.contains(name) {
      throw Refusal(
        "a struct of the API is named \(name) (\(declaration.file):\(declaration.line)), the name of a type the apps' code uses; give it another name"
      )
    }
    if let problem = declaration.problems.first {
      throw Refusal(problem.hasPrefix("'") ? name + problem : "\(name) \(problem)")
    }
    var fields: [Field] = []
    for property in declaration.properties {
      if fields.contains(where: { $0.name == property.name }) {
        throw Refusal("\(name) declares \(property.name) twice")
      }
      if property.name == "CodingKeys" {
        throw Refusal(
          "\(name).CodingKeys is a property; the generated type's CodingKeys has that name, so give it another"
        )
      }
      let type = try wire(of: property, in: name)
      if let inner = type.structure, let held = try self.declaration(named: inner) {
        try visit(held)
      }
      let jsonName = try jsonName(of: property, in: declaration)
      if let other = fields.first(where: { $0.jsonName == jsonName }) {
        throw Refusal(
          "\(name).\(other.name) and \(name).\(property.name) have one JSON name, \"\(jsonName)\"")
      }
      fields.append(
        Field(name: property.name, isEscaped: property.isEscaped, jsonName: jsonName, type: type))
    }
    if let keys = declaration.codingKeys {
      for key in keys where !declaration.properties.contains(where: { $0.name == key.name }) {
        throw Refusal(
          "\(name)'s CodingKeys has a case \(key.name), and \(name) has no such stored property")
      }
    }
    found.append(Structure(name: name, fields: fields))
  }

  private func jsonName(of property: Property, in declaration: Declared) throws(Refusal) -> String {
    let field = "\(declaration.name).\(property.name)"
    guard let keys = declaration.codingKeys else { return property.name }
    guard let key = keys.first(where: { $0.name == property.name }) else {
      throw Refusal(
        "\(field) has no case in \(declaration.name)'s CodingKeys, so it is not on the wire; give it a case, or move it out of the wire type"
      )
    }
    guard let jsonName = key.jsonName else {
      throw Refusal("\(field)'s case in CodingKeys has a raw value that is not one plain string")
    }
    if jsonName.isEmpty || jsonName.contains(where: { "\"$".contains($0) }) {
      throw Refusal(
        "\(field)'s JSON name \"\(jsonName)\" is empty or holds a quote or a dollar sign, which the generated files cannot write as it is"
      )
    }
    return jsonName
  }

  private func wire(of property: Property, in owner: String) throws(Refusal) -> Wire {
    let field = "\(owner).\(property.name)"
    if let attribute = property.attributes.first {
      throw Refusal(
        "\(field) has the attribute \(attribute); the apps read a plain stored property")
    }
    guard let written = property.type else {
      throw Refusal(
        "\(field) has no type written after its own name; write it (var \(property.name): Int)")
    }
    if written == .optional(.date) {
      return .time
    }
    return try wire(
      written, at: Place(field: field, text: property.typeText, isTop: true, isInList: false))
  }

  /// Where in a field's type a conversion stands, for a refusal's words.
  private struct Place {
    let field: String
    let text: String
    var isTop: Bool
    var isInList: Bool
  }

  private func wire(_ written: Written, at place: Place) throws(Refusal) -> Wire {
    var inside = place
    inside.isTop = false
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
        throw Refusal(
          "\(place.field) has type \(place.text), and \(name) is not a struct declared under \(schemaDir); \(read)"
        )
      }
      return .structure(name)
    case .other:
      throw Refusal("\(place.field) has type \(place.text), which the apps cannot read; \(read)")
    case .date:
      // a field's own Date? is a time, returned before this; a Date anywhere else is none
      if place.isTop {
        throw Refusal(
          "\(place.field) has type \(place.text); a time is a field of type Date?, nil for no time")
      }
      if place.isInList {
        throw Refusal(
          "\(place.field) has type \(place.text), a list of times, which no app has read; a list of a struct that holds the Date? is read"
        )
      }
      throw Refusal(
        "\(place.field) has type \(place.text); a time is a field of type Date? with nothing more around it"
      )
    }
  }

  private var read: String {
    "the apps read String, Bool, Int, Int64, Double, Date?, T?, [T] and the structs declared there, each written so"
  }
}
