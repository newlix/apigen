/// Every switch over it names each case, with no default, so the compiler asks about a case added later.
enum FieldType: Equatable {
  case time
  case value(Wire)

  var structureOutsideLists: String? {
    switch self {
    case .time: nil
    case .value(let value): value.structureOutsideLists
    }
  }

  var structure: String? {
    switch self {
    case .time: nil
    case .value(let value): value.structure
    }
  }
}

indirect enum Wire: Equatable {
  case string
  case bool
  case int
  case int64
  case double
  case structure(String)
  case list(Wire)
  case optional(Wire)

  var structureOutsideLists: String? {
    switch self {
    case .structure(let name): name
    case .optional(let inner): inner.structureOutsideLists
    case .string, .bool, .int, .int64, .double, .list: nil
    }
  }

  var structure: String? {
    switch self {
    case .structure(let name): name
    case .list(let inner), .optional(let inner): inner.structure
    case .string, .bool, .int, .int64, .double: nil
    }
  }
}

struct Field: Equatable {
  let name: String
  let isEscaped: Bool
  let jsonName: String
  let type: FieldType
}

struct Structure: Equatable {
  let name: String
  let fields: [Field]

  var hasTime: Bool { fields.contains { $0.type == .time } }
}

let takenNames: Set<String> = [
  "String", "Bool", "Int", "Int64", "Double", "Date", "API", "APITransport", "CodingKeys",
  "CodingKey", "Decoder", "Encoder", "Codable", "Hashable", "Sendable", "Foundation", "Type",
  "Protocol",
  "Boolean", "Long", "List", "Json", "KSerializer", "SerialName", "Serializable",
  "SerialDescriptor", "PrimitiveSerialDescriptor", "PrimitiveKind", "JsonDecoder", "ApiJson",
  "ApiTimeSerializer", "ApiTransport", "API_PATH_PREFIX", "APIRequest", "APIVerb", "APIResponse",
  "APICallError", "ApiRequest", "ApiResponse", "ApiCallException", "ApiRefused",
  "ApiUnreadableAnswer", "ApiUnwritableInput", "ApiVerb", "IllegalArgumentException", "Exception",
  "Throwable", "GET", "POST", "Input", "Output",
]

struct Schema {
  /// The structs outside the methods, each after those it holds outside a list.
  var shared: [Structure]
  var methods: [Method]
  /// The name of the one struct of shared written : Error, the body of a response of another status than 200.
  var errorBody: String

  var structures: [Structure] { shared + methods.flatMap(\.structures) }
}

/// Its Input and Output are named "<method>.Input" and "<method>.Output", as the generated files reach them.
struct Method {
  let name: String
  let call: Call
  let output: Structure

  enum Call {
    /// A GET, which a cache in front of the server can answer, so it is called signed out.
    case get
    case post(input: Structure, access: Access)
  }

  var structures: [Structure] {
    switch call {
    case .get: [output]
    case .post(let input, _): [input, output]
    }
  }
}

enum Access {
  case signedOut
  case signedIn
}

/// What a method's enum inherits, which says who calls it.
enum Marker: String, CaseIterable {
  case signedIn = "SignedIn"
  case signedOut = "SignedOut"
  case get = "Get"

  /// "enum Put: SignedIn (or : SignedOut, or : Get)"
  static func written(for name: String) -> String {
    let others = allCases.dropFirst().map { "or : \($0.rawValue)" }.joined(separator: ", ")
    return "enum \(name): \(allCases[0].rawValue) (\(others))"
  }
}

func schema(sources: [(file: String, text: String)], schemaFolder: String) throws(Refusal) -> Schema
{
  var walk = Walk(schemaFolder: schemaFolder)
  var declaredMethods: [MethodDeclaration] = []
  var structsInOrder: [StructDeclaration] = []
  var extensions: [Extension] = []
  for source in sources {
    let found = try declarations(in: source.text, file: source.file)
    for declared in found.structs {
      walk.declared[declared.name, default: []].append(declared)
      structsInOrder.append(declared)
    }
    declaredMethods += found.methods
    extensions += found.extensions
    for added in found.extensions where walk.extensions[added.name] == nil {
      walk.extensions[added.name] = added
    }
  }
  if let marked = structsInOrder.first(where: { declared in
    declared.inherited.contains { Marker(rawValue: $0) != nil }
  }) {
    throw Refusal(
      "\(marked.name) is a struct written : \(marked.inherited.joined(separator: ", ")); a method is an enum, \(Marker.written(for: marked.name))",
      file: marked.file, line: marked.line)
  }
  guard !declaredMethods.isEmpty else {
    throw Refusal(
      "no method is declared under \(schemaFolder); a method is written enum Name: SignedIn { struct Input { … }; struct Output { … } }, or SignedOut, or Get with an Output alone"
    )
  }
  walk.methodNames = Set(declaredMethods.map(\.name))
  var methods: [Method] = []
  for declared in declaredMethods {
    methods.append(
      try method(
        declared, among: declaredMethods, extensions: extensions, walk: &walk))
  }
  let errors = structsInOrder.filter { $0.inherited == ["Error"] && !$0.isNested }
  if errors.count > 1 {
    let others = errors.dropFirst().map { "\($0.file):\($0.line)" }.joined(separator: " and at ")
    throw Refusal(
      "\(errors[0].name) is written : Error here and another struct at \(others); the API has one error body",
      file: errors[0].file, line: errors[0].line)
  }
  if let error = errors.first, let declaration = try walk.declaration(named: error.name) {
    try walk.visit(declaration)
  }
  if let unread = structsInOrder.first(where: {
    !$0.inherited.isEmpty && !walk.seen.contains($0.name)
  }) {
    throw walk.inheritanceRefusal(unread)
  }
  if let unused = structsInOrder.first(where: { !walk.seen.contains($0.name) }) {
    throw Refusal(
      "\(unused.name) is declared and no method reaches it; hold it in a field of a method's Input or Output, or take it out",
      file: unused.file, line: unused.line)
  }
  if let cycle = cycle(in: walk.found), let first = try walk.declaration(named: cycle[0]) {
    throw Refusal(
      "\(cycle.joined(separator: " holds ")) with no list between, and a Swift struct cannot hold itself; hold it in a list",
      file: first.file, line: first.line)
  }
  guard let error = errors.first else {
    throw Refusal(
      "no error body is declared under \(schemaFolder); what a response of another status than 200 holds is one struct at a file's top level written : Error, struct Refused: Error { var code: String }"
    )
  }
  if error.properties.isEmpty {
    throw Refusal(
      "\(error.name) is the error body and has no field; give it one, var code: String, so a body that is no JSON object is not read as it",
      file: error.file, line: error.line)
  }
  return Schema(shared: walk.found, methods: methods, errorBody: error.name)
}

private func method(
  _ declared: MethodDeclaration, among all: [MethodDeclaration], extensions: [Extension],
  walk: inout Walk
) throws(Refusal) -> Method {
  let name = declared.name
  func refusal(_ text: String, line: Int? = nil) -> Refusal {
    Refusal(text, file: declared.file, line: line ?? declared.line)
  }
  let twins = all.filter { $0.name == name }
  if twins.count > 1, let first = twins.first {
    let others = twins.dropFirst().map { "\($0.file):\($0.line)" }.joined(separator: " and at ")
    throw Refusal(
      "the method \(name) is declared here and at \(others); the apps name each method once",
      file: first.file, line: first.line)
  }
  if declared.isNested {
    throw refusal(
      "\(name) is declared inside another declaration; a method is an enum at a file's top level")
  }
  try refuseName(name, of: .method, file: declared.file, line: declared.line)
  if let twin = walk.declared[name]?.first {
    throw refusal(
      "\(name) is a method here and a struct at \(twin.file):\(twin.line); the generated files hold both under one name, so give one another name"
    )
  }
  if declared.inherited == ["Error"] {
    throw refusal(
      "\(name) is an enum written : Error; the error body is a struct, struct \(name): Error { var code: String }"
    )
  }
  guard declared.inherited.count == 1, let marker = Marker(rawValue: declared.inherited[0]) else {
    let after = declared.inherited.isEmpty ? "" : ": " + declared.inherited.joined(separator: ", ")
    throw refusal(
      "\(name) is written enum \(name)\(after); a method says who calls it, \(Marker.written(for: name))"
    )
  }
  if let problem = declared.problems.first {
    throw refusal(problem.text, line: problem.line)
  }
  for owned in [name, "\(name).Input", "\(name).Output"] {
    if let added = extensions.first(where: { $0.written == owned }) {
      throw Refusal(
        "\(owned) is extended; a method and its Input and Output are declared in one place, a CodingKeys inside its struct",
        file: added.file, line: added.line)
    }
  }
  guard let output = declared.output else {
    throw refusal(
      "\(name) declares no struct Output; a method's answer is written struct Output { … } inside it, with no fields when it answers nothing"
    )
  }
  switch marker {
  case .get:
    if let input = declared.input {
      throw refusal(
        "\(name) is a Get, which is sent with no body, and declares struct Input; take the Input out, or write enum \(name): SignedOut",
        line: input.line)
    }
    return Method(name: name, call: .get, output: try walk.structure(ofAMethods: output))
  case .signedIn, .signedOut:
    guard let input = declared.input else {
      throw refusal(
        "\(name) declares no struct Input; what a method takes is written struct Input { … } inside it, with no fields when it takes nothing"
      )
    }
    return Method(
      name: name,
      call: .post(
        input: try walk.structure(ofAMethods: input),
        access: marker == .signedIn ? .signedIn : .signedOut),
      output: try walk.structure(ofAMethods: output))
  }
}

enum Named {
  case method
  case structure

  var words: String {
    switch self {
    case .method: "a method"
    case .structure: "a struct of the API"
    }
  }
}

private func refuseName(_ name: String, of kind: Named, file: String, line: Int) throws(Refusal) {
  if name.contains("`") {
    throw Refusal(
      "\(kind.words) is named \(name), a word Swift reserves; give it another name", file: file,
      line: line)
  }
  if takenNames.contains(name) {
    throw Refusal(
      "\(kind.words) is named \(name), a name the generated files use; give it another name",
      file: file, line: line)
  }
  if name.first.map({ $0.isASCII && $0.isUppercase }) != true {
    let why =
      switch kind {
      case .method:
        "a method's name begins with a capital letter, as its path and its types are written"
      case .structure:
        "a struct's name begins with a capital letter, as no name the generated files write beside it does"
      }
    throw Refusal("\(kind.words) is named \(name); \(why)", file: file, line: line)
  }
  if kind == .method, !name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") })
  {
    throw Refusal(
      "a method is named \(name); its name is its path, so it is ASCII letters, digits and _",
      file: file, line: line)
  }
}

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
  var extensions: [String: Extension] = [:]
  var methodNames: Set<String> = []
  var seen: Set<String> = []
  var found: [Structure] = []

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

  /// A struct outside the methods, found once, after the structs its fields hold.
  mutating func visit(_ declaration: StructDeclaration) throws(Refusal) {
    let name = declaration.name
    let file = declaration.file
    if seen.contains(name) {
      return
    }
    seen.insert(name)
    try refuseName(name, of: .structure, file: file, line: declaration.line)
    if let added = extensions[name] {
      throw Refusal(
        "\(name) is extended; a schema struct is declared in one place, its CodingKeys inside it",
        file: added.file, line: added.line)
    }
    let isTheError = declaration.inherited == ["Error"] && !declaration.isNested
    if !declaration.inherited.isEmpty, !isTheError {
      throw inheritanceRefusal(declaration)
    }
    found.append(try structure(of: declaration))
  }

  /// A method's Input or Output, which no field holds and no name check reads: its name is the method's.
  mutating func structure(ofAMethods declaration: StructDeclaration) throws(Refusal) -> Structure {
    if !declaration.inherited.isEmpty {
      throw inheritanceRefusal(declaration)
    }
    return try structure(of: declaration)
  }

  func inheritanceRefusal(_ declaration: StructDeclaration) -> Refusal {
    Refusal(
      "\(declaration.name) is written : \(declaration.inherited.joined(separator: ", ")); a schema struct inherits nothing, and one struct at a file's top level is written : Error, the API's error body",
      file: declaration.file, line: declaration.line)
  }

  private mutating func structure(of declaration: StructDeclaration) throws(Refusal) -> Structure {
    let name = declaration.name
    let file = declaration.file
    if let problem = declaration.problems.first {
      throw Refusal(problem.text, file: file, line: problem.line)
    }
    var fields: [Field] = []
    for property in declaration.properties {
      if fields.contains(where: { $0.name == property.name }) {
        throw Refusal("\(name) declares \(property.name) twice", file: file, line: property.line)
      }
      if property.name.first?.isUppercase == true {
        throw Refusal(
          "\(name).\(property.name) begins with a capital letter, as the types the generated files name do; begin it with a small letter, and write its JSON name in CodingKeys (case name = \"\(property.name)\")",
          file: file, line: property.line)
      }
      let swiftsOwn: String? =
        switch property.name {
        case "hashValue": "the generated type is Hashable, which has a hashValue of its own"
        case "self": "Swift reads a value's .self as the value"
        default: nil
        }
      if let swiftsOwn {
        throw Refusal(
          "\(name).\(property.name) is a property; \(swiftsOwn), so give it another name",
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
    return Structure(name: name, fields: fields)
  }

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
      if ["Input", "Output"].contains(name) || methodNames.contains(name) {
        throw refusal(methodsOwn)
      }
      guard try declaration(named: name) != nil else {
        throw refusal(", and no struct \(name) is declared under \(schemaFolder); \(typeRule)")
      }
      return .structure(name)
    case .other:
      if place.typeText.contains(".Input") || place.typeText.contains(".Output") {
        throw refusal(methodsOwn)
      }
      throw refusal(", which the apps cannot read; \(typeRule)")
    case .date:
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

  private let methodsOwn =
    ", a method or a method's own Input or Output, which no field holds; declare the struct two methods hold outside them"

  private var typeRule: String {
    "a field's type is String, Bool, Int, Int64, Double, Date?, T?, [T] or a struct declared under \(schemaFolder)"
  }
}
