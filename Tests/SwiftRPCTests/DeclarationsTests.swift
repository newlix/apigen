import Testing

@testable import SwiftRPC

struct DeclarationsTests {
  @Test func aStructDeclaredInsideAStructIsFoundAfterItAndIsNoProblemOfIt() throws {
    let source = "struct Outer {\n  var inner: Inner\n  struct Inner { var count: Int }\n}"
    let found = try declarations(in: source, file: "A.swift").structs
    #expect(found.map(\.name) == ["Outer", "Inner"])
    #expect(found.map(\.line) == [1, 3])
    #expect(found.flatMap(\.problems).map(\.text) == [])
  }

  @Test func anExtensionOfANestedTypeIsNamedByTheTypesOwnName() throws {
    let found = try declarations(in: "\nextension Scope.Note {}", file: "A.swift").extensions
    #expect(found.map(\.name) == ["Note"])
    #expect(found.map(\.line) == [2])
  }

  @Test func aStructDeclaredInsideAnExtensionIsFound() throws {
    let found = try declarations(in: "extension Scope { struct Note {} }", file: "A.swift")
    #expect(found.structs.map(\.name) == ["Note"])
  }

  /// Nothing compiles the schema, so a getter beside an observer can arrive: the getter decides.
  @Test func aPropertyWithAGetterIsComputedWhateverObserverStandsBesideIt() throws {
    let source = "struct A { var a: Int { get { 1 } didSet {} } }"
    let declared = try #require(try declarations(in: source, file: "A.swift").structs.first)
    #expect(
      declared.problems.map(\.text) == [
        "A has the computed property a; a schema struct holds fields (var name: Type), a CodingKeys enum and nested structs, nothing else"
      ])
  }

  @Test func aCodingKeysCaseBetweenBackticksIsNamedWithoutThem() throws {
    let source =
      "struct A {\n  var `default`: String\n  enum CodingKeys: String, CodingKey { case `default` = \"d\" }\n}"
    let declared = try #require(try declarations(in: source, file: "A.swift").structs.first)
    #expect(declared.properties.map(\.name) == ["default"])
    #expect(declared.codingKeys?.map(\.name) == ["default"])
    #expect(declared.codingKeys?.map(\.jsonName) == ["d"])
  }
}
