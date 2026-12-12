import Foundation
import SwiftParser
import SwiftSyntax
import Testing

@testable import OneRPC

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
      // the other enums are not read: no struct of `enum API` is in scope there
      if declared.name.text == "API" {
        addUnqualified(under: declared)
      }
    } else if let declared = item.as(StructDeclSyntax.self) {
      names.insert(declared.name.text)
    } else if let declared = item.as(ProtocolDeclSyntax.self) {
      names.insert(declared.name.text)
    } else if let added = item.as(ExtensionDeclSyntax.self) {
      // the other extensions are not read: no struct of `enum API` is in scope there
      if added.extendedType.trimmedDescription.hasPrefix("API.") {
        addUnqualified(under: added)
      }
    } else {
      unread.append(String(item.trimmedDescription.prefix(60)))
    }
  }
  return (names, unread)
}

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
  @Test func theNamesAStructCannotTakeAreTheGeneratedFilesOwn() throws {
    let config = integration()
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
    let schemaNames = Set(structures.map(\.name))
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
    // Date is what a field's type is read as, and API.Protocol and API.Type are Swift's own syntax; any other name
    // here is one no template uses: take it out of takenNames.
    #expect(takenNames.subtracting(used).sorted() == ["Date", "Protocol", "Type"])
  }
}
