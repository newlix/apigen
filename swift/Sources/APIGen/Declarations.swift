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
  /// Int and Int64, which the apps read alike.
  case integer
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
    case "Int", "Int64": self = .integer
    case "Double": self = .double
    case "Date": self = .date
    default: self = .named(name)
    }
  }
}

/// What one source declares: every struct at any depth, in the order it declares them, and what the extensions add
/// to a struct by its name.
struct Scan {
  var structs: [Declared] = []
  var extensions: [Declared] = []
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
    read(node.memberBlock.members, into: &declared)
    found.structs.append(declared)
    return .visitChildren
  }

  override func visit(_ node: ExtensionDeclSyntax) -> SyntaxVisitorContinueKind {
    // `extension Scope.Note` adds to Note, as a nested struct is found by its own name
    let name =
      node.extendedType.trimmedDescription.split(separator: ".").last.map(String.init) ?? ""
    var added = Declared(name: name, file: file, line: line(of: node))
    read(node.memberBlock.members, into: &added)
    found.extensions.append(added)
    return .visitChildren
  }

  private func line(of node: some SyntaxProtocol) -> Int {
    node.startLocation(converter: lines).line
  }

  private func read(_ members: MemberBlockItemListSyntax, into declared: inout Declared) {
    for member in members {
      if let variable = member.decl.as(VariableDeclSyntax.self) {
        read(variable, into: &declared)
      } else if let keys = member.decl.as(EnumDeclSyntax.self), keys.name.text == "CodingKeys" {
        let isOfStrings = keys.inheritanceClause?.inheritedTypes.contains {
          $0.type.trimmedDescription == "String"
        }
        if isOfStrings != true {
          declared.problems.append(
            "'s CodingKeys is not an enum of String raw values; write enum CodingKeys: String, CodingKey"
          )
        }
        declared.codingKeys = cases(of: keys)
      } else if let alias = member.decl.as(TypeAliasDeclSyntax.self),
        alias.name.text == "CodingKeys"
      {
        declared.problems.append(
          "names its CodingKeys by a typealias; declare enum CodingKeys: String, CodingKey in the struct"
        )
      } else if member.decl.is(IfConfigDeclSyntax.self) {
        declared.problems.append("has members under #if; the apps read one set of fields")
      } else if let initializer = member.decl.as(InitializerDeclSyntax.self),
        initializer.signature.parameterClause.parameters.first?.firstName.text == "from",
        initializer.signature.parameterClause.parameters.count == 1
      {
        declared.problems.append(
          "writes its own init(from:); the apps read the JSON Swift synthesizes")
      } else if let function = member.decl.as(FunctionDeclSyntax.self),
        function.name.text == "encode",
        function.signature.parameterClause.parameters.first?.firstName.text == "to"
      {
        declared.problems.append(
          "writes its own encode(to:); the apps read the JSON Swift synthesizes")
      }
    }
  }

  private func read(_ variable: VariableDeclSyntax, into declared: inout Declared) {
    if variable.modifiers.contains(where: { $0.name.tokenKind == .keyword(.static) }) {
      return
    }
    let attributes = variable.attributes.map(\.trimmedDescription)
    for binding in variable.bindings where !isComputed(binding.accessorBlock) {
      let name = binding.pattern.trimmedDescription.filter { $0 != "`" }
      if variable.modifiers.contains(where: { $0.name.tokenKind == .keyword(.lazy) }) {
        declared.problems.append(
          "has the lazy property \(name), which Swift leaves out of the JSON; make it a plain var")
      }
      let type = binding.typeAnnotation?.type
      declared.properties.append(
        Property(
          name: name, type: type.map(Written.init), typeText: type?.trimmedDescription ?? "",
          attributes: attributes))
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
