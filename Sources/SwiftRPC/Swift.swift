import SwiftParser
import SwiftSyntax

/// The field's name as Swift writes it: between backticks where the schema wrote it so.
private func escapedName(_ field: Field) -> String {
  field.isEscaped ? "`\(field.name)`" : field.name
}

/// A field's type inside `enum API`.
private func swiftType(_ type: FieldType) -> String {
  switch type {
  // Foundation's, whatever the API names a type of its own
  case .time: "Foundation.Date?"
  case .value(let value): swiftType(value)
  }
}

/// A type that is no time inside `enum API`; with the prefix "API." where code outside it names the type (the
/// init(from:) extensions): every struct, at any depth, is API.X there.
private func swiftType(_ type: Wire, structPrefix: String = "") -> String {
  switch type {
  case .string: "String"
  case .bool: "Bool"
  case .int: "Int"
  case .int64: "Int64"
  case .double: "Double"
  case .list(let inner): "[" + swiftType(inner, structPrefix: structPrefix) + "]"
  case .optional(let inner): swiftType(inner, structPrefix: structPrefix) + "?"
  case .structure(let name): structPrefix + name
  }
}

/// What a missing or null key reads as: a field the server dropped keeps its zero value in an installed app.
private func swiftDefault(_ type: FieldType) -> String {
  switch type {
  case .value(.string): "\"\""
  case .value(.bool): "false"
  case .value(.int), .value(.int64), .value(.double): "0"
  case .value(.list): "[]"
  case .value(.optional), .time: "nil"
  case .value(.structure): ".init()"
  }
}

func swiftText(
  methods: [Method], pathPrefix: String, schemaFolder: String, structures: [Structure]
) -> String {
  var out = header(schemaFolder: schemaFolder)
  out += """

    import Foundation

    /// The wire types of \(schemaFolder). An app type that needs another shape
    /// converts from these.
    public enum API {

    """
  for structure in structures {
    out += "    public struct \(structure.name): Codable, Hashable, Sendable {\n"
    if structure.fields.isEmpty {
      out += "        public init() {}\n    }\n\n"
      continue
    }
    for field in structure.fields {
      out += "        public var \(escapedName(field)): \(swiftType(field.type))\n"
    }
    out += "\n        public init(\n"
    for (index, field) in structure.fields.enumerated() {
      let comma = index == structure.fields.count - 1 ? "" : ","
      out +=
        "            \(escapedName(field)): \(swiftType(field.type)) = \(swiftDefault(field.type))\(comma)\n"
    }
    out += "        ) {\n"
    for field in structure.fields {
      out += "            self.\(escapedName(field)) = \(escapedName(field))\n"
    }
    out += "        }\n\n        enum CodingKeys: String, CodingKey {\n"
    for field in structure.fields {
      out += "            case \(escapedName(field)) = \"\(field.jsonName)\"\n"
    }
    out += "        }\n    }\n\n"
  }
  out += """
        /// What every method's path starts with, relative to the server's base URL.
        public static let pathPrefix = "\(pathPrefix)"
    }


    """
  for structure in structures where !structure.fields.isEmpty {
    out += coding(of: structure)
  }
  if structures.contains(where: \.hasTime) {
    out += swiftTimeCoding
  }
  out += transport(methods: methods)
  return out
}

/// The struct's init(from:), and for a struct with a time its encode(to:), in an extension outside `enum API`.
private func coding(of structure: Structure) -> String {
  var out = "extension API.\(structure.name) {\n"
  out += "    /// A missing or null key reads as the field's zero value.\n"
  out += "    public init(from decoder: Decoder) throws {\n"
  out += "        let c = try decoder.container(keyedBy: CodingKeys.self)\n        try self.init(\n"
  for (index, field) in structure.fields.enumerated() {
    let comma = index == structure.fields.count - 1 ? "" : ","
    let key = ".\(escapedName(field))"
    out += "            \(escapedName(field)): "
    switch field.type {
    case .time:
      out += "c.time(forKey: \(key))"
    case .value(let value):
      switch value {
      case .optional(let inner):
        out += "c.decodeIfPresent(\(swiftType(inner, structPrefix: "API.")).self, forKey: \(key))"
      case .string, .bool, .int, .int64, .double, .structure, .list:
        let type = swiftType(value, structPrefix: "API.")
        out += "c.decodeIfPresent(\(type).self, forKey: \(key)) ?? \(swiftDefault(field.type))"
      }
    }
    out += comma + "\n"
  }
  out += "        )\n    }\n"
  if structure.hasTime {
    out +=
      "\n    /// Each field as Swift writes it for a type with no time, and each time by encode(time:forKey:).\n"
    out += "    public func encode(to encoder: Encoder) throws {\n"
    out += "        var c = encoder.container(keyedBy: CodingKeys.self)\n"
    for field in structure.fields {
      let key = ".\(escapedName(field))"
      switch field.type {
      // self.: a field may be named c or encoder
      case .time: out += "        try c.encode(time: self.\(escapedName(field)), forKey: \(key))\n"
      case .value(.optional):
        out += "        try c.encodeIfPresent(self.\(escapedName(field)), forKey: \(key))\n"
      case .value(.string), .value(.bool), .value(.int), .value(.int64), .value(.double),
        .value(.structure), .value(.list):
        out += "        try c.encode(self.\(escapedName(field)), forKey: \(key))\n"
      }
    }
    out += "    }\n"
  }
  return out + "}\n\n"
}

/// Reads and writes a time as the number of milliseconds since 1970, whatever date strategy the app's JSONDecoder and
/// JSONEncoder have. Writing rounds: a Date holds seconds as a Double, and the nearest millisecond is the one read.
private let swiftTimeCoding = #"""
  private extension KeyedDecodingContainer {
      /// A time as the server writes it, the milliseconds since 1970; a missing
      /// or null key is no time.
      func time(forKey key: Key) throws -> Date? {
          guard let milliseconds = try decodeIfPresent(Int64.self, forKey: key) else { return nil }
          return Date(timeIntervalSince1970: Double(milliseconds) / 1000)
      }
  }

  private extension KeyedEncodingContainer {
      /// A time to its nearest millisecond; no time writes no key, and a time
      /// that is no number of milliseconds (infinite, not a number) is refused.
      mutating func encode(time: Date?, forKey key: Key) throws {
          guard let time else { return }
          guard let milliseconds = Int64(exactly: (time.timeIntervalSince1970 * 1000).rounded()) else {
              throw EncodingError.invalidValue(time, .init(codingPath: codingPath + [key], debugDescription: "\(time.timeIntervalSince1970) seconds since 1970 is no time the API holds"))
          }
          try encode(milliseconds, forKey: key)
      }
  }


  """#

/// A method's function name as Swift writes it: between backticks when Swift's parser refuses it bare, as it does a
/// reserved word. (A field's name comes from the schema, where the parser already required them.)
private func swiftName(_ name: String) -> String {
  Parser.parse(source: "func \(name)() {}").hasError ? "`\(name)`" : name
}

/// The protocol the app's client conforms to, and one client function per method.
private func transport(methods: [Method]) -> String {
  let hasGet = methods.contains {
    if case .get = $0 { true } else { false }
  }
  var out = """
    /// Sends one call: POST API.pathPrefix + method with the input as JSON\(hasGet ? ", or GET\n/// API.pathPrefix + method with no body" : ""). An error response
    /// throws; the conforming client decides the error type.
    public protocol APITransport: Sendable {
        func post<Input: Encodable & Sendable, Output: Decodable & Sendable>(_ method: String, _ input: Input) async throws -> Output

    """
  if hasGet {
    out += "    func get<Output: Decodable & Sendable>(_ method: String) async throws -> Output\n"
  }
  out += "}\n"
  out += "\nextension APITransport {\n"
  for (index, method) in methods.enumerated() {
    if index > 0 {
      out += "\n"
    }
    let function = swiftName(lowercasingFirst(method.name))
    switch method {
    case .get(let name, let output):
      out += "    public func \(function)() async throws -> API.\(output) {\n"
      out += "        try await get(\"\(name)\")\n    }\n"
    case .post(let name, let input, let output):
      out += "    public func \(function)(_ input: API.\(input)) async throws -> API.\(output) {\n"
      out += "        try await post(\"\(name)\", input)\n    }\n"
    }
  }
  return out + "}\n"
}
