import Testing

@testable import OneRPC

private let file = "Schema/A.swift"

/// The structs of source that a method holding A reaches, in the order they are found.
private func structures(in source: String) throws(Refusal) -> [Structure] {
  let probe =
    "enum Probe: SignedOut { struct Input { var a: A }; struct Output {} }\nstruct ProbeError: Error { var code: String }"
  return try schema(
    sources: [(file, source), ("Schema/Probe.swift", probe)], schemaFolder: "Schema/"
  ).shared.filter { $0.name != "ProbeError" }
}

struct StructuresTests {
  @Test func aStructHeldOnlyInAListIsFoundBeforeItsHolder() throws {
    let found = try structures(
      in: "struct A { var kids: [B]; var rows: [[C]?] }\nstruct B {}\nstruct C {}")
    #expect(found.map(\.name) == ["B", "C", "A"])
  }

  @Test func aStructReachedTwiceIsFoundOnce() throws {
    let found = try structures(
      in: "struct A { var b: B; var c: C }\nstruct B { var c: C }\nstruct C {}")
    #expect(found.map(\.name) == ["C", "B", "A"])
  }

  @Test func aStructThatHoldsItselfThroughALaterFieldIsRefused() {
    let source = "struct A { var b: B; var next: A? }\nstruct B {}"
    #expect(
      throws: Refusal(
        "A holds A with no list between, and a Swift struct cannot hold itself; hold it in a list",
        file: file, line: 1)
    ) {
      _ = try structures(in: source)
    }
  }

  @Test func aCycleIsNamedWithoutTheStructsThatLeadToIt() {
    let source = "struct X { var a: A? }\nstruct A { var all: [X]; var next: A? }"
    #expect(
      throws: Refusal(
        "A holds A with no list between, and a Swift struct cannot hold itself; hold it in a list",
        file: file, line: 2)
    ) {
      _ = try structures(in: source)
    }
  }

  @Test func ofAStructsProblemsTheFirstInItsSourceIsRefused() {
    let source = "struct A {\n  var a: Int = 1\n  func f() {}\n}"
    #expect(
      throws: Refusal(
        "A.a has an initial value; a missing key reads as the type's zero value, so the schema writes none",
        file: file, line: 2)
    ) {
      _ = try structures(in: source)
    }
  }

  @Test func ofTwoExtensionsOfAStructTheFirstIsNamed() {
    let source = "struct A {}\nextension A {}\nextension A {}"
    #expect(
      throws: Refusal(
        "A is extended; a schema struct is declared in one place, its CodingKeys inside it",
        file: file, line: 2)
    ) {
      _ = try structures(in: source)
    }
  }

  @Test func everyOtherDeclarationOfANameIsNamedInItsRefusal() {
    let source = "struct A {}\nstruct A {}\nstruct A {}"
    #expect(
      throws: Refusal(
        "A is declared here and at \(file):2 and at \(file):3; the apps name each type once",
        file: file, line: 1)
    ) {
      _ = try structures(in: source)
    }
  }

  @Test func aJSONNameWithAQuoteIsRefused() {
    let source =
      "struct A {\n  var a: String\n  enum CodingKeys: String, CodingKey { case a = #\"a\"b\"# }\n}"
    #expect(
      throws: Refusal(
        "A.a's JSON name \"a\"b\" is empty or holds a quote or a dollar sign, which the generated files cannot write as it is",
        file: file, line: 3)
    ) {
      _ = try structures(in: source)
    }
  }
}
