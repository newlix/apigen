import Foundation
import OneRPC
import Testing

private let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
  .deletingLastPathComponent()
  .deletingLastPathComponent()

private let fixtureFolder = "Tests/OneRPCTests/Fixtures/"

private let apiFile = "ios/App/API.generated.swift"
private let kotlinFile = "android/app/src/main/java/app/api/Api.generated.kt"
private let serverFile = "Sources/Server/API.server.generated.swift"

private func withKotlin() -> Config {
  Config(
    pathPrefix: "v1/", schemaFolder: fixtureFolder,
    swiftFolder: "ios/App/",
    kotlin: Kotlin(sourceRoot: "android/app/src/main/java/", package: "app.api"), server: nil)
}

/// The file of a method whose Input holds each struct named in a list: the API reaches them and what they hold.
private func reaching(_ held: [String]) -> [String: String] {
  let fields = held.enumerated().map { "var r\($0): [\($1)]" }.joined(separator: "; ")
  return ["ZZReach.swift": "enum Reach: SignedOut { struct Input { \(fields) }; struct Output {} }"]
}

private let emptyTypes = "{ struct Input {}; struct Output {} }"

/// Writes schema, and with errorBody an error body beside it, which every schema needs, and generates from it.
private func generate(_ config: Config, schema: [String: String], errorBody: Bool = true) throws
  -> [String: String]
{
  var schema = schema
  if errorBody {
    schema["ZZZError.swift"] = "struct ZZZError: Error { var code: String }"
  }
  let folder = FileManager.default.temporaryDirectory.appending(
    path: "OneRPC-\(UUID().uuidString)")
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

/// What generate refuses schema with, as it is written: no refusal here waits for an error body.
private func refusal(of config: Config, schema: [String: String] = [:]) -> String {
  do {
    _ = try generate(config, schema: schema, errorBody: false)
    return "generate refused nothing"
  } catch {
    return "\(error)"
  }
}

private func kotlin(held: [String], _ schema: [String: String]) -> String {
  do {
    let sources = schema.merging(reaching(held)) { written, _ in written }
    return try generate(withKotlin(), schema: sources)[kotlinFile] ?? "no Kotlin file"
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
    let config = withKotlin()
    let put = "enum PutNote: SignedIn \(emptyTypes)\n"
    let post = try generate(
      config, schema: ["A.swift": put + "enum ListShelves: SignedOut \(emptyTypes)"])
    let get = try generate(
      config, schema: ["A.swift": put + "enum ListShelves: Get { struct Output {} }"])
    let (swiftPost, swiftGet) = (
      try #require(post[apiFile]), try #require(get[apiFile])
    )
    let (kotlinPost, kotlinGet) = (try #require(post[kotlinFile]), try #require(get[kotlinFile]))
    let thrown = "async throws(APICallError<Failure>)"
    let listByPost =
      "    public func listShelves(_ input: API.ListShelves.Input) \(thrown) -> API.ListShelves.Output {\n        try await answer(to: .post(name: \"ListShelves\", body: try body(input, of: \"ListShelves\")), of: \"ListShelves\")\n"
    let listByGet =
      "    public func listShelves() \(thrown) -> API.ListShelves.Output {\n        try await answer(to: .get(name: \"ListShelves\"), of: \"ListShelves\")\n"
    let putByPost =
      "    public func putNote(_ input: API.PutNote.Input) \(thrown) -> API.PutNote.Output {\n        try await answer(to: .post(name: \"PutNote\", body: try body(input, of: \"PutNote\")), of: \"PutNote\")\n"
    #expect(swiftPost.contains(listByPost))
    #expect(swiftPost.contains(putByPost))
    #expect(swiftGet.contains(listByGet))
    #expect(swiftGet.contains(putByPost))
    #expect(
      kotlinPost.contains(
        "suspend fun ApiTransport.listShelves(input: ListShelves.Input): ListShelves.Output =\n    answer(\n        ApiRequest(ApiVerb.POST, API_PATH_PREFIX + \"ListShelves\", body(input, \"ListShelves\", ListShelves.Input.serializer())),\n        \"ListShelves\",\n        ListShelves.Output.serializer(),\n    )\n"
      ))
    #expect(
      kotlinGet.contains(
        "suspend fun ApiTransport.listShelves(): ListShelves.Output =\n    answer(ApiRequest(ApiVerb.GET, API_PATH_PREFIX + \"ListShelves\", null), \"ListShelves\", ListShelves.Output.serializer())\n"
      ))
    #expect(!swiftGet.contains(listByPost))
  }

  @Test func aConfigWithNoKotlinWritesNoKotlinFile() throws {
    var config = withKotlin()
    config.kotlin = nil
    #expect(try generate(config, root: root).keys.sorted() == [apiFile])
  }

  @Test func aMissingKeyReadsAsTheZeroValueOfItsType() throws {
    let config = withKotlin()
    let schema = reaching(["A"]).merging([
      "A.swift": """
      import Foundation
      struct A {
        var s: String; var b: Bool; var i: Int; var l: Int64; var d: Double; var t: Date?; var o: String?
        var list: [Int]; var e: E; var n: N
      }
      struct E {}
      struct N { var x: Int }
      """
    ]) { written, _ in written }
    let written = try generate(config, schema: schema)
    let swift = try #require(written[apiFile])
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
      // Code generated by OneRPC from \(fixtureFolder). DO NOT EDIT.
      // To change it, change \(fixtureFolder) and generate again. Its wire format (JSON names, zero values for
      // missing keys, number precision, times) is tested in github.com/newlix/OneRPC on every shape it writes:
      // add no test of it here.

      """
    let written = try generate(withKotlin(), root: root)
    #expect(written.count == 2)
    for (path, text) in written {
      #expect(text.hasPrefix(header), "\(path)")
    }
  }

  @Test func anAPIWithNoTimeHoldsNoneOfTheCodeThatReadsOne() throws {
    let schema = [
      "A.swift": "struct Label { var code: String; var message: String }\nstruct Extra {}"
    ]
    let written = kotlin(held: ["Label", "Extra"], schema)
    for timeCode in ["ApiTimeSerializer", "Instant", "JsonDecoder", "descriptors"] {
      #expect(!written.contains(timeCode), "\(timeCode)")
    }
    #expect(
      fields(of: "Label", in: written)
        == "    @SerialName(\"code\") val code: String = \"\",\n    @SerialName(\"message\") val message: String = \"\",\n"
    )
    #expect(written.contains("@Serializable data object Extra\n"))
    let config = withKotlin()
    let sources = schema.merging(reaching(["Label", "Extra"])) { written, _ in written }
    let swift = try #require(try generate(config, schema: sources)[apiFile])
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
    #expect(fields(of: "Card", in: kotlin(held: ["Card"], ["A.swift": source])) == want)
  }

  @Test func anOptionalOfAnOptionalIsOneNullableInKotlin() {
    let written = kotlin(held: ["A"], ["A.swift": "struct A { var a: String??; var b: [Int??] }"])
    let want = """
          @SerialName("a") val a: String? = null,
          @SerialName("b") val b: List<Long?> = emptyList(),

      """
    #expect(fields(of: "A", in: written) == want)
  }

  @Test func aFieldsJSONNameIsItsPropertysNameLetterForLetter() throws {
    let config = withKotlin()
    let source = "struct A { var createdAt: String; var urlPath: String; var page_size: Int }"
    let written = try generate(
      config, schema: reaching(["A"]).merging(["A.swift": source]) { written, _ in written })
    let want = """
          @SerialName("createdAt") val createdAt: String = "",
          @SerialName("urlPath") val urlPath: String = "",
          @SerialName("page_size") val page_size: Long = 0L,

      """
    #expect(fields(of: "A", in: try #require(written[kotlinFile])) == want)
    let swift = try #require(written[apiFile])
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
    let written = kotlin(held: ["Outer"], sources)
    #expect(
      fields(of: "Inner", in: written)
        == "    @SerialName(\"the_object\") val `object`: String = \"\",\n")
    #expect(
      fields(of: "Outer", in: written) == "    @SerialName(\"inner\") val inner: Inner = Inner(),\n"
    )
  }

  @Test func aStructDeclaredTwiceIsRefusedAndSoIsOneNoMethodReaches() {
    #expect(
      kotlin(
        held: ["A"],
        [
          "Wire/A.swift": "struct A { var b: String }",
          "Wire/B.swift": "\nenum Scope { struct A {} }",
        ]
      )
        == "OneRPC: \(fixtureFolder)Wire/A.swift:1: A is declared here and at \(fixtureFolder)Wire/B.swift:2; the apps name each type once"
    )
    #expect(
      kotlin(held: ["A"], ["Wire/A.swift": "struct A { var b: String }\nstruct Helper {}"])
        == "OneRPC: \(fixtureFolder)Wire/A.swift:2: Helper is declared and no method reaches it; hold it in a field of a method's Input or Output, or take it out"
    )
    #expect(
      kotlin(held: ["A"], ["Wire/A.swift": "struct A {}\n\nfunc f() { struct Local {} }"])
        == "OneRPC: \(fixtureFolder)Wire/A.swift:3: Local is declared and no method reaches it; hold it in a field of a method's Input or Output, or take it out"
    )
  }

  @Test func theStructsAreWrittenFirstThenTheMethodsByTheirFilesPathsAndTheirLines() throws {
    var config = withKotlin()
    config.server = Server(folder: "Sources/Server/", apiModule: "API")
    let written = try generate(
      config,
      schema: [
        "B.swift": "enum Zed: SignedOut \(emptyTypes)\nenum Alpha: SignedIn \(emptyTypes)",
        "A.swift": "enum Mid_2: Get { struct Output { var notes: [Note] } }\nstruct Note {}",
      ])
    let swift = try #require(written[apiFile])
    let kotlin = try #require(written[kotlinFile])
    let server = try #require(written[serverFile])
    let inSwift = [
      "public struct Note:", "public enum Mid_2 {", "public enum Zed {", "public enum Alpha {",
    ].map { swift.range(of: $0)?.lowerBound }
    #expect(inSwift.compactMap(\.self).count == 4, "the Swift file is\n\(swift)")
    #expect(inSwift.compactMap(\.self) == inSwift.compactMap(\.self).sorted())
    let inKotlin = ["data object Note", "object Mid_2 {", "object Zed {", "object Alpha {"].map {
      kotlin.range(of: $0)?.lowerBound
    }
    #expect(inKotlin.compactMap(\.self).count == 4, "the Kotlin file is\n\(kotlin)")
    #expect(inKotlin.compactMap(\.self) == inKotlin.compactMap(\.self).sorted())
    for want in [
      "    func mid_2() async throws(Failure) -> API.Mid_2.Output\n    func zed(_ input: API.Zed.Input) async throws(Failure) -> API.Zed.Output\n}",
      "    func alpha(_ input: API.Alpha.Input, as identity: Identity) async throws(Failure) -> API.Alpha.Output\n}",
    ] {
      #expect(server.contains(want), "the server's file is\n\(server)")
    }
  }

  @Test func aStructDeclaredInsideAMethodsInputIsWrittenBesideTheMethods() throws {
    let source =
      "enum Put: SignedIn { struct Input { struct Body { var n: Int }; var body: Body }; struct Output {} }"
    let written = try generate(withKotlin(), schema: ["A.swift": source])
    let kotlin = try #require(written[kotlinFile])
    #expect(kotlin.contains("\n@Serializable\ndata class Body(\n"), "the Kotlin file is\n\(kotlin)")
    #expect(kotlin.contains("      @SerialName(\"body\") val body: Body = Body(),\n"))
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
      "OneRPC: \(fixtureFolder)Wire/A.swift:2: A has an init; \(memberRule)"
    ),
    (
      "struct A { var a: String; var shout: String { a } }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:1: A has the computed property shout; \(memberRule)"
    ),
    (
      "struct A { var a: String; static let limit: Int = 1 }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:1: A has the static property limit; \(memberRule)"
    ),
    (
      "struct A { var a: String; enum Kind { case a } }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:1: A has the member `enum Kind`; \(memberRule)"
    ),
    (
      "struct A { var a: String; var a: Int }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:1: A declares a twice"
    ),
    (
      "struct A { var CodingKeys: String }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:1: A.CodingKeys begins with a capital letter, as the types the generated files name do; begin it with a small letter, and write its JSON name in CodingKeys (case name = \"CodingKeys\")"
    ),
    (
      "struct A { var String: String; var Int: Int }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:1: A.String begins with a capital letter, as the types the generated files name do; begin it with a small letter, and write its JSON name in CodingKeys (case name = \"String\")"
    ),
    (
      "struct A { var a: Empty; var Empty: String }\nstruct Empty {}",
      "OneRPC: \(fixtureFolder)Wire/A.swift:1: A.Empty begins with a capital letter, as the types the generated files name do; begin it with a small letter, and write its JSON name in CodingKeys (case name = \"Empty\")"
    ),
    (
      "struct A { var a: String; var hashValue: String }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:1: A.hashValue is a property; the generated type is Hashable, which has a hashValue of its own, so give it another name"
    ),
    (
      "struct A {\n  var a: String\n  var `self`: String\n}",
      "OneRPC: \(fixtureFolder)Wire/A.swift:3: A.self is a property; Swift reads a value's .self as the value, so give it another name"
    ),
    (
      "struct A { var a: String; var b: String; enum CodingKeys: String, CodingKey { case a = \"x\"; case b = \"x\" } }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:1: A.a and A.b have one JSON name, \"x\""
    ),
    (
      "struct A { var next: A? }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:1: A holds A with no list between, and a Swift struct cannot hold itself; hold it in a list"
    ),
    (
      "struct A { var kids: [B]; var b: B }\nstruct B { var a: A? }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:2: B holds A holds B with no list between, and a Swift struct cannot hold itself; hold it in a list"
    ),
    (
      "struct A { var a: `class` }\nstruct `class` {}",
      "OneRPC: \(fixtureFolder)Wire/A.swift:2: a struct of the API is named `class`, a word Swift reserves; give it another name"
    ),
    (
      "struct A { var count: Int = 0 }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:1: A.count has an initial value; a missing key reads as the type's zero value, so the schema writes none"
    ),
    (
      "struct A { var api: API }\nstruct API {}",
      "OneRPC: \(fixtureFolder)Wire/A.swift:2: a struct of the API is named API, a name the generated files use; give it another name"
    ),
    (
      "struct A { var tags: [String: [String]] }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:1: A.tags has type [String: [String]], which the apps cannot read; \(typeRule)"
    ),
    (
      "struct A { var any: Any }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:1: A.any has type Any, and no struct Any is declared under \(fixtureFolder); \(typeRule)"
    ),
    (
      "struct A { var n: Int32 }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:1: A.n has type Int32, and no struct Int32 is declared under \(fixtureFolder); \(typeRule)"
    ),
    (
      "enum Kind { case a }\nstruct A { var kind: [Kind] }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:2: A.kind has type [Kind], and no struct Kind is declared under \(fixtureFolder); \(typeRule)"
    ),
    (
      "typealias Name = String\nstruct A { var name: Name }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:2: A.name has type Name, and no struct Name is declared under \(fixtureFolder); \(typeRule)"
    ),
    (
      "struct A { var pair: (Int, Int) }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:1: A.pair has type (Int, Int), which the apps cannot read; \(typeRule)"
    ),
    (
      "struct A { var name: Optional<String> }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:1: A.name has type Optional<String>, which the apps cannot read; \(typeRule)"
    ),
    (
      "struct A { var name: Swift.String }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:1: A.name has type Swift.String, which the apps cannot read; \(typeRule)"
    ),
    (
      "struct A { var name: String! }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:1: A.name has type String!, which the apps cannot read; \(typeRule)"
    ),
    (
      "struct A { var count }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:1: A.count has no type written after its own name; write it (var count: Int)"
    ),
    (
      "struct A { @Clamped var count: Int }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:1: A.count has the attribute @Clamped; a field is written var count: Type alone"
    ),
    (
      "struct A<T> { var item: String }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:1: A is generic; the apps read a struct whose every field has one type"
    ),
    (
      "struct A { lazy var name: String = \"\" }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:1: A.name is written with lazy; a field is written var name: Type, and the generated type makes it public"
    ),
    (
      "struct A {\n#if DEBUG\nvar name: String\n#endif\n}",
      "OneRPC: \(fixtureFolder)Wire/A.swift:2: A has members under #if; \(memberRule)"
    ),
    (
      "struct A { var a: String }\nextension A { init(from decoder: Decoder) throws { a = \"\" } }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:2: A is extended; a schema struct is declared in one place, its CodingKeys inside it"
    ),
    (
      "struct A { var a: String\n func encode(to encoder: Encoder) throws {} }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:2: A has the function encode; \(memberRule)"
    ),
    (
      "struct A { var a: String; typealias CodingKeys = Keys }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:1: A names its CodingKeys by a typealias; declare enum CodingKeys: String, CodingKey in the struct"
    ),
    (
      "struct A { var a: String; enum CodingKeys: Int, CodingKey { case a = 1 } }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:1: A's CodingKeys is not an enum of String raw values; write enum CodingKeys: String, CodingKey"
    ),
    (
      "import Foundation\nstruct A { var at: Date }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:2: A.at has type Date; a time is a field of type Date?, nil for no time"
    ),
    (
      "import Foundation\nstruct A { var at: Foundation.Date }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:2: A.at has type Foundation.Date, which the apps cannot read; \(typeRule)"
    ),
    (
      "import Foundation\nstruct A { var at: [Date?] }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:2: A.at has type [Date?], a list of times, which the apps cannot read; write a list of a struct that holds the Date?"
    ),
    (
      "import Foundation\nstruct A { var at: [Date]? }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:2: A.at has type [Date]?, a list of times, which the apps cannot read; write a list of a struct that holds the Date?"
    ),
    (
      "import Foundation\nstruct A { var at: Date?? }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:2: A.at has type Date??; a time is a field of type Date? with nothing more around it"
    ),
    (
      "struct A { var a: String; var b: String; enum CodingKeys: String, CodingKey { case a } }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:1: A.b has no case in A's CodingKeys, so it is not on the wire; give it a case, or take it out of the schema struct"
    ),
    (
      "struct A { var a: String; enum CodingKeys: String, CodingKey { case a; case b } }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:1: A's CodingKeys has a case b, and A has no field b"
    ),
    (
      "struct A { var a: String; enum CodingKeys: String, CodingKey { case a = \"a\\(1)\" } }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:1: A.a's case in CodingKeys has the raw value \"a\\(1)\"; write one string literal with no backslash and no interpolation"
    ),
    (
      "struct A { var a: String; enum CodingKeys: String, CodingKey { case a = \"a\\tb\" } }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:1: A.a's case in CodingKeys has the raw value \"a\\tb\"; write one string literal with no backslash and no interpolation"
    ),
    (
      "struct A { var a: String; enum CodingKeys: String, CodingKey { case a = \"$a\" } }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:1: A.a's JSON name \"$a\" is empty or holds a quote or a dollar sign, which the generated files cannot write as it is"
    ),
    (
      "struct A { var a: String; enum CodingKeys: String, CodingKey { case a = \"\" } }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:1: A.a's JSON name \"\" is empty or holds a quote or a dollar sign, which the generated files cannot write as it is"
    ),
    (
      "struct A { var long: Long }\nstruct Long {}",
      "OneRPC: \(fixtureFolder)Wire/A.swift:2: a struct of the API is named Long, a name the generated files use; give it another name"
    ),
    (
      "struct A { var a: [String: Int }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:1:31: expected ']' to end dictionary type"
    ),
    (
      "struct A { let kind: String }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:1: A.kind is written with let; a field is written var kind: Type"
    ),
    (
      "struct A { private var secret: Bool }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:1: A.secret is written with private; a field is written var secret: Type, and the generated type makes it public"
    ),
    (
      "struct A { var count: Int { didSet { print(count) } } }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:1: A.count has an observer, which the generated type would not have; write var count: Type alone"
    ),
    (
      "import Foundation\nstruct A { var at: Foundation.Date? }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:2: A.at has type Foundation.Date?, which the apps cannot read; \(typeRule)"
    ),
    (
      "struct A { var b: B }\nstruct B {\n  var a: String\n  var n: Int32\n}",
      "OneRPC: \(fixtureFolder)Wire/A.swift:4: B.n has type Int32, and no struct Int32 is declared under \(fixtureFolder); \(typeRule)"
    ),
    (
      "struct A { var count: Int { willSet { print(newValue) } } }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:1: A.count has an observer, which the generated type would not have; write var count: Type alone"
    ),
    (
      "struct A {\n  var a: String\n  private(set) var b: String\n}",
      "OneRPC: \(fixtureFolder)Wire/A.swift:3: A.b is written with private(set); a field is written var b: Type, and the generated type makes it public"
    ),
    (
      "struct A {\n  var a: String\n  let b: String\n}",
      "OneRPC: \(fixtureFolder)Wire/A.swift:3: A.b is written with let; a field is written var b: Type"
    ),
    (
      "struct A {\n  var a: String\n  var b: String = \"\"\n}",
      "OneRPC: \(fixtureFolder)Wire/A.swift:3: A.b has an initial value; a missing key reads as the type's zero value, so the schema writes none"
    ),
    (
      "struct A {\n  var a: String\n  static var b: String\n}",
      "OneRPC: \(fixtureFolder)Wire/A.swift:3: A has the static property b; \(memberRule)"
    ),
    (
      "struct A {\n  var a: String\n  var b: String { a }\n}",
      "OneRPC: \(fixtureFolder)Wire/A.swift:3: A has the computed property b; \(memberRule)"
    ),
    (
      "struct A {\n  var a: String,\n    b: Missing\n}",
      "OneRPC: \(fixtureFolder)Wire/A.swift:3: A.b has type Missing, and no struct Missing is declared under \(fixtureFolder); \(typeRule)"
    ),
    (
      "struct A {\n  var a: String\n  var a: Int\n}",
      "OneRPC: \(fixtureFolder)Wire/A.swift:3: A declares a twice"
    ),
    (
      "struct A {\n  var a: String\n  var CodingKeys: Int\n}",
      "OneRPC: \(fixtureFolder)Wire/A.swift:3: A.CodingKeys begins with a capital letter, as the types the generated files name do; begin it with a small letter, and write its JSON name in CodingKeys (case name = \"CodingKeys\")"
    ),
    (
      "struct A {\n  var a: String\n  @Clamped var b: Int\n}",
      "OneRPC: \(fixtureFolder)Wire/A.swift:3: A.b has the attribute @Clamped; a field is written var b: Type alone"
    ),
    (
      "struct A {\n  var a: String\n  var b\n}",
      "OneRPC: \(fixtureFolder)Wire/A.swift:3: A.b has no type written after its own name; write it (var b: Int)"
    ),
    (
      "struct A {\n  var a: String\n  var b: String\n  enum CodingKeys: String, CodingKey {\n    case a = \"x\"\n    case b = \"x\"\n  }\n}",
      "OneRPC: \(fixtureFolder)Wire/A.swift:6: A.a and A.b have one JSON name, \"x\""
    ),
    (
      "struct A {\n  var a: String\n  enum CodingKeys: String, CodingKey {\n    case a\n    case b\n  }\n}",
      "OneRPC: \(fixtureFolder)Wire/A.swift:5: A's CodingKeys has a case b, and A has no field b"
    ),
    (
      "struct A {\n  var a: String\n  enum CodingKeys: String, CodingKey {\n    case a = \"$\"\n  }\n}",
      "OneRPC: \(fixtureFolder)Wire/A.swift:4: A.a's JSON name \"$\" is empty or holds a quote or a dollar sign, which the generated files cannot write as it is"
    ),
    (
      "struct A {\n  var a: String\n  enum CodingKeys: String, CodingKey {\n    case a = \"\\(1)\"\n  }\n}",
      "OneRPC: \(fixtureFolder)Wire/A.swift:4: A.a's case in CodingKeys has the raw value \"\\(1)\"; write one string literal with no backslash and no interpolation"
    ),
    (
      "struct B {}\n@frozen\nstruct A<T> {}",
      "OneRPC: \(fixtureFolder)Wire/A.swift:3: A is generic; the apps read a struct whose every field has one type"
    ),
    (
      "struct A { var kind: Kind }\nstruct Kind {}\nextension A {}",
      "OneRPC: \(fixtureFolder)Wire/A.swift:3: A is extended; a schema struct is declared in one place, its CodingKeys inside it"
    ),
    (
      "struct A { var kind: Kind }\n\nstruct Kind {}\nstruct Kind {}",
      "OneRPC: \(fixtureFolder)Wire/A.swift:3: Kind is declared here and at \(fixtureFolder)Wire/A.swift:4; the apps name each type once"
    ),
    (
      "struct A { var a: String; enum CodingKeys: String, CodingKey { case a; var stringValue: String { \"x\" } } }",
      "OneRPC: \(fixtureFolder)Wire/A.swift:1: A's CodingKeys has the member `var stringValue: String`; \(keysRule)"
    ),
    (
      "struct A {\n  var a: String\n  enum CodingKeys: String, CodingKey {\n    case a\n#if DEBUG\n    case a = \"debug_a\"\n#endif\n  }\n}",
      "OneRPC: \(fixtureFolder)Wire/A.swift:5: A's CodingKeys has members under #if; \(keysRule)"
    ),
    (
      "struct A {\n  var a: String\n  enum CodingKeys: String, CodingKey {\n    case a(Int)\n  }\n}",
      "OneRPC: \(fixtureFolder)Wire/A.swift:4: A's CodingKeys has the case a with an associated value; \(keysRule)"
    ),
    (
      "struct A {\n  var a: String\n  enum CodingKeys: String, CodingKey { case a = \"x\" }\n  enum CodingKeys: String, CodingKey { case a = \"y\" }\n}",
      "OneRPC: \(fixtureFolder)Wire/A.swift:4: A declares CodingKeys twice"
    ),
    (
      "struct A {\n  var a: String\n  enum CodingKeys: String, CodingKey {\n    case a = \"x\"\n    case a = \"y\"\n  }\n}",
      "OneRPC: \(fixtureFolder)Wire/A.swift:5: A's CodingKeys declares a twice"
    ),
    (
      "struct A { var prefix: API_PATH_PREFIX }\nstruct API_PATH_PREFIX {}",
      "OneRPC: \(fixtureFolder)Wire/A.swift:2: a struct of the API is named API_PATH_PREFIX, a name the generated files use; give it another name"
    ),
    (
      "struct A { var prefix: pathPrefix }\nstruct pathPrefix {}",
      "OneRPC: \(fixtureFolder)Wire/A.swift:2: a struct of the API is named pathPrefix; a struct's name begins with a capital letter, as no name the generated files write beside it does"
    ),
  ])
  func generateRefusesWhatTheAppsCannotRead(source: String, want: String) {
    #expect(kotlin(held: ["A"], ["Wire/A.swift": source]) == want)
  }

  @Test func aFieldNamedAsASwiftKeywordHasBackticksWhereSwiftNeedsThem() throws {
    let config = withKotlin()
    let schema = [
      "ZZReach.swift": "enum Reach: SignedOut { struct Input { var a: [A] }; struct Output {} }",
      "A.swift":
        "import Foundation\nstruct A { var `in`: String; var `do`: String?; var `for`: Date?; var c: Int; var await: Bool; var `inout`: Int }",
    ]
    let written = try #require(try generate(config, schema: schema)[apiFile])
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
    ("When", "when", "`when`"), ("Get", "get", "get"),
  ])
  func aMethodNamedAsAReservedWordHasItsFunctionBetweenBackticks(
    method: String, swift: String, kotlin: String
  ) throws {
    let config = withKotlin()
    let written = try generate(
      config, schema: ["A.swift": "enum \(method): SignedIn \(emptyTypes)"])
    let swiftText = try #require(written[apiFile])
    let kotlinText = try #require(written[kotlinFile])
    #expect(
      swiftText.contains(
        "    public func \(swift)(_ input: API.\(method).Input) async throws(APICallError<Failure>) -> API.\(method).Output {\n        try await answer(to: .post(name: \"\(method)\","
      ))
    #expect(
      kotlinText.contains(
        "suspend fun ApiTransport.\(kotlin)(input: \(method).Input): \(method).Output =\n    answer(\n"
      )
    )
  }

  @Test func generateRefusesAnIncompleteConfig() {
    var noFolder = withKotlin()
    noFolder.schemaFolder = ""
    var noSwift = withKotlin()
    noSwift.swiftFolder = ""
    var inSchema = withKotlin()
    inSchema.swiftFolder = fixtureFolder
    var noSourceRoot = withKotlin()
    noSourceRoot.kotlin?.sourceRoot = ""
    var noPackage = withKotlin()
    noPackage.kotlin?.package = ""
    let noSwiftRefusal =
      "OneRPC: swiftFolder is \"\"; write the folder API.generated.swift goes to, \"Sources/API/\""
    #expect(
      refusal(of: noFolder)
        == "OneRPC: schemaFolder is \"\"; write the schema's folder, \"Schema/\"")
    #expect(refusal(of: noSwift) == noSwiftRefusal)
    #expect(
      refusal(of: noSourceRoot)
        == "OneRPC: kotlin.sourceRoot is \"\"; write the Kotlin source root, \"android/app/src/main/java/\""
    )
    #expect(
      refusal(of: noPackage)
        == "OneRPC: kotlin.package is \"\"; write the package Api.generated.kt declares, \"app.api\""
    )
    #expect(
      refusal(of: inSchema)
        == "OneRPC: swiftFolder \"\(fixtureFolder)\" is inside schemaFolder \"\(fixtureFolder)\", where its file would be read as schema; write a folder the server and the apps compile"
    )
    var missing = withKotlin()
    missing.schemaFolder = "Missing/"
    #expect {
      _ = try generate(missing, root: root)
    } throws: { error in
      "\(error)"
        == "OneRPC: schemaFolder \"Missing/\" is no folder under root \(root.path); write the schema's folder relative to root"
    }
    var missingAndNoSwift = missing
    missingAndNoSwift.swiftFolder = ""
    #expect {
      _ = try generate(missingAndNoSwift, root: root)
    } throws: { error in
      "\(error)" == noSwiftRefusal
    }
    var noSlash = withKotlin()
    noSlash.schemaFolder = "Schema"
    #expect(
      refusal(of: noSlash)
        == "OneRPC: schemaFolder \"Schema\" does not end in /; write the schema's folder, \"Schema/\""
    )
    var dotted = withKotlin()
    dotted.swiftFolder = "./" + fixtureFolder
    #expect(
      refusal(of: dotted)
        == "OneRPC: swiftFolder \"./\(fixtureFolder)\" is inside schemaFolder \"\(fixtureFolder)\", where its file would be read as schema; write a folder the server and the apps compile"
    )
  }

  @Test func aServerWritesItsFileBesideTheOthersAndNilWritesNone() throws {
    let schema = [
      "A.swift": "enum PutNote: SignedIn \(emptyTypes)\nenum ListShelves: SignedOut \(emptyTypes)"
    ]
    var config = withKotlin()
    #expect(try generate(config, schema: schema).keys.sorted() == [kotlinFile, apiFile])
    config.server = Server(folder: "Sources/Server/", apiModule: "NotesAPI")
    let files = try generate(config, schema: schema)
    #expect(files.keys.sorted() == [serverFile, kotlinFile, apiFile])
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
        == "OneRPC: pathPrefix \"\(prefix)\" is written \"\(written)\": relative to the server's base URL, each folder ending in a slash"
    )
  }

  @Test(arguments: [("v\"1/", "v\"1"), ("a/../b/", ".."), ("./", "."), ("v 1/", "v 1")])
  func generateRefusesAPathPrefixWithAFolderThatIsNoName(prefix: String, folder: String) {
    var config = withKotlin()
    config.pathPrefix = prefix
    #expect(
      refusal(of: config)
        == "OneRPC: pathPrefix \"\(prefix)\" has the folder \"\(folder)\"; a folder of it is letters, digits, - _ and ."
    )
  }

  private static let methodRule =
    "a method is written enum Name: SignedIn (or : SignedOut, or : Get), and holds struct Input and struct Output, nothing else"

  private static let whoCalls =
    "a method says who calls it, enum Put: SignedIn (or : SignedOut, or : Get)"

  private static let methodsOwn =
    "a method or a method's own Input or Output, which no field holds; declare the struct two methods hold outside them"

  private static let inheritsNothing =
    "a schema struct inherits nothing, and one struct at a file's top level is written : Error, the API's error body"

  @Test(arguments: [
    (
      "struct A {}",
      "OneRPC: no method is declared under \(fixtureFolder); a method is written enum Name: SignedIn { struct Input { … }; struct Output { … } }, or SignedOut, or Get with an Output alone"
    ),
    (
      "enum Put { struct Input {}; struct Output {} }",
      "OneRPC: \(fixtureFolder)A.swift:1: Put is written enum Put; \(whoCalls)"
    ),
    (
      "\nenum Put: String { case a }",
      "OneRPC: \(fixtureFolder)A.swift:2: Put is written enum Put: String; \(whoCalls)"
    ),
    (
      "enum Put: SignedIn, Get \(emptyTypes)",
      "OneRPC: \(fixtureFolder)A.swift:1: Put is written enum Put: SignedIn, Get; \(whoCalls)"
    ),
    (
      "enum Put: SignedIn { struct Input {} }",
      "OneRPC: \(fixtureFolder)A.swift:1: Put declares no struct Output; a method's answer is written struct Output { … } inside it, with no fields when it answers nothing"
    ),
    (
      "enum Put: SignedOut { struct Output {} }",
      "OneRPC: \(fixtureFolder)A.swift:1: Put declares no struct Input; what a method takes is written struct Input { … } inside it, with no fields when it takes nothing"
    ),
    (
      "enum Put: Get {\n  struct Input {}\n  struct Output {}\n}",
      "OneRPC: \(fixtureFolder)A.swift:2: Put is a Get, which is sent with no body, and declares struct Input; take the Input out, or write enum Put: SignedOut"
    ),
    (
      "enum Put: SignedIn {\n  struct Input {}\n  struct Output {}\n  struct Extra {}\n}",
      "OneRPC: \(fixtureFolder)A.swift:4: Put has the struct Extra; \(methodRule); declare Extra outside the method"
    ),
    (
      "enum Put: SignedIn {\n  case draft\n  struct Input {}\n  struct Output {}\n}",
      "OneRPC: \(fixtureFolder)A.swift:2: Put has a case; \(methodRule)"
    ),
    (
      "enum Put: SignedIn {\n  struct Input {}\n  struct Input {}\n  struct Output {}\n}",
      "OneRPC: \(fixtureFolder)A.swift:3: Put declares Input twice"
    ),
    (
      "enum Put<T>: SignedIn \(emptyTypes)",
      "OneRPC: \(fixtureFolder)A.swift:1: Put is generic; \(methodRule)"
    ),
    (
      "enum Put: SignedIn \(emptyTypes)\nenum Put: SignedOut \(emptyTypes)",
      "OneRPC: \(fixtureFolder)A.swift:1: the method Put is declared here and at \(fixtureFolder)A.swift:2; the apps name each method once"
    ),
    (
      "enum put: SignedIn \(emptyTypes)",
      "OneRPC: \(fixtureFolder)A.swift:1: a method is named put; a method's name begins with a capital letter, as its path and its types are written"
    ),
    (
      "enum API: SignedIn \(emptyTypes)",
      "OneRPC: \(fixtureFolder)A.swift:1: a method is named API, a name the generated files use; give it another name"
    ),
    (
      "enum `Self`: SignedIn \(emptyTypes)",
      "OneRPC: \(fixtureFolder)A.swift:1: a method is named `Self`, a word Swift reserves; give it another name"
    ),
    (
      "struct Put {}\nenum Put: SignedIn { struct Input { var p: [Put] }; struct Output {} }",
      "OneRPC: \(fixtureFolder)A.swift:2: Put is a method here and a struct at \(fixtureFolder)A.swift:1; the generated files hold both under one name, so give one another name"
    ),
    (
      "enum Put: SignedIn {\n  struct Input: Error {}\n  struct Output {}\n}",
      "OneRPC: \(fixtureFolder)A.swift:2: Put.Input is written : Error; \(inheritsNothing)"
    ),
    (
      "struct A: Error {}\nstruct B: Error {}\nenum Put: SignedIn \(emptyTypes)",
      "OneRPC: \(fixtureFolder)A.swift:1: A is written : Error here and another struct at \(fixtureFolder)A.swift:2; the API has one error body"
    ),
    (
      "enum Put: SignedIn { struct Input { var o: Put.Output }; struct Output {} }",
      "OneRPC: \(fixtureFolder)A.swift:1: Put.Input.o has type Put.Output, \(methodsOwn)"
    ),
    (
      "enum Put: SignedIn { struct Input { var o: Output }; struct Output {} }",
      "OneRPC: \(fixtureFolder)A.swift:1: Put.Input.o has type Output, \(methodsOwn)"
    ),
    (
      "enum Put: SignedIn { struct Input { var next: [Put] }; struct Output {} }",
      "OneRPC: \(fixtureFolder)A.swift:1: Put.Input.next has type [Put], \(methodsOwn)"
    ),
    (
      "enum Put: SignedIn \(emptyTypes)\nextension Put.Input { enum CodingKeys: String, CodingKey { case a } }",
      "OneRPC: \(fixtureFolder)A.swift:2: Put.Input is extended; a method and its Input and Output are declared in one place, a CodingKeys inside its struct"
    ),
    (
      "enum Put: SignedIn \(emptyTypes)\n\nextension Put {}",
      "OneRPC: \(fixtureFolder)A.swift:3: Put is extended; a method and its Input and Output are declared in one place, a CodingKeys inside its struct"
    ),
    (
      "enum Café: SignedIn \(emptyTypes)",
      "OneRPC: \(fixtureFolder)A.swift:1: a method is named Café; its name is its path, so it is ASCII letters, digits and _"
    ),
    (
      "enum Scope {\n  enum Put: SignedIn \(emptyTypes)\n}",
      "OneRPC: \(fixtureFolder)A.swift:2: Put is declared inside another declaration; a method is an enum at a file's top level"
    ),
    (
      "struct Put: SignedIn { var a: String }",
      "OneRPC: \(fixtureFolder)A.swift:1: Put is a struct written : SignedIn; a method is an enum, enum Put: SignedIn (or : SignedOut, or : Get)"
    ),
    (
      "struct E: Swift.Error {}\nenum Put: SignedIn \(emptyTypes)",
      "OneRPC: \(fixtureFolder)A.swift:1: E is written : Swift.Error; \(inheritsNothing)"
    ),
    (
      "struct A: Codable {}\nenum Put: SignedIn { struct Input { var a: [A] }; struct Output {} }",
      "OneRPC: \(fixtureFolder)A.swift:1: A is written : Codable; \(inheritsNothing)"
    ),
    (
      "enum Put: SignedIn {\n  struct Input {\n    struct Body: Error {}\n    var b: [Body]\n  }\n  struct Output {}\n}",
      "OneRPC: \(fixtureFolder)A.swift:3: Body is written : Error; \(inheritsNothing)"
    ),
  ])
  func generateRefusesAMethodThatIsNotWrittenAsOne(source: String, want: String) {
    #expect(refusal(of: withKotlin(), schema: ["A.swift": source]) == want)
  }

  @Test func aMethodsTypesAreWrittenInsideItAndAStructTheyHoldBesideIt() throws {
    let source = """
      struct Note { var id: String }
      struct Refused: Error { var code: String }
      enum PutNote: SignedIn {
        struct Input { var note: Note }
        struct Output {}
      }
      """
    let written = try generate(withKotlin(), schema: ["A.swift": source], errorBody: false)
    let swift = try #require(written[apiFile])
    let kotlin = try #require(written[kotlinFile])
    let nested = """
          public enum PutNote {
              public struct Input: Codable, Hashable, Sendable {
                  public var note: Note

                  public init(
                      note: Note = .init()
                  ) {
                      self.note = note
                  }

                  enum CodingKeys: String, CodingKey {
                      case note = "note"
                  }
              }

              public struct Output: Codable, Hashable, Sendable {
                  public init() {}
              }
          }

      """
    #expect(swift.contains(nested), "the Swift file is\n\(swift)")
    for want in [
      "    public struct Note: Codable, Hashable, Sendable {\n",
      "    public struct Refused: Codable, Hashable, Sendable {\n",
      "extension API.PutNote.Input {\n",
      "            note: c.decodeIfPresent(API.Note.self, forKey: .note) ?? .init()\n",
    ] {
      #expect(swift.contains(want), "the Swift file is\n\(swift)")
    }
    let object = """
      object PutNote {
        @Serializable
        data class Input(
            @SerialName("note") val note: Note = Note(),
        )

        @Serializable data object Output
      }

      """
    #expect(kotlin.contains(object), "the Kotlin file is\n\(kotlin)")
    #expect(kotlin.contains("\n@Serializable\ndata class Refused(\n"))
  }

  @Test func theStructWrittenErrorIsWhatAClientThrowsAndWhatAServersFailureGives() throws {
    var config = withKotlin()
    config.server = Server(folder: "Sources/Server/", apiModule: "API")
    let source = "struct Refused: Error { var code: String }\nenum Put: SignedIn \(emptyTypes)"
    let written = try generate(config, schema: ["A.swift": source], errorBody: false)
    for (file, want) in [
      (apiFile, "    case refused(method: String, status: Int, error: API.Refused)\n"),
      (kotlinFile, "class ApiRefused(val method: String, val status: Int, val error: Refused) :\n"),
      (kotlinFile, "private val apiErrorBodySerializer = Refused.serializer()\n"),
      (serverFile, "    var body: API.Refused { get }\n"),
      (serverFile, "    static func body(of unanswered: APIUnanswered) -> API.Refused\n"),
    ] {
      let text = try #require(written[file])
      #expect(text.contains(want), "\(file) is\n\(text)")
    }
  }

  @Test func aSchemaWithNoErrorBodyIsRefused() {
    #expect(
      refusal(of: withKotlin(), schema: ["A.swift": "enum Put: SignedIn \(emptyTypes)"])
        == "OneRPC: no error body is declared under \(fixtureFolder); what a response of another status than 200 holds is one struct at a file's top level written : Error, struct Refused: Error { var code: String }"
    )
  }

  @Test func anErrorBodyWithNoFieldIsRefusedAndSoIsOneWrittenAsAnEnum() {
    #expect(
      refusal(
        of: withKotlin(),
        schema: ["A.swift": "struct E: Error {}\nenum Put: SignedIn \(emptyTypes)"])
        == "OneRPC: \(fixtureFolder)A.swift:1: E is the error body and has no field; give it one, var code: String, so a body that is no JSON object is not read as it"
    )
    #expect(
      refusal(
        of: withKotlin(),
        schema: ["A.swift": "enum E: Error { case gone }\nenum Put: SignedIn \(emptyTypes)"])
        == "OneRPC: \(fixtureFolder)A.swift:1: E is an enum written : Error; the error body is a struct, struct E: Error { var code: String }"
    )
  }

  @Test func anErrorBodyNamedAsAKotlinTypeParameterIsReadByItsOwnSerializer() throws {
    let source = "struct O: Error { var code: String }\nenum Put: SignedIn \(emptyTypes)"
    let written = try generate(withKotlin(), schema: ["A.swift": source], errorBody: false)
    let kotlin = try #require(written[kotlinFile])
    #expect(
      kotlin.contains("\nprivate val apiErrorBodySerializer = O.serializer()\n"),
      "the Kotlin file is\n\(kotlin)")
    #expect(kotlin.components(separatedBy: "O.serializer()").count == 2)
  }

  @Test func anEmptyPathPrefixIsTaken() throws {
    var config = withKotlin()
    config.pathPrefix = ""
    let swift = try #require(try generate(config, root: root)[apiFile])
    #expect(swift.contains("public static let pathPrefix = \"\"\n"))
  }

  @Test func theGeneratedFilesHoldThePathPrefixAsTheConfigWritesIt() throws {
    let written = try generate(withKotlin(), root: root)
    #expect(
      try #require(written[apiFile]).contains(
        "public static let pathPrefix = \"v1/\"\n"))
    #expect(try #require(written[kotlinFile]).contains("const val API_PATH_PREFIX = \"v1/\"\n"))
  }

  @Test func generateRefusesAPackageThatIsNoName() {
    var badPackage = withKotlin()
    badPackage.kotlin?.package = "app-api.1x"
    var reserved = withKotlin()
    reserved.kotlin?.package = "app.in"
    #expect(
      refusal(of: badPackage)
        == "OneRPC: kotlin.package \"app-api.1x\" is not names joined by dots, \"app.api\", each a letter then letters, digits and _, and no word Kotlin reserves"
    )
    #expect(
      refusal(of: reserved)
        == "OneRPC: kotlin.package \"app.in\" is not names joined by dots, \"app.api\", each a letter then letters, digits and _, and no word Kotlin reserves"
    )
  }

  @Test func writePutsTheThreeFilesAtTheirFixedNamesAndTheKotlinFileUnderItsPackagesFolders()
    throws
  {
    var config = withKotlin()
    config.kotlin = Kotlin(sourceRoot: "android/src/", package: "com.example.api")
    config.server = Server(folder: "Sources/Server/", apiModule: "API")
    let folder = FileManager.default.temporaryDirectory.appending(
      path: "OneRPC-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let sources = folder.appending(path: fixtureFolder)
    try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
    try Data(try fixture().utf8).write(to: sources.appending(path: "Wire.swift"))
    try write(config, root: folder)
    let written = try FileManager.default.subpathsOfDirectory(atPath: folder.path)
      .filter { $0.contains(".generated.") }.sorted()
    #expect(
      written == [
        "Sources/Server/API.server.generated.swift",
        "android/src/com/example/api/Api.generated.kt",
        "ios/App/API.generated.swift",
      ])
    let kotlin = try String(
      contentsOf: folder.appending(path: "android/src/com/example/api/Api.generated.kt"),
      encoding: .utf8)
    #expect(kotlin.contains("\npackage com.example.api\n"))
  }

  @Test func writeLeavesAHandWrittenFileOfTheSwiftFolderAsItIs() throws {
    let config = withKotlin()
    let folder = FileManager.default.temporaryDirectory.appending(
      path: "OneRPC-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let sources = folder.appending(path: fixtureFolder)
    try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
    try Data(try fixture().utf8).write(to: sources.appending(path: "Wire.swift"))
    let handWritten = folder.appending(path: "ios/App/Placeholder.swift")
    try FileManager.default.createDirectory(
      at: handWritten.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("// written by hand\n".utf8).write(to: handWritten)
    try write(config, root: folder)
    #expect(try String(contentsOf: handWritten, encoding: .utf8) == "// written by hand\n")
    #expect(FileManager.default.fileExists(atPath: folder.appending(path: apiFile).path))
  }

  @Test func staleFilesNamesAMissingFileAndOneThatDiffers() throws {
    let config = withKotlin()
    let folder = FileManager.default.temporaryDirectory.appending(
      path: "OneRPC-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let sources = folder.appending(path: fixtureFolder + "Deep")
    try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
    try Data(try fixture().utf8).write(to: sources.appending(path: "Wire.swift"))
    try Data("this is no Swift {".utf8).write(to: sources.appending(path: "notes.txt"))
    #expect(try staleFiles(config, root: folder) == [kotlinFile, apiFile])
    try write(config, root: folder)
    #expect(try staleFiles(config, root: folder) == [])
    try Data("// edited by hand\n".utf8).write(to: folder.appending(path: kotlinFile))
    #expect(try staleFiles(config, root: folder) == [kotlinFile])
    var swift = try Data(contentsOf: folder.appending(path: apiFile))
    swift[swift.count - 2] = UInt8(ascii: "!")
    try swift.write(to: folder.appending(path: apiFile))
    #expect(try staleFiles(config, root: folder) == [kotlinFile, apiFile])
  }

  @Test func aSchemaFileThatIsNotUTF8IsRefusedByItsPath() throws {
    let folder = FileManager.default.temporaryDirectory.appending(
      path: "OneRPC-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let sources = folder.appending(path: fixtureFolder)
    try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
    try Data([0xFF, 0xFE, 0x41]).write(to: sources.appending(path: "Bad.swift"))
    #expect {
      _ = try generate(withKotlin(), root: folder)
    } throws: { error in
      "\(error)" == "OneRPC: \(fixtureFolder)Bad.swift:1: the file is not UTF-8 text"
    }
  }

  @Test func aSchemaFolderThatIsAFileIsRefusedAsNoFolder() throws {
    let folder = FileManager.default.temporaryDirectory.appending(
      path: "OneRPC-\(UUID().uuidString)")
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
        == "OneRPC: schemaFolder \"\(fixtureFolder)\" is no folder under root \(folder.path); write the schema's folder relative to root"
    )
  }

  @Test func ofSeveralFilesThatAreNotUTF8TheFirstByItsPathIsNamed() throws {
    let folder = FileManager.default.temporaryDirectory.appending(
      path: "OneRPC-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let sources = folder.appending(path: fixtureFolder)
    try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
    for number in 10..<50 {
      try Data([0xFF, 0xFE, 0x41]).write(to: sources.appending(path: "Bad\(number).swift"))
    }
    #expect {
      _ = try generate(withKotlin(), root: folder)
    } throws: { error in
      "\(error)" == "OneRPC: \(fixtureFolder)Bad10.swift:1: the file is not UTF-8 text"
    }
  }

  @Test func aFolderNamedAsASwiftFileIsReadForTheFilesUnderIt() {
    let written = kotlin(held: ["A"], ["Wire.swift/A.swift": "struct A { var a: String }"])
    #expect(fields(of: "A", in: written) == "    @SerialName(\"a\") val a: String = \"\",\n")
  }

  @Test func aGeneratedFileMayBeOutsideRoot() throws {
    var config = withKotlin()
    config.kotlin?.sourceRoot = "../android/"
    let folder = FileManager.default.temporaryDirectory.appending(
      path: "OneRPC-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let packageRoot = folder.appending(path: "server")
    let sources = packageRoot.appending(path: fixtureFolder)
    try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
    try Data(try fixture().utf8).write(to: sources.appending(path: "Wire.swift"))
    try write(config, root: packageRoot)
    #expect(
      FileManager.default.fileExists(
        atPath: folder.appending(path: "android/app/api/Api.generated.kt").path))
    #expect(try staleFiles(config, root: packageRoot) == [])
    try FileManager.default.removeItem(at: folder.appending(path: "android"))
    #expect(try staleFiles(config, root: packageRoot) == ["../android/app/api/Api.generated.kt"])
  }

  private func fixture() throws -> String {
    try String(contentsOf: root.appending(path: fixtureFolder + "Wire.swift"), encoding: .utf8)
  }
}
