import SwiftParser
import SwiftParserDiagnostics
import SwiftSyntax

struct StructDeclaration {
  let name: String
  let file: String
  let line: Int
  /// Inside another declaration: a struct, a namespace enum, a method's Input.
  var isNested = false
  var inherited: [String] = []
  var properties: [Property] = []
  var codingKeys: [KeyCase]?
  var problems: [Problem] = []
}

/// An enum that inherits something at a file's top level, or a marker anywhere, or holds a struct Input or Output.
struct MethodDeclaration {
  let name: String
  let file: String
  let line: Int
  var isNested = false
  var inherited: [String] = []
  /// Named "<method>.Input" and "<method>.Output".
  var input: StructDeclaration?
  var output: StructDeclaration?
  var problems: [Problem] = []
}

struct Problem {
  let line: Int
  let text: String
}

struct Property {
  let name: String
  let line: Int
  let isEscaped: Bool
  let type: WrittenType?
  let typeText: String
  let attributes: [String]
}

struct KeyCase {
  let name: String
  let jsonName: String?
  let rawText: String
  let line: Int
}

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

struct Declarations {
  var structs: [StructDeclaration] = []
  var methods: [MethodDeclaration] = []
  var extensions: [Extension] = []
}

struct Extension {
  /// The last name of the type it extends, which is how a struct outside the methods is found.
  let name: String
  /// The whole type as written: Scope.Note.
  let written: String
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
    found.structs.append(declaration(of: node, named: node.name.text))
    return .visitChildren
  }

  private func declaration(of node: StructDeclSyntax, named name: String) -> StructDeclaration {
    var declared = StructDeclaration(name: name, file: file, line: line(of: node.structKeyword))
    declared.isNested = !isAtTopLevel(node)
    declared.inherited = inherited(node.inheritanceClause)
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
    return declared
  }

  private func inherited(_ clause: InheritanceClauseSyntax?) -> [String] {
    clause?.inheritedTypes.map(\.type.trimmedDescription) ?? []
  }

  private func isAtTopLevel(_ node: some SyntaxProtocol) -> Bool {
    node.parent?.parent?.parent?.is(SourceFileSyntax.self) == true
  }

  override func visit(_ node: EnumDeclSyntax) -> SyntaxVisitorContinueKind {
    let isAtTopLevel = isAtTopLevel(node)
    let inherited = inherited(node.inheritanceClause)
    let structs = node.memberBlock.members.compactMap { $0.decl.as(StructDeclSyntax.self) }
    let holdsItsTypes = structs.contains { ["Input", "Output"].contains($0.name.text) }
    let isMarked = inherited.contains { Marker(rawValue: $0) != nil }
    guard isMarked || holdsItsTypes || (isAtTopLevel && !inherited.isEmpty) else {
      return .visitChildren
    }
    let name = node.name.text
    var declared = MethodDeclaration(name: name, file: file, line: line(of: node.enumKeyword))
    declared.isNested = !isAtTopLevel
    declared.inherited = inherited
    if node.genericParameterClause != nil {
      declared.problems.append(
        Problem(line: declared.line, text: "\(name) is generic; \(methodRule)"))
    }
    for member in node.memberBlock.members {
      let line = line(of: member)
      guard let held = member.decl.as(StructDeclSyntax.self),
        ["Input", "Output"].contains(held.name.text)
      else {
        let outside =
          member.decl.as(StructDeclSyntax.self).map {
            "; declare \($0.name.text) outside the method"
          } ?? ""
        declared.problems.append(
          Problem(
            line: line,
            text: "\(name) has \(description(of: member.decl)); \(methodRule)\(outside)"))
        continue
      }
      let type = declaration(of: held, named: "\(name).\(held.name.text)")
      let isInput = held.name.text == "Input"
      if (isInput ? declared.input : declared.output) != nil {
        declared.problems.append(
          Problem(line: line, text: "\(name) declares \(held.name.text) twice"))
      } else if isInput {
        declared.input = type
      } else {
        declared.output = type
      }
      walk(held.memberBlock)
    }
    found.methods.append(declared)
    return .skipChildren
  }

  private var methodRule: String {
    "a method is written \(Marker.written(for: "Name")), and holds struct Input and struct Output, nothing else"
  }

  override func visit(_ node: ExtensionDeclSyntax) -> SyntaxVisitorContinueKind {
    let name =
      node.extendedType.trimmedDescription.split(separator: ".").last.map(String.init) ?? ""
    found.extensions.append(
      Extension(
        name: name, written: node.extendedType.trimmedDescription, file: file, line: line(of: node))
    )
    return .visitChildren
  }

  private func line(of node: some SyntaxProtocol) -> Int {
    node.startLocation(converter: lines).line
  }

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

  private func description(of member: DeclSyntax) -> String {
    if member.is(IfConfigDeclSyntax.self) {
      "members under #if"
    } else if let function = member.as(FunctionDeclSyntax.self) {
      "the function \(function.name.text)"
    } else if let held = member.as(StructDeclSyntax.self) {
      "the struct \(held.name.text)"
    } else if member.is(EnumCaseDeclSyntax.self) {
      "a case"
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

  private func plainString(_ expression: ExprSyntax) -> String? {
    guard let literal = expression.as(StringLiteralExprSyntax.self), literal.segments.count == 1,
      let segment = literal.segments.first?.as(StringSegmentSyntax.self),
      !segment.content.text.contains("\\")
    else { return nil }
    return segment.content.text
  }
}
