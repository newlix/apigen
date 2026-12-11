import Foundation
import Testing

@testable import SwiftRPC

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
  .deletingLastPathComponent()
  .deletingLastPathComponent()

private let schemaFolder = "Tests/SwiftRPCTests/Fixtures/"
private let kotlinPackage = "app.api"

/// The module's own schema for the Kotlin project, every method a POST.
func integrationKotlin() -> Config {
  Config(
    methods: [
      .post(name: "PutNote", input: "PutNoteInput", output: "PutNoteOutput"),
      .post(name: "ListShelves", input: "ListShelvesInput", output: "ListShelvesOutput"),
    ],
    otherTypes: ["Extra", "ErrorBody"], pathPrefix: "v1/", schemaFolder: schemaFolder,
    swiftFile: "integration/swift/Sources/App/API.generated.swift",
    kotlin: Kotlin(
      file: "integration/kotlin/src/main/kotlin/app/api/Api.generated.kt", package: kotlinPackage))
}

/// The same for the Swift project, with a get method, which Kotlin has none of.
private func integrationSwift() -> Config {
  var config = integrationKotlin()
  config.methods[1] = .get(name: "ListShelves", output: "ListShelvesOutput")
  // the fixture samples every type of the Kotlin project, and a get names no input
  config.otherTypes.append("ListShelvesInput")
  config.kotlin = nil
  return config
}

extension Method {
  var typeNames: [String] {
    switch self {
    case .post(_, let input, let output): [input, output]
    case .get(_, let output): [output]
    }
  }
}

func schema() throws -> [(file: String, text: String)] {
  let file = schemaFolder + "Wire.swift"
  return [(file, try String(contentsOf: root.appending(path: file), encoding: .utf8))]
}

private func structures(roots: [String], with probe: String? = nil) throws -> [Structure] {
  var sources = try schema()
  if let probe {
    sources.append((schemaFolder + "Probe.swift", probe))
  }
  return try structures(
    named: roots.map { NamedType(name: $0, namedBy: "a probe") }, sources: sources,
    schemaFolder: schemaFolder)
}

private func fixture() throws -> WireFixture {
  let config = integrationKotlin()
  return WireFixture(
    structures: try structures(
      roots: config.methods.flatMap(\.typeNames) + config.otherTypes
    ))
}

/// A value two fields share, or an empty list, in one sample. A number is told by its text, as a lossy reader would
/// not tell it: 2^53+3 and 2^53+5 are one Double.
private func faults(of value: JSON, path: String, seen: inout [String: String]) -> [String] {
  switch value {
  case .bool: return []
  case .string, .integer, .double:
    defer { seen[value.compact] = path }
    return seen[value.compact].map { ["\(path) has the value of \($0), \(value.compact)"] } ?? []
  case .list(let items):
    var found = items.isEmpty ? ["\(path) is an empty list"] : []
    for (index, item) in items.enumerated() {
      found += faults(of: item, path: "\(path)[\(index)]", seen: &seen)
    }
    return found
  case .object(let fields):
    var found: [String] = []
    for (key, item) in fields.sorted(by: { $0.key < $1.key }) {
      found += faults(of: item, path: "\(path).\(key)", seen: &seen)
    }
    return found
  }
}

/// The shape a fixture must hold for a field type: its wrappers and leaf, a struct with no fields apart (Kotlin's
/// data object), and past one wrapper its wrappers alone, since the generators decide by a field's outermost wrapper
/// and recurse below it.
private func shape(of type: FieldType, empty: Set<String>) throws -> String {
  var wrappers: [String] = []
  var leaf: Wire
  switch type {
  case .time: return "time"
  case .value(let value): leaf = value
  }
  while true {
    if case .optional(let inner) = leaf {
      wrappers.append("?")
      leaf = inner
    } else if case .list(let inner) = leaf {
      wrappers.append("[]")
      leaf = inner
    } else {
      break
    }
  }
  let outside = wrappers.joined()
  if wrappers.count > 1 {
    return outside + " of any type"
  }
  let leafShape: String? =
    switch leaf {
    case .string: "string"
    case .bool: "bool"
    case .int: "int"
    case .int64: "int64"
    case .double: "double"
    case .structure(let name): empty.contains(name) ? "empty struct" : "struct"
    case .list, .optional: nil
    }
  return outside + (try #require(leafShape, "a wrapper is no leaf"))
}

struct IntegrationTests {
  /// The integration projects hold what generate and the test machinery write now. `SWIFTRPC_UPDATE=1 swift test`
  /// rewrites them.
  @Test func theIntegrationProjectsHoldWhatTheModuleWritesNow() throws {
    let (swift, kotlin) = (integrationSwift(), integrationKotlin())
    let kotlinFile = try #require(kotlin.kotlin?.file)
    let wire = try fixture()
    let files = [
      swift.swiftFile: try #require(try generate(swift, root: root)[swift.swiftFile]),
      kotlinFile: try #require(try generate(kotlin, root: root)[kotlinFile]),
      WireFixture.fixtureFile: try wire.fixture,
      WireFixture.swiftTestFile: try wire.swiftTest(),
      WireFixture.kotlinTestFile: try wire.kotlinTest(package: kotlinPackage),
    ]
    for (path, content) in files.sorted(by: { $0.key < $1.key }) {
      let file = root.appending(path: path)
      if ProcessInfo.processInfo.environment["SWIFTRPC_UPDATE"] == "1" {
        try Data(content.utf8).write(to: file)
      }
      // a missing file is stale too
      let isHeld = (try? String(contentsOf: file, encoding: .utf8)) == content
      #expect(isHeld, "\(path) is stale: SWIFTRPC_UPDATE=1 swift test rewrites it")
    }
  }

  @Test func everyTypesSampleSetsEachFieldToAValueOfItsOwn() throws {
    let wire = try fixture()
    #expect(wire.structures.count == 8)
    for structure in wire.structures {
      let sample = try wire.sample(of: structure)
      guard case .object(let fields) = sample else {
        Issue.record("\(structure.name)'s sample is \(sample.compact), and a struct's is an object")
        continue
      }
      #expect(
        fields.keys.sorted() == structure.fields.map(\.jsonName).sorted(), "\(structure.name)")
      var seen: [String: String] = [:]
      #expect(faults(of: sample, path: structure.name, seen: &seen) == [])
    }
  }

  /// The check above finds what it looks for.
  @Test func aSharedValueAndAnEmptyListAreFaults() {
    var seen: [String: String] = [:]
    let sample = JSON.object([
      "a": .integer(9_007_199_254_740_995), "b": .integer(9_007_199_254_740_995), "c": .list([]),
    ])
    #expect(
      faults(of: sample, path: "T", seen: &seen) == [
        "T.b has the value of T.a, 9007199254740995", "T.c is an empty list",
      ])
  }

  @Test func aNumbersSampleIsOneALossyReaderWouldChange() throws {
    let wire = WireFixture(structures: [])
    for after in 0..<50 {
      var n = after
      let int64 = try wire.sample(.value(.int64), path: "x", count: &n)
      guard case .integer(let whole) = int64 else {
        Issue.record("an Int64's sample after \(after) is \(int64.compact), and it is an integer")
        return
      }
      #expect(Int64(Double(whole)) != whole, "the Int64 sample \(whole) survives a Double")
      n = after
      let milliseconds = try wire.sample(.time, path: "x", count: &n)
      guard case .integer(let time) = milliseconds else {
        Issue.record(
          "a time's sample after \(after) is \(milliseconds.compact), and it is an integer")
        return
      }
      #expect(time % 1000 != 0, "the time sample \(time) is on a whole second")
      n = after
      let double = try wire.sample(.value(.double), path: "x", count: &n)
      guard case .double(let fraction) = double else {
        Issue.record("a Double's sample after \(after) is \(double.compact), and it is a double")
        return
      }
      // a Float that reads it writes the shortest text of its own value, which must not be the sample's text
      #expect(
        String(Float(fraction)) != String(fraction),
        "the Double sample \(fraction) is written so by a Float too")
    }
  }

  /// Every shape generate takes, asked of the check generate uses, has a field of the integration types: a shape
  /// added later with no fixture fails here, before an app reads it untested.
  @Test func everyShapeGenerateTakesIsHeldByAnIntegrationType() throws {
    let wire = try fixture()
    let empty = Set(wire.structures.filter(\.fields.isEmpty).map(\.name))
    let held = Set(
      try wire.structures.flatMap(\.fields).map { try shape(of: $0.type, empty: empty) })
    let leaves = [
      "String", "Bool", "Int", "Int64", "Double", "Date", "Note", "Extra", "Int8", "Int16", "Int32",
      "UInt", "UInt64",
      "Float", "Any", "[String: String]", "(Int, Int)", "Data", "URL", "Character", "Substring",
      "Decimal",
    ]
    var taken: [String] = []
    for leaf in leaves {
      for type in [
        leaf, leaf + "?", "[\(leaf)]", leaf + "??", "[\(leaf)]?", "[\(leaf)?]", "[[\(leaf)]]",
      ] {
        let probe = "import Foundation\nstruct Probe { var x: \(type) }"
        guard let probed = try? structures(roots: ["Probe"], with: probe).last?.fields.first else {
          continue
        }
        taken.append(type)
        let wanted = try shape(of: probed.type, empty: empty)
        #expect(
          held.contains(wanted),
          "generate takes a field of type \(type), and no integration type holds a \(wanted)")
      }
    }
    #expect(
      taken == [
        "String", "String?", "[String]", "String??", "[String]?", "[String?]", "[[String]]",
        "Bool", "Bool?", "[Bool]", "Bool??", "[Bool]?", "[Bool?]", "[[Bool]]",
        "Int", "Int?", "[Int]", "Int??", "[Int]?", "[Int?]", "[[Int]]",
        "Int64", "Int64?", "[Int64]", "Int64??", "[Int64]?", "[Int64?]", "[[Int64]]",
        "Double", "Double?", "[Double]", "Double??", "[Double]?", "[Double?]", "[[Double]]",
        "Date?",
        "Note", "Note?", "[Note]", "Note??", "[Note]?", "[Note?]", "[[Note]]",
        "Extra", "Extra?", "[Extra]", "Extra??", "[Extra]?", "[Extra?]", "[[Extra]]",
      ])
    let config = integrationKotlin()
    let fromMethods = try structures(
      roots: config.methods.flatMap(\.typeNames))
    let names = Set(wire.structures.map(\.name))
    let isNestedTwoDeep = try wire.structures.contains { outer in
      try outer.fields.contains { field in
        try field.type.structure.map {
          try wire.structure(named: $0).fields.contains { $0.type.structure != nil }
        } ?? false
      }
    }
    #expect(!empty.isEmpty, "no integration type is an empty struct")
    #expect(isNestedTwoDeep, "no integration type holds a struct that holds a struct")
    #expect(
      wire.structures.flatMap(\.fields).contains { $0.jsonName != $0.name },
      "no integration type gives a field another JSON name")
    #expect(fromMethods.count < names.count, "no integration type is a root outside the methods")
    let hasGet = integrationSwift().methods.contains {
      if case .get = $0 { true } else { false }
    }
    #expect(hasGet, "no integration method is a get")
  }

  /// The apps' tests decide these, and a change of the machinery that drops one fails here.
  @Test func theAppsTestsHoldTheirJudgments() throws {
    let wire = try fixture()
    let (swift, kotlin) = (try wire.swiftTest(), try wire.kotlinTest(package: kotlinPackage))
    for structure in wire.structures {
      let name = structure.name
      let text = WireFixture.swiftRawString(try wire.sample(of: structure).compact)
      #expect(
        swift.contains(
          "try #expect(roundTripped(API.\(name).self, \(text)) == \(text), \"\(name)\")\n"))
      #expect(
        swift.contains(
          "try #expect(Set([decoded(API.\(name).self, json)]) == [API.\(name)()], \"\(name) from \\(json)\")\n"
        ))
      #expect(
        kotlin.contains(
          "assertEquals(\"\(name)\", sample(\"\(name)\"), roundTripped(\(name).serializer(), sample(\"\(name)\")))\n"
        ))
      #expect(kotlin.contains("decoded(\(name).serializer(), json))\n"))
    }
    for line in [
      "try #expect(samples().count == 8)",
      "        let url = URL(fileURLWithPath: #filePath)\n            "
        + String(repeating: ".deletingLastPathComponent()", count: 5) + "\n",
      "\nimport App\n",
      ##"#"{"code":null,"message":null}"#"##,
      #"let keys = [API.Note(): "none", API.Note(words: 1): "one"]"#,
      "let made = API.Note(due: Date(timeIntervalSince1970: 1796976000.1234))",
      ##"#expect(String(decoding: written, as: UTF8.self).contains(#""due":1796976000123"#))"##,
      "#expect(try decoder.decode(API.Note.self, from: written).due == Date(timeIntervalSince1970: 1796976000.123))",
      ##"#expect(try roundTripped(API.Note.self, #"{"due":71269749820}"#).contains(#""due":71269749820"#))"##,
      "decoder.dateDecodingStrategy = .iso8601",
      "encoder.dateEncodingStrategy = .iso8601",
      ##"#expect(try !String(decoding: encoder.encode(API.Note()), as: UTF8.self).contains(#""due""#))"##,
      "#expect(throws: EncodingError.self) { try encoder.encode(API.Note(due: Date(timeIntervalSince1970: .infinity))) }",
      ##"for text in [#""tomorrow""#, #""1796976000123""#] {"##,
    ] {
      #expect(swift.contains(line), "APIWireTests.swift has no \(line)")
    }
    // a plain import sees only what is public, as an app sees a package's types
    #expect(!swift.contains("@testable"))
    for line in [
      "assertEquals(8, samples.size)",
      #"File("../../integration/wire.json")"#,
      #"assertEquals("Extra from $json", Extra, decoded(Extra.serializer(), json))"#,
      #"assertEquals("Shelf from $json", Shelf(), decoded(Shelf.serializer(), json))"#,
      #"val keys = mapOf(Note() to "none", Note(words = 1L) to "one")"#,
      "val made = Note(due = Instant.fromEpochSeconds(1796976000L, 123_400_000))",
      #"assertEquals(JsonPrimitive(1796976000123L), written["due"])"#,
      "assertEquals(Instant.fromEpochMilliseconds(1796976000123L), ApiJson.decodeFromJsonElement(Note.serializer(), written).due)",
      #"for (text in listOf("\"tomorrow\"", "\"1796976000123\"", "1796976000123.5")) {"#,
    ] {
      #expect(kotlin.contains(line), "ApiWireTest.kt has no \(line)")
    }
    // the helpers find, decode and encode; every judgment is in a @Test function's body, where a failure names its type
    for text in [swift, kotlin] {
      let helpers = text.components(separatedBy: "@Test")[0]
      #expect(!helpers.contains("#expect("), "a helper above the first @Test judges with #expect")
      #expect(
        !helpers.contains("assertEquals("),
        "a helper above the first @Test judges with assertEquals")
    }
  }

  /// integration.sh tells a run that passed by the number of tests in each app's test file, the one suite of the
  /// Swift one and the name of the Kotlin class's report, all of which WireFixture decides.
  /// With SWIFTRPC_UPDATE exported a gate run would rewrite a stale integration/ and pass.
  @Test(arguments: ["scripts/gate.sh", "integration.sh"])
  func theGatesScriptsRunSwiftTestWithTheUpdateVariableUnset(path: String) throws {
    let script = try String(contentsOf: root.appending(path: path), encoding: .utf8)
    let runs = script.components(separatedBy: "swift test").dropLast().filter {
      !($0.split(separator: "\n", omittingEmptySubsequences: false).last ?? "")
        .trimmingCharacters(in: .whitespaces).hasPrefix("#")
    }
    #expect(!runs.isEmpty)
    for run in runs {
      #expect(
        run.hasSuffix("env -u SWIFTRPC_UPDATE "),
        "\(path) runs swift test after \"…\(run.suffix(40))\": write env -u SWIFTRPC_UPDATE before it"
      )
    }
  }

  @Test func theAppsTestFilesHoldWhatIntegrationShLooksFor() throws {
    let wire = try fixture()
    let (swift, kotlin) = (try wire.swiftTest(), try wire.kotlinTest(package: kotlinPackage))
    let script = try String(contentsOf: root.appending(path: "integration.sh"), encoding: .utf8)
    let swiftTests = swift.components(separatedBy: "\n    @Test func ").count - 1
    let kotlinTests = kotlin.components(separatedBy: "\n  @Test\n").count - 1
    #expect(
      script.contains("\nwire_tests=\(swiftTests)\n"),
      "APIWireTests.swift has \(swiftTests) tests: integration.sh's wire_tests is that number")
    #expect(
      kotlinTests == swiftTests,
      "ApiWireTest.kt has \(kotlinTests) tests and APIWireTests.swift \(swiftTests): integration.sh has one wire_tests for both"
    )
    #expect(
      swift.components(separatedBy: "\nstruct ").count - 1 == 1,
      "APIWireTests.swift has not one suite: integration.sh looks for \"in 1 suite\"")
    let classes = kotlin.components(separatedBy: "\nclass ").dropFirst().map {
      String($0.prefix { $0 != " " })
    }
    #expect(classes.count == 1, "ApiWireTest.kt has not one class: integration.sh reads one report")
    let report = "TEST-\(kotlinPackage).\(classes.first ?? "").xml"
    #expect(
      script.contains("\nkotlin_report=\(report)\n"),
      "Gradle names the Kotlin test's report \(report): integration.sh's kotlin_report is that name"
    )
  }

  /// The fixture's text: one value a line, two spaces a level, keys sorted, an empty object and list closed at once.
  @Test func theFixtureIsWrittenOneValueALineWithItsKeysSorted() {
    let value = JSON.object([
      "b": .list([.integer(9_007_199_254_740_995), .double(1.0 / 3)]),
      "a": .object(["x": .string("q\"\\"), "e": .object([:])]),
      "c": .list([]), "d": .bool(true),
    ])
    let want = """
      {
        "a": {
          "e": {},
          "x": "q\\"\\\\"
        },
        "b": [
          9007199254740995,
          0.3333333333333333
        ],
        "c": [],
        "d": true
      }
      """
    #expect(value.indented() == want)
    #expect(
      value.compact
        == #"{"a":{"e":{},"x":"q\"\\"},"b":[9007199254740995,0.3333333333333333],"c":[],"d":true}"#)
  }

  @Test func aSwiftRawStringOutlastsEveryQuoteAndHashInIt() {
    #expect(WireFixture.swiftRawString("plain") == ##"#"plain"#"##)
    #expect(WireFixture.swiftRawString(##"a"#b"##) == ###"##"a"#b"##"###)
    #expect(WireFixture.swiftRawString(###"a"##b"#c"###) == ####"###"a"##b"#c"###"####)
  }
}
