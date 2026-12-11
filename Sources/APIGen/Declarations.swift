import SwiftParser
import SwiftSyntax

/// A struct as its source declares it, before any of it is judged.
struct Declared {
  let name: String
  let file: String
  let line: Int
  var properties: [Property] = []
  /// The cases of its CodingKeys, nil when it declares none: then each property's name is its JSON name.
  var codingKeys: [KeyCase]?
  /// What its declaration or an extension of it holds that makes its JSON other than its stored properties', each
  /// the rest of a refusal after the struct's name.
  var problems: [String] = []
}

/// A stored instance property.
struct Property {
  let name: String
  /// Whether the source writes the name between backticks, as a Swift keyword must be.
  let isEscaped: Bool
  /// nil when no type is written after the property's own name (`var count = 0`, the `a` of `var a, b: Int`).
  let type: Written?
  /// What it is written as, for a refusal's words.
  let typeText: String
  let attributes: [String]
}

/// One case of a struct's CodingKeys.
struct KeyCase {
  let name: String
  /// nil when the case's raw value is not one plain string.
  let jsonName: String?
}

/// A property's type as it is written. Syntax names no declaration, so a name is only a name until the structs of
/// every source are known.
indirect enum Written: Equatable {
  case string
  case bool
  case int
  case int64
  case double
  case date
  case named(String)
  case list(Written)
  case optional(Written)
  /// Any other spelling.
  case other

  init(_ type: TypeSyntax) {
    if let optional = type.as(OptionalTypeSyntax.self) {
      self = .optional(Written(optional.wrappedType))
    } else if let array = type.as(ArrayTypeSyntax.self) {
      self = .list(Written(array.element))
    } else if let identifier = type.as(IdentifierTypeSyntax.self),
      identifier.genericArgumentClause == nil
    {
      self = Written(name: identifier.name.text)
    } else if type.trimmedDescription == "Foundation.Date" {
      self = .date
    } else {
      self = .other
    }
  }

  private init(name: String) {
    switch name {
    case "String": self = .string
    case "Bool": self = .bool
    case "Int": self = .int
    case "Int64": self = .int64
    case "Double": self = .double
    case "Date": self = .date
    default: self = .named(name)
    }
  }
}

/// What one source declares: every struct at any depth, in the order it declares them, and where it extends a type,
/// by the type's name.
struct Scan {
  var structs: [Declared] = []
  var extensions: [Extension] = []
}

struct Extension {
  let name: String
  let file: String
  let line: Int
}

/// nil when the source does not parse as Swift.
func scan(_ source: String, file: String) -> Scan? {
  let tree = Parser.parse(source: source)
  if tree.hasError {
    return nil
  }
  let collector = Collector(file: file, tree: tree)
  collector.walk(tree)
  return collector.found
}

private final class Collector: SyntaxVisitor {
  let file: String
  let lines: SourceLocationConverter
  var found = Scan()

  init(file: String, tree: SourceFileSyntax) {
    self.file = file
    lines = SourceLocationConverter(fileName: file, tree: tree)
    super.init(viewMode: .sourceAccurate)
  }

  override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind {
    var declared = Declared(name: node.name.text, file: file, line: line(of: node))
    if node.genericParameterClause != nil {
      declared.problems.append("is generic; the apps read a struct whose every field has one type")
    }
    for member in node.memberBlock.members {
      read(member.decl, into: &declared)
    }
    found.structs.append(declared)
    return .visitChildren
  }

  override func visit(_ node: ExtensionDeclSyntax) -> SyntaxVisitorContinueKind {
    // `extension Scope.Note` extends Note, as a nested struct is found by its own name
    let name =
      node.extendedType.trimmedDescription.split(separator: ".").last.map(String.init) ?? ""
    found.extensions.append(Extension(name: name, file: file, line: line(of: node)))
    return .visitChildren
  }

  private func line(of node: some SyntaxProtocol) -> Int {
    node.startLocation(converter: lines).line
  }

  /// A schema struct holds stored properties, a CodingKeys enum and nested structs; any other member is a problem,
  /// as nothing compiles the schema and the generated type would not have it.
  private func read(_ member: DeclSyntax, into declared: inout Declared) {
    if let variable = member.as(VariableDeclSyntax.self) {
      read(variable, into: &declared)
    } else if let keys = member.as(EnumDeclSyntax.self), keys.name.text == "CodingKeys" {
      let isOfStrings = keys.inheritanceClause?.inheritedTypes.contains {
        $0.type.trimmedDescription == "String"
      }
      if isOfStrings != true {
        declared.problems.append(
          "'s CodingKeys is not an enum of String raw values; write enum CodingKeys: String, CodingKey"
        )
      }
      declared.codingKeys = cases(of: keys)
    } else if let alias = member.as(TypeAliasDeclSyntax.self), alias.name.text == "CodingKeys" {
      declared.problems.append(
        "names its CodingKeys by a typealias; declare enum CodingKeys: String, CodingKey in the struct"
      )
    } else if !member.is(StructDeclSyntax.self) {
      let what: String =
        if member.is(IfConfigDeclSyntax.self) {
          "members under #if"
        } else if let function = member.as(FunctionDeclSyntax.self) {
          "the function \(function.name.text)"
        } else if member.is(InitializerDeclSyntax.self) {
          "an init"
        } else {
          "the member `\(member.trimmedDescription.prefix { $0 != "{" && $0 != "\n" }.trimmingCharacters(in: .whitespaces))`"
        }
      declared.problems.append("has \(what); \(holds)")
    }
  }

  private let holds =
    "a schema struct holds stored properties, a CodingKeys enum and nested structs, nothing else"

  private func read(_ variable: VariableDeclSyntax, into declared: inout Declared) {
    let attributes = variable.attributes.map(\.trimmedDescription)
    for binding in variable.bindings {
      let written = binding.pattern.trimmedDescription
      let name = written.filter { $0 != "`" }
      if variable.modifiers.contains(where: { $0.name.tokenKind == .keyword(.static) }) {
        declared.problems.append("has the static property \(name); \(holds)")
      } else if isComputed(binding.accessorBlock) {
        declared.problems.append("has the computed property \(name); \(holds)")
      } else if variable.modifiers.contains(where: { $0.name.tokenKind == .keyword(.lazy) }) {
        declared.problems.append("has the lazy property \(name); \(holds)")
      } else if binding.initializer != nil {
        declared.problems.append(
          "gives \(name) an initial value; a missing key reads as the type's zero value, so the schema writes none"
        )
      }
      let type = binding.typeAnnotation?.type
      declared.properties.append(
        Property(
          name: name, isEscaped: written.hasPrefix("`"), type: type.map(Written.init),
          typeText: type?.trimmedDescription ?? "", attributes: attributes))
    }
  }

  /// A getter makes a property computed; willSet and didSet alone leave it stored.
  private func isComputed(_ block: AccessorBlockSyntax?) -> Bool {
    switch block?.accessors {
    case nil: false
    case .getter: true
    case .accessors(let accessors):
      accessors.contains {
        $0.accessorSpecifier.tokenKind != .keyword(.willSet)
          && $0.accessorSpecifier.tokenKind != .keyword(.didSet)
      }
    }
  }

  private func cases(of keys: EnumDeclSyntax) -> [KeyCase] {
    var cases: [KeyCase] = []
    for member in keys.memberBlock.members {
      guard let declaration = member.decl.as(EnumCaseDeclSyntax.self) else { continue }
      for element in declaration.elements {
        let name = element.name.text.filter { $0 != "`" }
        if let raw = element.rawValue?.value {
          cases.append(KeyCase(name: name, jsonName: plainString(raw)))
        } else {
          cases.append(KeyCase(name: name, jsonName: name))
        }
      }
    }
    return cases
  }

  /// The text of a string literal of one segment with no interpolation and no escape, else nil.
  private func plainString(_ expression: ExprSyntax) -> String? {
    guard let literal = expression.as(StringLiteralExprSyntax.self), literal.segments.count == 1,
      let segment = literal.segments.first?.as(StringSegmentSyntax.self),
      !segment.content.text.contains("\\")
    else { return nil }
    return segment.content.text
  }
}
