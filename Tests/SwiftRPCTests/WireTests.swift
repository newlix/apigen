import Foundation
import SwiftParser
import SwiftSyntax
import Testing

@testable import SwiftRPC

/// Every type name under a syntax node that is written with nothing before it: `Decoder`, the `Foundation` of
/// `Foundation.Date`, the `CodingKeys` of `CodingKeys.self`. A name in an expression counts when it begins with a
/// capital letter.
private final class UnqualifiedTypeNames: SyntaxVisitor {
  var found: Set<String> = []

  override func visit(_ node: IdentifierTypeSyntax) -> SyntaxVisitorContinueKind {
    found.insert(node.name.text)
    return .visitChildren
  }

  override func visit(_ node: DeclReferenceExprSyntax) -> SyntaxVisitorContinueKind {
    let isMember = node.parent?.as(MemberAccessExprSyntax.self)?.declName.id == node.id
    if !isMember, node.baseName.text.first?.isUppercase == true {
      found.insert(node.baseName.text)
    }
    return .visitChildren
  }
}

/// The names of the generated Swift file that a struct of the API could take. The structs are declared inside
/// `enum API`, so these are: what the file declares at top level and the modules it imports; and every type name
/// written unqualified inside `enum API` and inside the extensions of its structs, where a struct of that name
/// would be found first. The other top-level extensions (of APITransport, of Foundation's containers) are not
/// read: no struct of `enum API` is in scope there. Unread is each top-level declaration of a kind not read here.
private func swiftNames(in text: String) -> (names: Set<String>, unread: [String]) {
  var names: Set<String> = []
  var unread: [String] = []
  func addUnqualified(under node: some SyntaxProtocol) {
    let visitor = UnqualifiedTypeNames(viewMode: .sourceAccurate)
    visitor.walk(node)
    names.formUnion(visitor.found)
  }
  for statement in Parser.parse(source: text).statements {
    let item = statement.item
    if let imported = item.as(ImportDeclSyntax.self) {
      names.insert(imported.path.trimmedDescription)
    } else if let declared = item.as(EnumDeclSyntax.self) {
      names.insert(declared.name.text)
      addUnqualified(under: declared)
    } else if let declared = item.as(ProtocolDeclSyntax.self) {
      names.insert(declared.name.text)
    } else if let added = item.as(ExtensionDeclSyntax.self) {
      if added.extendedType.trimmedDescription.hasPrefix("API.") {
        addUnqualified(under: added)
      }
    } else {
      unread.append(String(item.trimmedDescription.prefix(60)))
    }
  }
  return (names, unread)
}

/// The names of the generated Kotlin file that a struct of the API could take, the structs being classes of the
/// file's own package: every name that begins with a capital letter and is written with nothing before it (what
/// the file declares, the types it uses), and the last name of each import that begins with one. Comments, texts
/// and a function's own type parameters are left out. A name that begins with a small letter (a function or a
/// property: emptyList, require, jsonPrimitive) is not read.
private func kotlinNames(in text: String) -> Set<String> {
  let code = text.replacing(/\/\*(.|\n)*?\*\//, with: "").replacing(/\/\/.*/, with: "")
    .replacing(/"[^"\n]*"/, with: "\"\"")
  var names: Set<String> = []
  var typeParameters: Set<String> = []
  for line in code.split(separator: "\n") {
    if line.hasPrefix("import ") {
      if let last = line.split(separator: ".").last, last.first?.isUppercase == true {
        names.insert(String(last))
      }
      continue
    }
    for declared in line.matches(of: /fun <([^>]*)>/) {
      typeParameters.formUnion(
        declared.1.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) })
    }
    for name in line.matches(of: /(^|[^.A-Za-z0-9_`])([A-Z][A-Za-z0-9_]*)/) {
      names.insert(String(name.2))
    }
  }
  return names.subtracting(typeParameters)
}

struct WireTests {
  /// A struct of the API takes no name the generated files use for a type of their own: every such name of the
  /// integration schema's two files, which hold every part the writers have (a time, a struct with no fields, a
  /// method), is in takenNames, so a name a template takes on later fails here until it is refused too.
  @Test func theNamesAStructCannotTakeAreTheGeneratedFilesOwn() throws {
    let config = integrationKotlin()
    let written = try generate(config, root: root)
    let swift = try #require(written[config.swiftFile])
    let kotlinFile = try #require(config.kotlin).file
    let kotlin = try #require(written[kotlinFile])
    let structures = try structures(
      named: (config.methods.flatMap(\.typeNames) + config.otherTypes).map {
        NamedType(name: $0, namedBy: "the integration schema")
      },
      sources: try schema(), schemaFolder: config.schemaFolder)
    let hasTime = structures.contains(where: \.hasTime)
    let hasEmptyStruct = structures.contains(where: \.fields.isEmpty)
    #expect(hasTime, "no struct of the integration schema has a time")
    #expect(hasEmptyStruct, "no struct of the integration schema has no fields")
    // a field named with a capital letter reads as a type where the files use it
    let schemaNames = Set(structures.map(\.name) + structures.flatMap(\.fields).map(\.name))
    let (swiftNames, unread) = swiftNames(in: swift)
    #expect(
      unread == [],
      "the Swift file has these at top level, kinds of declaration swiftNames does not read: read their names there"
    )
    let used = swiftNames.union(kotlinNames(in: kotlin)).subtracting(schemaNames)
    #expect(
      used.subtracting(takenNames).sorted() == [],
      "the generated files use these names, and a struct of the API may take them: add each to takenNames in Wire.swift"
    )
    // What takenNames holds that neither file writes unqualified: Date, which a field's type is read as and the
    // Swift file writes Foundation.Date; Protocol and Type, since API.Protocol and API.Type are Swift's own
    // syntax. Any other name here is one no template uses now: take it out of takenNames.
    #expect(takenNames.subtracting(used).sorted() == ["Date", "Protocol", "Type"])
  }
}
