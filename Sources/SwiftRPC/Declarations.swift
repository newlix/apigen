import SwiftParser
import SwiftParserDiagnostics
import SwiftSyntax

/// A struct as its source declares it, before any of it is judged.
struct StructDeclaration {
  let name: String
  let file: String
  let line: Int
  var properties: [Property] = []
  /// The cases of its CodingKeys, nil when it declares none: then each property's name is its JSON name.
  var codingKeys: [KeyCase]?
  /// What its declaration holds that makes its JSON other than its `var` properties'.
  var problems: [Problem] = []
}

struct Problem {
  let line: Int
  let text: String
}

/// A property a struct declares, whatever it is written with.
struct Property {
  let name: String
  let line: Int
  /// Whether the source writes the name between backticks, as a Swift keyword must be.
  let isEscaped: Bool
  /// nil when no type is written after the property's own name (`var count = 0`, the `a` of `var a, b: Int`).
  let type: WrittenType?
  /// What it is written as, for a refusal's words.
  let typeText: String
  let attributes: [String]
}

/// One case of a struct's CodingKeys.
struct KeyCase {
  let name: String
  /// nil when the case's raw value is not one plain string.
  let jsonName: String?
  /// The raw value as the source writes it, for a refusal's words.
  let rawText: String
  let line: Int
}

/// A property's type as it is written. Syntax names no declaration, so a name is only a name until the structs of
/// every source are known.
indirect enum WrittenType: Equatable {
  case string
  case bool
  case int
  case int64
  case double
  case date
  case named(String)
  case list(WrittenType)
  case optional(WrittenType)
  /// Any other spelling.
  case other

  init(_ type: TypeSyntax) {
    if let optional = type.as(OptionalTypeSyntax.self) {
      self = .optional(WrittenType(optional.wrappedType))
    } else if let array = type.as(ArrayTypeSyntax.self) {
      self = .list(WrittenType(array.element))
    } else if let identifier = type.as(IdentifierTypeSyntax.self),
      identifier.genericArgumentClause == nil
    {
      self = WrittenType(name: identifier.name.text)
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
struct Declarations {
  var structs: [StructDeclaration] = []
  var extensions: [Extension] = []
}

struct Extension {
  let name: String
  let file: String
  let line: Int
}

func declarations(in source: String, file: String) throws(Refusal) -> Declarations {
  let tree = Parser.parse(source: source)
  let collector = Collector(file: file, tree: tree)
  if let first = ParseDiagnosticsGenerator.diagnostics(for: tree).first {
    let place = first.location(converter: collector.lines)
    throw Refusal("\(file):\(place.line):\(place.column): \(first.message)")
  }
  collector.walk(tree)
  return collector.found
}

private final class Collector: SyntaxVisitor {
  let file: String
  let lines: SourceLocationConverter
  var found = Declarations()

  init(file: String, tree: SourceFileSyntax) {
    self.file = file
    lines = SourceLocationConverter(fileName: file, tree: tree)
    super.init(viewMode: .sourceAccurate)
  }

  override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind {
    var declared = StructDeclaration(
      name: node.name.text, file: file, line: line(of: node.structKeyword))
    if node.genericParameterClause != nil {
      declared.problems.append(
        Problem(
          line: declared.line,
          text: "\(declared.name) is generic; the apps read a struct whose every field has one type"
        ))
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

  /// A schema struct holds `var` properties, a CodingKeys enum and nested structs; any other member is a problem,
  /// as nothing compiles the schema and the generated type would not have it.
  private func read(_ member: DeclSyntax, into declared: inout StructDeclaration) {
    let name = declared.name
    func problem(_ text: String) {
      declared.problems.append(Problem(line: line(of: member), text: text))
    }
    if let variable = member.as(VariableDeclSyntax.self) {
      read(variable, into: &declared)
    } else if let keys = member.as(EnumDeclSyntax.self), keys.name.text == "CodingKeys" {
      let isOfStrings = keys.inheritanceClause?.inheritedTypes.contains {
        $0.type.trimmedDescription == "String"
      }
      if isOfStrings != true {
        problem(
          "\(name)'s CodingKeys is not an enum of String raw values; write enum CodingKeys: String, CodingKey"
        )
      }
      if declared.codingKeys != nil {
        problem("\(name) declares CodingKeys twice")
      } else {
        declared.codingKeys = cases(of: keys, into: &declared)
      }
    } else if let alias = member.as(TypeAliasDeclSyntax.self), alias.name.text == "CodingKeys" {
      problem(
        "\(name) names its CodingKeys by a typealias; declare enum CodingKeys: String, CodingKey in the struct"
      )
    } else if !member.is(StructDeclSyntax.self) {
      problem("\(name) has \(description(of: member)); \(memberRule)")
    }
  }

  /// A member that is no field, in a refusal's words.
  private func description(of member: DeclSyntax) -> String {
    if member.is(IfConfigDeclSyntax.self) {
      "members under #if"
    } else if let function = member.as(FunctionDeclSyntax.self) {
      "the function \(function.name.text)"
    } else if member.is(InitializerDeclSyntax.self) {
      "an init"
    } else {
      "the member `\(member.trimmedDescription.prefix { $0 != "{" && $0 != "\n" }.trimmingCharacters(in: .whitespaces))`"
    }
  }

  private let memberRule =
    "a schema struct holds fields (var name: Type), a CodingKeys enum and nested structs, nothing else"

  private func read(_ variable: VariableDeclSyntax, into declared: inout StructDeclaration) {
    let attributes = variable.attributes.map(\.trimmedDescription)
    let modifiers = variable.modifiers.map(\.trimmedDescription)
    for binding in variable.bindings {
      let line = line(of: binding)
      let written = binding.pattern.trimmedDescription
      let name = written.filter { $0 != "`" }
      let field = "\(declared.name).\(name)"
      var problem: String?
      if modifiers.contains("static") {
        problem = "\(declared.name) has the static property \(name); \(memberRule)"
      } else if let accessors = binding.accessorBlock?.accessors {
        problem =
          isObservers(accessors)
          ? "\(field) has an observer, which the generated type would not have; write var \(name): Type alone"
          : "\(declared.name) has the computed property \(name); \(memberRule)"
      } else if let modifier = modifiers.first {
        problem =
          "\(field) is written with \(modifier); a field is written var \(name): Type, and the generated type makes it public"
      } else if variable.bindingSpecifier.tokenKind != .keyword(.var) {
        problem =
          "\(field) is written with \(variable.bindingSpecifier.text); a field is written var \(name): Type"
      } else if binding.initializer != nil {
        problem =
          "\(field) has an initial value; a missing key reads as the type's zero value, so the schema writes none"
      }
      if let problem {
        declared.problems.append(Problem(line: line, text: problem))
      }
      let type = binding.typeAnnotation?.type
      declared.properties.append(
        Property(
          name: name, line: line, isEscaped: written.hasPrefix("`"),
          type: type.map(WrittenType.init),
          typeText: type?.trimmedDescription ?? "", attributes: attributes))
    }
  }

  /// willSet and didSet alone leave a property stored; a getter makes it computed.
  private func isObservers(_ accessors: AccessorBlockSyntax.Accessors) -> Bool {
    switch accessors {
    case .getter: false
    case .accessors(let accessors):
      accessors.allSatisfy {
        $0.accessorSpecifier.tokenKind == .keyword(.willSet)
          || $0.accessorSpecifier.tokenKind == .keyword(.didSet)
      }
    }
  }

  /// The cases of a CodingKeys enum. Anything else it holds is a problem of the struct, as its JSON names would
  /// not be what its cases say.
  private func cases(of keys: EnumDeclSyntax, into declared: inout StructDeclaration) -> [KeyCase] {
    let enumName = "\(declared.name)'s CodingKeys"
    var cases: [KeyCase] = []
    for member in keys.memberBlock.members {
      guard let declaration = member.decl.as(EnumCaseDeclSyntax.self) else {
        declared.problems.append(
          Problem(
            line: line(of: member),
            text: "\(enumName) has \(description(of: member.decl)); \(keysRule)"))
        continue
      }
      for element in declaration.elements {
        let name = element.name.text.filter { $0 != "`" }
        func problem(_ text: String) {
          declared.problems.append(Problem(line: line(of: element), text: text))
        }
        if element.parameterClause != nil {
          problem("\(enumName) has the case \(name) with an associated value; \(keysRule)")
        }
        if cases.contains(where: { $0.name == name }) {
          problem("\(enumName) declares \(name) twice")
        }
        if let raw = element.rawValue?.value {
          cases.append(
            KeyCase(
              name: name, jsonName: plainString(raw), rawText: raw.trimmedDescription,
              line: line(of: element)))
        } else {
          cases.append(KeyCase(name: name, jsonName: name, rawText: "", line: line(of: element)))
        }
      }
    }
    return cases
  }

  private let keysRule =
    "a CodingKeys enum holds cases alone, each written case name or case name = \"json_name\""

  /// The text of a string literal of one segment with no interpolation and no escape, else nil.
  private func plainString(_ expression: ExprSyntax) -> String? {
    guard let literal = expression.as(StringLiteralExprSyntax.self), literal.segments.count == 1,
      let segment = literal.segments.first?.as(StringSegmentSyntax.self),
      !segment.content.text.contains("\\")
    else { return nil }
    return segment.content.text
  }
}
