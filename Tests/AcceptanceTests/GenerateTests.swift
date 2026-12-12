import Foundation
import OneRPC
import Testing

private let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
  .deletingLastPathComponent()
  .deletingLastPathComponent()

private let fixtureFolder = "Tests/OneRPCTests/Fixtures/"

private let kotlinFile = "android/app/src/main/java/app/api/Api.generated.kt"

private func withKotlin() -> Config {
  Config(
    methods: [
      .post(name: "PutNote", input: "PutNoteInput", output: "PutNoteOutput", access: .signedIn),
      .post(
        name: "ListShelves", input: "ListShelvesInput", output: "ListShelvesOutput",
        access: .signedIn),
    ],
    otherTypes: ["Extra", "ErrorBody"], pathPrefix: "v1/", schemaFolder: fixtureFolder,
    swiftFile: "ios/App/API.generated.swift", kotlin: Kotlin(file: kotlinFile, package: "app.api"),
    server: nil)
}

private func generate(_ config: Config, schema: [String: String]) throws -> [String: String] {
  let folder = FileManager.default.temporaryDirectory.appending(
    path: "swift-onerpc-\(UUID().uuidString)")
  defer { try? FileManager.default.removeItem(at: folder) }
  let schemaFolder = folder.appending(path: config.schemaFolder)
  try FileManager.default.createDirectory(at: schemaFolder, withIntermediateDirectories: true)
  for (path, text) in schema {
    let file = schemaFolder.appending(path: path)
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(text.utf8).write(to: file)
  }
  return try generate(config, root: folder)
}

private func refusal(of config: Config, schema: [String: String] = [:]) -> String {
  do {
    _ = try generate(config, schema: schema)
    return "generate refused nothing"
  } catch {
    return "\(error)"
  }
}

private func kotlin(roots: [String], _ schema: [String: String]) -> String {
  var config = withKotlin()
  config.methods = []
  config.otherTypes = roots
  do {
    return try generate(config, schema: schema)[kotlinFile] ?? "no Kotlin file"
  } catch {
    return "\(error)"
  }
}

private func fields(of name: String, in kotlin: String) -> String {
  guard let start = kotlin.range(of: "data class \(name)(\n"),
    let end = kotlin.range(of: ")\n", range: start.upperBound..<kotlin.endIndex)
  else { return "no data class \(name)" }
  return String(kotlin[start.upperBound..<end.lowerBound])
}

struct GenerateTests {
  @Test func aGetMethodHasAClientFunctionWithNoInputInSwiftAndInKotlin() throws {
    var config = withKotlin()
    let post = try generate(config, root: root)
    config.methods[1] = .get(name: "ListShelves", output: "ListShelvesOutput")
    let get = try generate(config, root: root)
    let (swiftPost, swiftGet) = (
      try #require(post[config.swiftFile]), try #require(get[config.swiftFile])
    )
    let (kotlinPost, kotlinGet) = (try #require(post[kotlinFile]), try #require(get[kotlinFile]))
    let thrown = "async throws(APICallError<Failure>)"
    let listByPost =
      "    public func listShelves(_ input: API.ListShelvesInput) \(thrown) -> API.ListShelvesOutput {\n        try await answer(to: .post(name: \"ListShelves\", body: try body(input, of: \"ListShelves\")), of: \"ListShelves\")\n"
    let listByGet =
      "    public func listShelves() \(thrown) -> API.ListShelvesOutput {\n        try await answer(to: .get(name: \"ListShelves\"), of: \"ListShelves\")\n"
    let put =
      "    public func putNote(_ input: API.PutNoteInput) \(thrown) -> API.PutNoteOutput {\n        try await answer(to: .post(name: \"PutNote\", body: try body(input, of: \"PutNote\")), of: \"PutNote\")\n"
    #expect(swiftPost.contains(listByPost))
    #expect(swiftPost.contains(put))
    #expect(swiftGet.contains(listByGet))
    #expect(swiftGet.contains(put))
    #expect(
      kotlinPost.contains(
        "suspend fun ApiTransport.listShelves(input: ListShelvesInput): ListShelvesOutput =\n    answer(\n        ApiRequest(ApiVerb.POST, API_PATH_PREFIX + \"ListShelves\", body(input, \"ListShelves\", ListShelvesInput.serializer())),\n        \"ListShelves\",\n        ListShelvesOutput.serializer(),\n    )\n"
      ))
    #expect(
      kotlinGet.contains(
        "suspend fun ApiTransport.listShelves(): ListShelvesOutput =\n    answer(ApiRequest(ApiVerb.GET, API_PATH_PREFIX + \"ListShelves\", null), \"ListShelves\", ListShelvesOutput.serializer())\n"
      ))
    #expect(!swiftGet.contains(listByPost))
  }

  @Test func aConfigWithNoKotlinWritesNoKotlinFile() throws {
    var config = withKotlin()
    config.kotlin = nil
    #expect(try generate(config, root: root).keys.sorted() == [config.swiftFile])
  }

  @Test func aMissingKeyReadsAsTheZeroValueOfItsType() throws {
    var config = withKotlin()
    config.methods = []
    config.otherTypes = ["A"]
    let schema = [
      "A.swift": """
      import Foundation
      struct A {
        var s: String; var b: Bool; var i: Int; var l: Int64; var d: Double; var t: Date?; var o: String?
        var list: [Int]; var e: E; var n: N
      }
      struct E {}
      struct N { var x: Int }
      """
    ]
    let written = try generate(config, schema: schema)
    let swift = try #require(written[config.swiftFile])
    let kotlin = try #require(written[kotlinFile])
    for line in [
      "            s: String = \"\",\n", "            b: Bool = false,\n",
      "            i: Int = 0,\n",
      "            l: Int64 = 0,\n", "            d: Double = 0,\n",
      "            t: Foundation.Date? = nil,\n",
      "            o: String? = nil,\n", "            list: [Int] = [],\n",
      "            e: E = .init(),\n",
      "            n: N = .init()\n",
      "            s: c.decodeIfPresent(String.self, forKey: .s) ?? \"\",\n",
      "            b: c.decodeIfPresent(Bool.self, forKey: .b) ?? false,\n",
      "            i: c.decodeIfPresent(Int.self, forKey: .i) ?? 0,\n",
      "            l: c.decodeIfPresent(Int64.self, forKey: .l) ?? 0,\n",
      "            d: c.decodeIfPresent(Double.self, forKey: .d) ?? 0,\n",
      "            t: c.time(forKey: .t),\n",
      "            o: c.decodeIfPresent(String.self, forKey: .o),\n",
      "            list: c.decodeIfPresent([Int].self, forKey: .list) ?? [],\n",
      "            e: c.decodeIfPresent(API.E.self, forKey: .e) ?? .init(),\n",
      "            n: c.decodeIfPresent(API.N.self, forKey: .n) ?? .init()\n",
    ] {
      #expect(swift.contains(line), "the Swift file has no \(line)")
    }
    for line in [
      "val s: String = \"\",\n", "val b: Boolean = false,\n", "val i: Long = 0L,\n",
      "val l: Long = 0L,\n",
      "val d: Double = 0.0,\n", "val t: kotlin.time.Instant? = null,\n", "val o: String? = null,\n",
      "val list: List<Long> = emptyList(),\n", "val e: E = E,\n", "val n: N = N(),\n",
    ] {
      #expect(kotlin.contains(line), "the Kotlin file has no \(line)")
    }
  }

  @Test func everyGeneratedFileSaysWhereItsWireFormatIsTested() throws {
    let header = """
      // Code generated by swift-onerpc from \(fixtureFolder). DO NOT EDIT.
      // To change it, change \(fixtureFolder) and generate again. Its wire format (JSON names, zero values for
      // missing keys, number precision, times) is tested in github.com/newlix/swift-onerpc on every shape it writes:
      // add no test of it here.

      """
    let written = try generate(withKotlin(), root: root)
    #expect(written.count == 2)
    for (path, text) in written {
      #expect(text.hasPrefix(header), "\(path)")
    }
  }

  @Test func anAPIWithNoTimeHoldsNoneOfTheCodeThatReadsOne() throws {
    let written = kotlin(roots: ["ErrorBody", "Extra"], ["A.swift": try fixture()])
    for timeCode in ["ApiTimeSerializer", "Instant", "JsonDecoder", "descriptors"] {
      #expect(!written.contains(timeCode), "\(timeCode)")
    }
    #expect(
      fields(of: "ErrorBody", in: written)
        == "    @SerialName(\"code\") val code: String = \"\",\n    @SerialName(\"message\") val message: String = \"\",\n"
    )
    #expect(written.contains("@Serializable data object Extra\n"))
    var config = withKotlin()
    config.methods = []
    config.otherTypes = ["ErrorBody", "Extra"]
    let swift = try #require(try generate(config, root: root)[config.swiftFile])
    for timeCode in ["func time(forKey", "encode(time:", "encode(to encoder", "Date"] {
      #expect(!swift.contains(timeCode), "\(timeCode)")
    }
  }

  @Test func aFieldIsAVarByTheNameItsBackticksHold() {
    let source = "struct Card { var title: String; var `in`: String }"
    let want = """
          @SerialName("title") val title: String = "",
          @SerialName("in") val `in`: String = "",

      """
    #expect(fields(of: "Card", in: kotlin(roots: ["Card"], ["A.swift": source])) == want)
  }

  @Test func anOptionalOfAnOptionalIsOneNullableInKotlin() {
    let written = kotlin(roots: ["A"], ["A.swift": "struct A { var a: String??; var b: [Int??] }"])
    let want = """
          @SerialName("a") val a: String? = null,
          @SerialName("b") val b: List<Long?> = emptyList(),

      """
    #expect(fields(of: "A", in: written) == want)
  }

  @Test func aFieldsJSONNameIsItsPropertysNameLetterForLetter() throws {
    var config = withKotlin()
    config.methods = []
    config.otherTypes = ["A"]
    let source = "struct A { var createdAt: String; var urlPath: String; var page_size: Int }"
    let written = try generate(config, schema: ["A.swift": source])
    let want = """
          @SerialName("createdAt") val createdAt: String = "",
          @SerialName("urlPath") val urlPath: String = "",
          @SerialName("page_size") val page_size: Long = 0L,

      """
    #expect(fields(of: "A", in: try #require(written[kotlinFile])) == want)
    let swift = try #require(written[config.swiftFile])
    for line in [
      "            case createdAt = \"createdAt\"\n", "            case urlPath = \"urlPath\"\n",
      "            case page_size = \"page_size\"\n",
    ] {
      #expect(swift.contains(line), "the Swift file has no \(line)")
    }
  }

  @Test func aStructIsFoundByItsNameWhereverItIsDeclared() {
    let sources = [
      "Wire/A.swift": "struct Outer { var inner: Inner }",
      "Wire/Deep/B.swift":
        "enum Scope { struct Inner { var object: String\n enum CodingKeys: String, CodingKey { case object = \"the_object\" } } }",
    ]
    let written = kotlin(roots: ["Outer"], sources)
    #expect(
      fields(of: "Inner", in: written)
        == "    @SerialName(\"the_object\") val `object`: String = \"\",\n")
    #expect(
      fields(of: "Outer", in: written) == "    @SerialName(\"inner\") val inner: Inner = Inner(),\n"
    )
  }

  @Test func twoStructsOfOneNameAreRefusedOnlyWhenTheAPIReachesThem() {
    let sources = [
      "Wire/A.swift": "struct A { var b: String }\nstruct Helper {}",
      "Wire/B.swift": "\nfunc f() { struct Helper {} }\nenum Scope { struct A {} }",
    ]
    #expect(
      fields(
        of: "A",
        in: kotlin(
          roots: ["A"],
          [
            "Wire/A.swift": "struct A { var b: String }\nstruct Helper {}",
            "Wire/B.swift": "func f() { struct Helper {} }",
          ])) == "    @SerialName(\"b\") val b: String = \"\",\n")
    #expect(
      kotlin(roots: ["A"], sources)
        == "swift-onerpc: \(fixtureFolder)Wire/A.swift:1: A is declared here and at \(fixtureFolder)Wire/B.swift:3; the apps name each type once"
    )
  }

  private static let memberRule =
    "a schema struct holds fields (var name: Type), a CodingKeys enum and nested structs, nothing else"

  private static let keysRule =
    "a CodingKeys enum holds cases alone, each written case name or case name = \"json_name\""

  private static let typeRule =
    "a field's type is String, Bool, Int, Int64, Double, Date?, T?, [T] or a struct declared under \(fixtureFolder)"

  @Test(arguments: [
    (
      "struct A { var a: String\n init(a: String) { self.a = a } }",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:2: A has an init; \(memberRule)"
    ),
    (
      "struct A { var a: String; var shout: String { a } }",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:1: A has the computed property shout; \(memberRule)"
    ),
    (
      "struct A { var a: String; static let limit: Int = 1 }",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:1: A has the static property limit; \(memberRule)"
    ),
    (
      "struct A { var a: String; enum Kind { case a } }",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:1: A has the member `enum Kind`; \(memberRule)"
    ),
    (
      "struct A { var a: String; var a: Int }",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:1: A declares a twice"
    ),
    (
      "struct A { var CodingKeys: String }",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:1: A.CodingKeys begins with a capital letter, as the types the generated files name do; begin it with a small letter, and write its JSON name in CodingKeys (case name = \"CodingKeys\")"
    ),
    (
      "struct A { var String: String; var Int: Int }",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:1: A.String begins with a capital letter, as the types the generated files name do; begin it with a small letter, and write its JSON name in CodingKeys (case name = \"String\")"
    ),
    (
      "struct A { var a: Empty; var Empty: String }\nstruct Empty {}",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:1: A.Empty begins with a capital letter, as the types the generated files name do; begin it with a small letter, and write its JSON name in CodingKeys (case name = \"Empty\")"
    ),
    (
      "struct A { var a: String; var hashValue: String }",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:1: A.hashValue is a property; the generated type is Hashable, which has a hashValue of its own, so give it another name"
    ),
    (
      "struct A {\n  var a: String\n  var `self`: String\n}",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:3: A.self is a property; Swift reads a value's .self as the value, so give it another name"
    ),
    (
      "struct A { var a: String; var b: String; enum CodingKeys: String, CodingKey { case a = \"x\"; case b = \"x\" } }",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:1: A.a and A.b have one JSON name, \"x\""
    ),
    (
      "struct A { var next: A? }",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:1: A holds A with no list between, and a Swift struct cannot hold itself; hold it in a list"
    ),
    (
      "struct A { var kids: [B]; var b: B }\nstruct B { var a: A? }",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:2: B holds A holds B with no list between, and a Swift struct cannot hold itself; hold it in a list"
    ),
    (
      "struct A { var a: `class` }\nstruct `class` {}",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:2: a struct of the API is named `class`, a word Swift reserves; give it another name"
    ),
    (
      "struct A { var count: Int = 0 }",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:1: A.count has an initial value; a missing key reads as the type's zero value, so the schema writes none"
    ),
    (
      "struct A { var api: API }\nstruct API {}",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:2: a struct of the API is named API, a name the generated files use; give it another name"
    ),
    (
      "struct A { var tags: [String: [String]] }",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:1: A.tags has type [String: [String]], which the apps cannot read; \(typeRule)"
    ),
    (
      "struct A { var any: Any }",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:1: A.any has type Any, and no struct Any is declared under \(fixtureFolder); \(typeRule)"
    ),
    (
      "struct A { var n: Int32 }",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:1: A.n has type Int32, and no struct Int32 is declared under \(fixtureFolder); \(typeRule)"
    ),
    (
      "enum Kind { case a }\nstruct A { var kind: [Kind] }",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:2: A.kind has type [Kind], and no struct Kind is declared under \(fixtureFolder); \(typeRule)"
    ),
    (
      "typealias Name = String\nstruct A { var name: Name }",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:2: A.name has type Name, and no struct Name is declared under \(fixtureFolder); \(typeRule)"
    ),
    (
      "struct A { var pair: (Int, Int) }",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:1: A.pair has type (Int, Int), which the apps cannot read; \(typeRule)"
    ),
    (
      "struct A { var name: Optional<String> }",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:1: A.name has type Optional<String>, which the apps cannot read; \(typeRule)"
    ),
    (
      "struct A { var name: Swift.String }",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:1: A.name has type Swift.String, which the apps cannot read; \(typeRule)"
    ),
    (
      "struct A { var name: String! }",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:1: A.name has type String!, which the apps cannot read; \(typeRule)"
    ),
    (
      "struct A { var count }",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:1: A.count has no type written after its own name; write it (var count: Int)"
    ),
    (
      "struct A { @Clamped var count: Int }",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:1: A.count has the attribute @Clamped; a field is written var count: Type alone"
    ),
    (
      "struct A<T> { var item: String }",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:1: A is generic; the apps read a struct whose every field has one type"
    ),
    (
      "struct A { lazy var name: String = \"\" }",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:1: A.name is written with lazy; a field is written var name: Type, and the generated type makes it public"
    ),
    (
      "struct A {\n#if DEBUG\nvar name: String\n#endif\n}",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:2: A has members under #if; \(memberRule)"
    ),
    (
      "struct A { var a: String }\nextension A { init(from decoder: Decoder) throws { a = \"\" } }",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:2: A is extended; a schema struct is declared in one place, its CodingKeys inside it"
    ),
    (
      "struct A { var a: String\n func encode(to encoder: Encoder) throws {} }",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:2: A has the function encode; \(memberRule)"
    ),
    (
      "struct A { var a: String; typealias CodingKeys = Keys }",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:1: A names its CodingKeys by a typealias; declare enum CodingKeys: String, CodingKey in the struct"
    ),
    (
      "struct A { var a: String; enum CodingKeys: Int, CodingKey { case a = 1 } }",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:1: A's CodingKeys is not an enum of String raw values; write enum CodingKeys: String, CodingKey"
    ),
    (
      "import Foundation\nstruct A { var at: Date }",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:2: A.at has type Date; a time is a field of type Date?, nil for no time"
    ),
    (
      "import Foundation\nstruct A { var at: Foundation.Date }",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:2: A.at has type Foundation.Date, which the apps cannot read; \(typeRule)"
    ),
    (
      "import Foundation\nstruct A { var at: [Date?] }",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:2: A.at has type [Date?], a list of times, which the apps cannot read; write a list of a struct that holds the Date?"
    ),
    (
      "import Foundation\nstruct A { var at: [Date]? }",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:2: A.at has type [Date]?, a list of times, which the apps cannot read; write a list of a struct that holds the Date?"
    ),
    (
      "import Foundation\nstruct A { var at: Date?? }",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:2: A.at has type Date??; a time is a field of type Date? with nothing more around it"
    ),
    (
      "struct A { var a: String; var b: String; enum CodingKeys: String, CodingKey { case a } }",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:1: A.b has no case in A's CodingKeys, so it is not on the wire; give it a case, or take it out of the schema struct"
    ),
    (
      "struct A { var a: String; enum CodingKeys: String, CodingKey { case a; case b } }",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:1: A's CodingKeys has a case b, and A has no field b"
    ),
    (
      "struct A { var a: String; enum CodingKeys: String, CodingKey { case a = \"a\\(1)\" } }",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:1: A.a's case in CodingKeys has the raw value \"a\\(1)\"; write one string literal with no backslash and no interpolation"
    ),
    (
      "struct A { var a: String; enum CodingKeys: String, CodingKey { case a = \"a\\tb\" } }",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:1: A.a's case in CodingKeys has the raw value \"a\\tb\"; write one string literal with no backslash and no interpolation"
    ),
    (
      "struct A { var a: String; enum CodingKeys: String, CodingKey { case a = \"$a\" } }",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:1: A.a's JSON name \"$a\" is empty or holds a quote or a dollar sign, which the generated files cannot write as it is"
    ),
    (
      "struct A { var a: String; enum CodingKeys: String, CodingKey { case a = \"\" } }",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:1: A.a's JSON name \"\" is empty or holds a quote or a dollar sign, which the generated files cannot write as it is"
    ),
    (
      "struct A { var long: Long }\nstruct Long {}",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:2: a struct of the API is named Long, a name the generated files use; give it another name"
    ),
    (
      "struct A { var a: [String: Int }",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:1:31: expected ']' to end dictionary type"
    ),
    (
      "struct A { let kind: String }",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:1: A.kind is written with let; a field is written var kind: Type"
    ),
    (
      "struct A { private var secret: Bool }",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:1: A.secret is written with private; a field is written var secret: Type, and the generated type makes it public"
    ),
    (
      "struct A { var count: Int { didSet { print(count) } } }",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:1: A.count has an observer, which the generated type would not have; write var count: Type alone"
    ),
    (
      "import Foundation\nstruct A { var at: Foundation.Date? }",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:2: A.at has type Foundation.Date?, which the apps cannot read; \(typeRule)"
    ),
    (
      "struct A { var b: B }\nstruct B {\n  var a: String\n  var n: Int32\n}",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:4: B.n has type Int32, and no struct Int32 is declared under \(fixtureFolder); \(typeRule)"
    ),
    (
      "struct B { var a: String }",
      "swift-onerpc: a name in otherTypes is A, and no struct A is declared under \(fixtureFolder)"
    ),
    (
      "struct A { var count: Int { willSet { print(newValue) } } }",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:1: A.count has an observer, which the generated type would not have; write var count: Type alone"
    ),
    (
      "struct A {\n  var a: String\n  private(set) var b: String\n}",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:3: A.b is written with private(set); a field is written var b: Type, and the generated type makes it public"
    ),
    (
      "struct A {\n  var a: String\n  let b: String\n}",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:3: A.b is written with let; a field is written var b: Type"
    ),
    (
      "struct A {\n  var a: String\n  var b: String = \"\"\n}",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:3: A.b has an initial value; a missing key reads as the type's zero value, so the schema writes none"
    ),
    (
      "struct A {\n  var a: String\n  static var b: String\n}",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:3: A has the static property b; \(memberRule)"
    ),
    (
      "struct A {\n  var a: String\n  var b: String { a }\n}",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:3: A has the computed property b; \(memberRule)"
    ),
    (
      "struct A {\n  var a: String,\n    b: Missing\n}",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:3: A.b has type Missing, and no struct Missing is declared under \(fixtureFolder); \(typeRule)"
    ),
    (
      "struct A {\n  var a: String\n  var a: Int\n}",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:3: A declares a twice"
    ),
    (
      "struct A {\n  var a: String\n  var CodingKeys: Int\n}",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:3: A.CodingKeys begins with a capital letter, as the types the generated files name do; begin it with a small letter, and write its JSON name in CodingKeys (case name = \"CodingKeys\")"
    ),
    (
      "struct A {\n  var a: String\n  @Clamped var b: Int\n}",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:3: A.b has the attribute @Clamped; a field is written var b: Type alone"
    ),
    (
      "struct A {\n  var a: String\n  var b\n}",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:3: A.b has no type written after its own name; write it (var b: Int)"
    ),
    (
      "struct A {\n  var a: String\n  var b: String\n  enum CodingKeys: String, CodingKey {\n    case a = \"x\"\n    case b = \"x\"\n  }\n}",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:6: A.a and A.b have one JSON name, \"x\""
    ),
    (
      "struct A {\n  var a: String\n  enum CodingKeys: String, CodingKey {\n    case a\n    case b\n  }\n}",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:5: A's CodingKeys has a case b, and A has no field b"
    ),
    (
      "struct A {\n  var a: String\n  enum CodingKeys: String, CodingKey {\n    case a = \"$\"\n  }\n}",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:4: A.a's JSON name \"$\" is empty or holds a quote or a dollar sign, which the generated files cannot write as it is"
    ),
    (
      "struct A {\n  var a: String\n  enum CodingKeys: String, CodingKey {\n    case a = \"\\(1)\"\n  }\n}",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:4: A.a's case in CodingKeys has the raw value \"\\(1)\"; write one string literal with no backslash and no interpolation"
    ),
    (
      "struct B {}\n@frozen\nstruct A<T> {}",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:3: A is generic; the apps read a struct whose every field has one type"
    ),
    (
      "struct A { var kind: Kind }\nstruct Kind {}\nextension A {}",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:3: A is extended; a schema struct is declared in one place, its CodingKeys inside it"
    ),
    (
      "struct A { var kind: Kind }\n\nstruct Kind {}\nstruct Kind {}",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:3: Kind is declared here and at \(fixtureFolder)Wire/A.swift:4; the apps name each type once"
    ),
    (
      "struct A { var a: String; enum CodingKeys: String, CodingKey { case a; var stringValue: String { \"x\" } } }",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:1: A's CodingKeys has the member `var stringValue: String`; \(keysRule)"
    ),
    (
      "struct A {\n  var a: String\n  enum CodingKeys: String, CodingKey {\n    case a\n#if DEBUG\n    case a = \"debug_a\"\n#endif\n  }\n}",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:5: A's CodingKeys has members under #if; \(keysRule)"
    ),
    (
      "struct A {\n  var a: String\n  enum CodingKeys: String, CodingKey {\n    case a(Int)\n  }\n}",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:4: A's CodingKeys has the case a with an associated value; \(keysRule)"
    ),
    (
      "struct A {\n  var a: String\n  enum CodingKeys: String, CodingKey { case a = \"x\" }\n  enum CodingKeys: String, CodingKey { case a = \"y\" }\n}",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:4: A declares CodingKeys twice"
    ),
    (
      "struct A {\n  var a: String\n  enum CodingKeys: String, CodingKey {\n    case a = \"x\"\n    case a = \"y\"\n  }\n}",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:5: A's CodingKeys declares a twice"
    ),
    (
      "struct A { var prefix: API_PATH_PREFIX }\nstruct API_PATH_PREFIX {}",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:2: a struct of the API is named API_PATH_PREFIX, a name the generated files use; give it another name"
    ),
    (
      "struct A { var prefix: pathPrefix }\nstruct pathPrefix {}",
      "swift-onerpc: \(fixtureFolder)Wire/A.swift:2: a struct of the API is named pathPrefix; a struct's name begins with a capital letter, as no name the generated files write beside it does"
    ),
  ])
  func generateRefusesWhatTheAppsCannotRead(source: String, want: String) {
    #expect(kotlin(roots: ["A"], ["Wire/A.swift": source]) == want)
  }

  @Test func aFieldNamedAsASwiftKeywordHasBackticksWhereSwiftNeedsThem() throws {
    var config = withKotlin()
    config.methods = []
    config.otherTypes = ["A"]
    let schema = [
      "A.swift":
        "import Foundation\nstruct A { var `in`: String; var `do`: String?; var `for`: Date?; var c: Int; var await: Bool; var `inout`: Int }"
    ]
    let written = try #require(try generate(config, schema: schema)[config.swiftFile])
    for line in [
      "        public var `in`: String\n", "            `in`: String = \"\",\n",
      "            self.`in` = `in`\n",
      "            case `in` = \"in\"\n",
      "            in: c.decodeIfPresent(String.self, forKey: .`in`) ?? \"\",\n",
      "        public var `await`: Bool\n", "            self.`await` = `await`\n",
      "            await: c.decodeIfPresent(Bool.self, forKey: .`await`) ?? false,\n",
      "            `inout`: Int = 0\n",
      "            `inout`: c.decodeIfPresent(Int.self, forKey: .`inout`) ?? 0\n",
      "        try c.encode(self.`in`, forKey: .`in`)\n",
      "        try c.encodeIfPresent(self.`do`, forKey: .`do`)\n",
      "        try c.encode(time: self.`for`, forKey: .`for`)\n",
      "        try c.encode(self.c, forKey: .c)\n",
    ] {
      #expect(written.contains(line), "\(line)")
    }
  }

  @Test(arguments: [
    ("Is", "`is`", "`is`"), ("Default", "`default`", "default"), ("Init", "`init`", "init"),
    ("Self", "`self`", "self"),
    ("When", "when", "`when`"), ("Any", "any", "any"), ("Get", "get", "get"),
  ])
  func aMethodNamedAsAReservedWordHasItsFunctionBetweenBackticks(
    method: String, swift: String, kotlin: String
  ) throws {
    var config = withKotlin()
    config.methods = [.post(name: method, input: "Extra", output: "Extra", access: .signedIn)]
    config.otherTypes = []
    let written = try generate(config, schema: ["A.swift": "struct Extra {}"])
    let swiftText = try #require(written[config.swiftFile])
    let kotlinText = try #require(written[kotlinFile])
    #expect(
      swiftText.contains(
        "    public func \(swift)(_ input: API.Extra) async throws(APICallError<Failure>) -> API.Extra {\n        try await answer(to: .post(name: \"\(method)\","
      ))
    #expect(
      kotlinText.contains(
        "suspend fun ApiTransport.\(kotlin)(input: Extra): Extra =\n    answer(\n")
    )
  }

  @Test func generateRefusesAnIncompleteConfigAndAMethodNameThatIsNoIdentifier() {
    var noFolder = withKotlin()
    noFolder.schemaFolder = ""
    var noSwift = withKotlin()
    noSwift.swiftFile = ""
    var inSchema = withKotlin()
    inSchema.swiftFile = fixtureFolder + "API.generated.swift"
    var noFile = withKotlin()
    noFile.kotlin?.file = ""
    var noPackage = withKotlin()
    noPackage.kotlin?.package = ""
    var badName = withKotlin()
    badName.methods[0] = .post(
      name: "put-note", input: "PutNoteInput", output: "PutNoteOutput", access: .signedIn)
    #expect(refusal(of: noFolder) == "swift-onerpc: schemaFolder is required")
    #expect(refusal(of: noSwift) == "swift-onerpc: swiftFile is required")
    #expect(refusal(of: noFile) == "swift-onerpc: kotlin.file is required")
    #expect(refusal(of: noPackage) == "swift-onerpc: kotlin.package is required")
    #expect(
      refusal(of: inSchema)
        == "swift-onerpc: swiftFile \(fixtureFolder)API.generated.swift is inside schemaFolder \(fixtureFolder), where it would be read as schema; write it where the server and the apps compile it"
    )
    #expect(
      refusal(of: badName)
        == "swift-onerpc: the method name \"put-note\" is not a letter then letters, digits and _, as a path and a function name are"
    )
    var missing = withKotlin()
    missing.schemaFolder = "Missing/"
    #expect {
      _ = try generate(missing, root: root)
    } throws: { error in
      "\(error)" == "swift-onerpc: schemaFolder Missing/ is no folder under \(root.path)"
    }
    var missingAndNoSwift = missing
    missingAndNoSwift.swiftFile = ""
    #expect {
      _ = try generate(missingAndNoSwift, root: root)
    } throws: { error in
      "\(error)" == "swift-onerpc: swiftFile is required"
    }
    var noSlash = withKotlin()
    noSlash.schemaFolder = "Schema"
    var oneFunction = withKotlin()
    oneFunction.methods = ["Ping", "ping"].map {
      .post(name: $0, input: "Extra", output: "Extra", access: .signedIn)
    }
    #expect(
      refusal(of: noSlash)
        == "swift-onerpc: schemaFolder Schema does not end in /, as a folder's path is written here"
    )
    #expect(
      refusal(of: oneFunction)
        == "swift-onerpc: the methods Ping and ping have one client function, ping")
    var dotted = withKotlin()
    dotted.swiftFile = "./" + fixtureFolder + "API.generated.swift"
    #expect(
      refusal(of: dotted)
        == "swift-onerpc: swiftFile ./\(fixtureFolder)API.generated.swift is inside schemaFolder \(fixtureFolder), where it would be read as schema; write it where the server and the apps compile it"
    )
  }

  @Test func aServerWritesItsFileBesideTheOthersAndNilWritesNone() throws {
    let schema = [
      "A.swift": "struct PutNoteInput {}\nstruct PutNoteOutput {}\nstruct ListShelvesInput {}\n"
        + "struct ListShelvesOutput {}\nstruct Extra {}\nstruct ErrorBody {}"
    ]
    var config = withKotlin()
    #expect(try generate(config, schema: schema).keys.sorted() == [kotlinFile, config.swiftFile])
    let serverFile = "Sources/Server/API.server.generated.swift"
    config.server = Server(file: serverFile, apiModule: "NotesAPI")
    let files = try generate(config, schema: schema)
    #expect(files.keys.sorted() == [serverFile, kotlinFile, config.swiftFile])
    let server = try #require(files[serverFile])
    #expect(server.contains("\nimport NotesAPI\n"), "the server's file is\n\(server)")
    for function in ["putNote", "listShelves"] {
      #expect(
        server.contains("    func \(function)(_ input: API."), "the server's file is\n\(server)")
    }
  }

  @Test(arguments: [
    ("/v1/", "v1/"), ("v1", "v1/"), ("/v1", "v1/"), ("v1//", "v1/"), ("api//v1/", "api/v1/"),
  ])
  func generateRefusesAPathPrefixWithTheOneWayToWriteIt(prefix: String, written: String) {
    var config = withKotlin()
    config.pathPrefix = prefix
    #expect(
      refusal(of: config)
        == "swift-onerpc: pathPrefix \"\(prefix)\" is written \"\(written)\": relative to the server's base URL, each folder ending in a slash"
    )
  }

  @Test(arguments: [("v\"1/", "v\"1"), ("a/../b/", ".."), ("./", "."), ("v 1/", "v 1")])
  func generateRefusesAPathPrefixWithAFolderThatIsNoName(prefix: String, folder: String) {
    var config = withKotlin()
    config.pathPrefix = prefix
    #expect(
      refusal(of: config)
        == "swift-onerpc: pathPrefix \"\(prefix)\" has the folder \"\(folder)\"; a folder of it is letters, digits, - _ and ."
    )
  }

  @Test func aTypeTheConfigNamesThatNoSchemaDeclaresIsRefusedByTheValueThatNamesIt() {
    var config = withKotlin()
    config.kotlin = nil
    config.otherTypes = []
    config.methods = [
      .post(name: "Put", input: "A", output: "Missing", access: .signedIn),
      .get(name: "List", output: "Gone"),
    ]
    let schema = ["A.swift": "struct A {}"]
    #expect(
      refusal(of: config, schema: schema)
        == "swift-onerpc: the method Put's output is Missing, and no struct Missing is declared under \(fixtureFolder)"
    )
    config.methods[0] = .post(name: "Put", input: "Lost", output: "A", access: .signedIn)
    #expect(
      refusal(of: config, schema: schema)
        == "swift-onerpc: the method Put's input is Lost, and no struct Lost is declared under \(fixtureFolder)"
    )
    config.methods[0] = .post(name: "Put", input: "A", output: "A", access: .signedIn)
    #expect(
      refusal(of: config, schema: schema)
        == "swift-onerpc: the method List's output is Gone, and no struct Gone is declared under \(fixtureFolder)"
    )
  }

  @Test func anEmptyPathPrefixIsTaken() throws {
    var config = withKotlin()
    config.pathPrefix = ""
    let swift = try #require(try generate(config, root: root)[config.swiftFile])
    #expect(swift.contains("public static let pathPrefix = \"\"\n"))
  }

  @Test func theGeneratedFilesHoldThePathPrefixAsTheConfigWritesIt() throws {
    let written = try generate(withKotlin(), root: root)
    #expect(
      try #require(written["ios/App/API.generated.swift"]).contains(
        "public static let pathPrefix = \"v1/\"\n"))
    #expect(try #require(written[kotlinFile]).contains("const val API_PATH_PREFIX = \"v1/\"\n"))
  }

  @Test func generateRefusesAFileOfTheWrongLanguageAndAPackageThatIsNoName() {
    var swapped = withKotlin()
    swapped.swiftFile = kotlinFile
    var noSuffix = withKotlin()
    noSuffix.kotlin?.file = "android/Api"
    var badPackage = withKotlin()
    badPackage.kotlin?.package = "app-api.1x"
    var reserved = withKotlin()
    reserved.kotlin?.package = "app.in"
    #expect(refusal(of: swapped) == "swift-onerpc: swiftFile \(kotlinFile) does not end in .swift")
    #expect(refusal(of: noSuffix) == "swift-onerpc: kotlin.file android/Api does not end in .kt")
    #expect(
      refusal(of: badPackage)
        == "swift-onerpc: kotlin.package app-api.1x is not names joined by dots (app.api), each a letter then letters, digits and _, and no word Kotlin reserves"
    )
    #expect(
      refusal(of: reserved)
        == "swift-onerpc: kotlin.package app.in is not names joined by dots (app.api), each a letter then letters, digits and _, and no word Kotlin reserves"
    )
  }

  @Test func staleFilesNamesAMissingFileAndOneThatDiffers() throws {
    let config = withKotlin()
    let folder = FileManager.default.temporaryDirectory.appending(
      path: "swift-onerpc-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let sources = folder.appending(path: fixtureFolder + "Deep")
    try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
    try Data(try fixture().utf8).write(to: sources.appending(path: "Wire.swift"))
    try Data("this is no Swift {".utf8).write(to: sources.appending(path: "notes.txt"))
    #expect(try staleFiles(config, root: folder) == [kotlinFile, config.swiftFile])
    try write(config, root: folder)
    #expect(try staleFiles(config, root: folder) == [])
    try Data("// edited by hand\n".utf8).write(to: folder.appending(path: kotlinFile))
    #expect(try staleFiles(config, root: folder) == [kotlinFile])
    var swift = try Data(contentsOf: folder.appending(path: config.swiftFile))
    swift[swift.count - 2] = UInt8(ascii: "!")
    try swift.write(to: folder.appending(path: config.swiftFile))
    #expect(try staleFiles(config, root: folder) == [kotlinFile, config.swiftFile])
  }

  @Test func aSchemaFileThatIsNotUTF8IsRefusedByItsPath() throws {
    let folder = FileManager.default.temporaryDirectory.appending(
      path: "swift-onerpc-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let sources = folder.appending(path: fixtureFolder)
    try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
    try Data([0xFF, 0xFE, 0x41]).write(to: sources.appending(path: "Bad.swift"))
    #expect {
      _ = try generate(withKotlin(), root: folder)
    } throws: { error in
      "\(error)" == "swift-onerpc: \(fixtureFolder)Bad.swift:1: the file is not UTF-8 text"
    }
  }

  @Test func aSchemaFolderThatIsAFileIsRefusedAsNoFolder() throws {
    let folder = FileManager.default.temporaryDirectory.appending(
      path: "swift-onerpc-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let schema = folder.appending(path: String(fixtureFolder.dropLast()))
    let holder = schema.deletingLastPathComponent()
    try FileManager.default.createDirectory(at: holder, withIntermediateDirectories: true)
    try Data("struct A {}".utf8).write(to: schema)
    let refusal = #expect(throws: Refusal.self) {
      _ = try generate(withKotlin(), root: folder)
    }
    #expect(
      refusal?.description
        == "swift-onerpc: schemaFolder \(fixtureFolder) is no folder under \(holder.path)")
  }

  @Test func ofSeveralFilesThatAreNotUTF8TheFirstByItsPathIsNamed() throws {
    let folder = FileManager.default.temporaryDirectory.appending(
      path: "swift-onerpc-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let sources = folder.appending(path: fixtureFolder)
    try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
    for number in 10..<50 {
      try Data([0xFF, 0xFE, 0x41]).write(to: sources.appending(path: "Bad\(number).swift"))
    }
    #expect {
      _ = try generate(withKotlin(), root: folder)
    } throws: { error in
      "\(error)" == "swift-onerpc: \(fixtureFolder)Bad10.swift:1: the file is not UTF-8 text"
    }
  }

  @Test func aFolderNamedAsASwiftFileIsReadForTheFilesUnderIt() {
    let written = kotlin(roots: ["A"], ["Wire.swift/A.swift": "struct A { var a: String }"])
    #expect(fields(of: "A", in: written) == "    @SerialName(\"a\") val a: String = \"\",\n")
  }

  @Test func aGeneratedFileMayBeOutsideRoot() throws {
    var config = withKotlin()
    config.kotlin?.file = "../android/Api.generated.kt"
    let folder = FileManager.default.temporaryDirectory.appending(
      path: "swift-onerpc-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let packageRoot = folder.appending(path: "server")
    let sources = packageRoot.appending(path: fixtureFolder)
    try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
    try Data(try fixture().utf8).write(to: sources.appending(path: "Wire.swift"))
    try write(config, root: packageRoot)
    #expect(
      FileManager.default.fileExists(
        atPath: folder.appending(path: "android/Api.generated.kt").path))
    #expect(try staleFiles(config, root: packageRoot) == [])
    try FileManager.default.removeItem(at: folder.appending(path: "android"))
    #expect(try staleFiles(config, root: packageRoot) == ["../android/Api.generated.kt"])
  }

  private func fixture() throws -> String {
    try String(contentsOf: root.appending(path: fixtureFolder + "Wire.swift"), encoding: .utf8)
  }
}
