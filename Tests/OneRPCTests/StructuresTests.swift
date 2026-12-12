import Testing

@testable import OneRPC

private let file = "Schema/A.swift"

/// The structs of source that a method holding A reaches, in the order they are found.
private func structures(in source: String) throws(Refusal) -> [Structure] {
  let probe =
    "enum Probe: SignedOut { struct Input { var a: A }; struct Output {} }\nstruct ProbeError: Error { var code: String }"
  return try schema(
    sources: [(file, source), ("Schema/Probe.swift", probe)], notUTF8: [], schemaFolder: "Schema/"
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
      throws: Refusal([
        Fault(
          "A holds A with no list between, and a Swift struct cannot hold itself; hold it in a list",
          file: file, line: 1)
      ])
    ) {
      _ = try structures(in: source)
    }
  }

  @Test func aCycleIsNamedWithoutTheStructsThatLeadToIt() {
    let source = "struct X { var a: A? }\nstruct A { var all: [X]; var next: A? }"
    #expect(
      throws: Refusal([
        Fault(
          "A holds A with no list between, and a Swift struct cannot hold itself; hold it in a list",
          file: file, line: 2)
      ])
    ) {
      _ = try structures(in: source)
    }
  }

  @Test func everyFaultOfAStructIsRefusedByItsLine() {
    let source = "struct A {\n  var a: Int = 1\n  func f() {}\n}"
    #expect(
      throws: Refusal([
        Fault(
          "A has the function f; a schema struct holds fields (var name: Type) and a CodingKeys enum, nothing else; take it out",
          file: file, line: 3),
        Fault(
          "A.a has an initial value; take it out: a missing key reads as the type's zero value",
          file: file, line: 2),
      ])
    ) {
      _ = try structures(in: source)
    }
  }

  @Test func faultsAreToldByTheirFilesPathThenTheirLineAsANumberThenAsTheyWereFound() {
    let faults = [
      Fault("of the schema"), Fault("b", file: "B.swift", line: 2),
      Fault("ten", file: "A.swift", line: 10), Fault("nine", file: "A.swift", line: 9),
      Fault("ten again", file: "A.swift", line: 10),
    ]
    #expect(
      Refusal(faults).description
        == "OneRPC: A.swift:9: nine\nOneRPC: A.swift:10: ten\nOneRPC: A.swift:10: ten again\nOneRPC: B.swift:2: b\nOneRPC: of the schema"
    )
  }

  @Test func everyOtherDeclarationOfANameIsNamedInItsRefusal() {
    let source = "struct A {}\nstruct A {}\nstruct A {}"
    #expect(
      throws: Refusal([
        Fault(
          "the schema struct A is declared here and at \(file):2 and at \(file):3; take one out",
          file: file, line: 1)
      ])
    ) {
      _ = try structures(in: source)
    }
  }

  @Test func aJSONNameWithAQuoteIsRefused() {
    let source =
      "struct A {\n  var a: String\n  enum CodingKeys: String, CodingKey { case a = #\"a\"b\"# }\n}"
    #expect(
      throws: Refusal([
        Fault(
          "A.a's JSON name \"a\"b\" is empty or holds a quote or a dollar sign; write a name that is not empty and holds neither",
          file: file, line: 3)
      ])
    ) {
      _ = try structures(in: source)
    }
  }
}
