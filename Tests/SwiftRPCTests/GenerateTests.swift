import Foundation
import Testing

@testable import SwiftRPC

private let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
  .deletingLastPathComponent()
  .deletingLastPathComponent()

private let fixtureDir = "Tests/SwiftRPCTests/Fixtures/"

private let kotlinFile = "android/app/src/main/java/app/api/Api.generated.kt"

private func withKotlin() -> Config {
  Config(
    methods: [
      Method(name: "PutNote", input: "PutNoteInput", output: "PutNoteOutput"),
      Method(name: "ListShelves", input: "ListShelvesInput", output: "ListShelvesOutput"),
    ],
    types: ["Extra", "ErrorBody"], pathPrefix: "/v1/", schemaDir: fixtureDir,
    swiftFile: "ios/App/API.generated.swift", kotlin: Kotlin(file: kotlinFile, package: "app.api"))
}

/// The Kotlin of the sources given, the roots named being the API's only types; its refusal's words when refused.
private func kotlin(roots: [String], _ sources: [String: String]) -> String {
  var config = withKotlin()
  config.methods = []
  config.types = roots
  do {
    return try generate(config, sources: sources)[kotlinFile] ?? "no Kotlin file"
  } catch {
    return error.description
  }
}

/// The lines of a Kotlin file that declare the struct's fields, one string.
private func fields(of name: String, in kotlin: String) -> String {
  guard let start = kotlin.range(of: "data class \(name)(\n"),
    let end = kotlin.range(of: ")\n", range: start.upperBound..<kotlin.endIndex)
  else { return "no data class \(name)" }
  return String(kotlin[start.upperBound..<end.lowerBound])
}

struct GenerateTests {
  /// A method is a POST with its input unless it is a Get, which takes no input; the transport has `get` only when
  /// a method is one.
  @Test func aGetMethodHasAClientFunctionWithNoInput() throws {
    var config = withKotlin()
    config.kotlin = nil
    let post = try #require(try generate(config, root: root)[config.swiftFile])
    config.methods[1].isGet = true
    let get = try #require(try generate(config, root: root)[config.swiftFile])
    let listByPost =
      "    public func listShelves(_ input: API.ListShelvesInput) async throws -> API.ListShelvesOutput {\n        try await call(\"ListShelves\", input)\n"
    let listByGet =
      "    public func listShelves() async throws -> API.ListShelvesOutput {\n        try await get(\"ListShelves\")\n"
    let put =
      "    public func putNote(_ input: API.PutNoteInput) async throws -> API.PutNoteOutput {\n        try await call(\"PutNote\", input)\n"
    let getRequirement =
      "    func get<Output: Decodable & Sendable>(_ method: String) async throws -> Output\n"
    let postOnly =
      "/// Sends one call: POST path + method with the input as JSON. A refusal\n/// throws; the conforming client decides the error type.\npublic protocol APITransport: Sendable {\n"
    #expect(post.contains(listByPost))
    #expect(post.contains(put))
    #expect(post.contains(postOnly))
    #expect(!post.contains("func get<"))
    #expect(get.contains(listByGet))
    #expect(get.contains(put))
    #expect(get.contains(getRequirement))
    #expect(!get.contains(listByPost))
    #expect(!get.contains(postOnly))
    // with no Kotlin in the Config, the Swift file is all generate writes
    #expect(try generate(config, root: root).keys.sorted() == [config.swiftFile])
  }

  /// A missing or null key reads as the type's zero value, spelled here for each type in both languages.
  @Test func aMissingKeyReadsAsTheZeroValueOfItsType() throws {
    var config = withKotlin()
    config.methods = []
    config.types = ["A"]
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
    let written = try generate(config, sources: schema)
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

  /// Each generated file opens by naming the generator, its source and where its wire format is tested.
  @Test func everyGeneratedFileSaysWhereItsWireFormatIsTested() throws {
    let header = """
      // Code generated by swift-rpc from \(fixtureDir). DO NOT EDIT.
      // The wire format of these types (JSON names, defaults for missing keys, number precision, times) is tested
      // in github.com/newlix/swift-rpc on every shape it writes; a test of it here repeats that.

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
    config.types = ["ErrorBody", "Extra"]
    let swift = try #require(try generate(config, root: root)[config.swiftFile])
    for timeCode in ["func time(forKey", "encode(time:", "encode(to encoder", "Date"] {
      #expect(!swift.contains(timeCode), "\(timeCode)")
    }
  }

  /// A stored instance property is a field, whatever its access, its `let` or its observers, and by the name its
  /// backticks hold.
  @Test func aStoredPropertyIsAFieldWhateverItsAccessAndObservers() {
    let source = """
      struct Card {
        var title: String
        private var secret: Bool
        let kind: String
        var count: Int { didSet { print(count) } }
        var total: Int64 { willSet { print(newValue) } }
        var `in`: String
      }
      """
    let want = """
          @SerialName("title") val title: String = "",
          @SerialName("secret") val secret: Boolean = false,
          @SerialName("kind") val kind: String = "",
          @SerialName("count") val count: Long = 0L,
          @SerialName("total") val total: Long = 0L,
          @SerialName("in") val `in`: String = "",

      """
    #expect(fields(of: "Card", in: kotlin(roots: ["Card"], ["A.swift": source])) == want)
  }

  /// With no CodingKeys a field's JSON name is the property's own, letter for letter: no case is changed.
  @Test func aFieldsJSONNameIsItsPropertysNameLetterForLetter() throws {
    var config = withKotlin()
    config.methods = []
    config.types = ["A"]
    let source = "struct A { var createdAt: String; var URLPath: String; var page_size: Int }"
    let written = try generate(config, sources: ["A.swift": source])
    let want = """
          @SerialName("createdAt") val createdAt: String = "",
          @SerialName("URLPath") val URLPath: String = "",
          @SerialName("page_size") val page_size: Long = 0L,

      """
    #expect(fields(of: "A", in: try #require(written[kotlinFile])) == want)
    let swift = try #require(written[config.swiftFile])
    for line in [
      "            case createdAt = \"createdAt\"\n", "            case URLPath = \"URLPath\"\n",
      "            case page_size = \"page_size\"\n",
    ] {
      #expect(swift.contains(line), "the Swift file has no \(line)")
    }
  }

  /// A struct declared inside another type or in a subfolder is found by its own name, and a Kotlin hard keyword is
  /// written between backticks.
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

  /// Two structs of one name are refused when the API reaches the name, and not for a helper it never reaches.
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
        == "swift-rpc: A is declared at Wire/A.swift:1 and at Wire/B.swift:3; the apps name each type once"
    )
  }

  private static let holds =
    "a schema struct holds stored properties, a CodingKeys enum and nested structs, nothing else"

  private static let read =
    "the apps read String, Bool, Int, Int64, Double, Date?, T?, [T] and the structs declared there, each written so"

  /// Each refusal names the type and the field: the shapes no app reads, what syntax alone cannot resolve (a name
  /// that is no struct of the sources), and a struct whose JSON is not what its stored properties say.
  @Test(arguments: [
    (
      "struct A { var a: String\n init(a: String) { self.a = a } }",
      "swift-rpc: A has an init; \(holds)"
    ),
    (
      "struct A { var a: String; var shout: String { a } }",
      "swift-rpc: A has the computed property shout; \(holds)"
    ),
    (
      "struct A { var a: String; static let limit: Int = 1 }",
      "swift-rpc: A has the static property limit; \(holds)"
    ),
    (
      "struct A { var a: String; enum Kind { case a } }",
      "swift-rpc: A has the member `enum Kind`; \(holds)"
    ),
    (
      "struct A { var a: String; var a: Int }",
      "swift-rpc: A declares a twice"
    ),
    (
      "struct A { var CodingKeys: String }",
      "swift-rpc: A.CodingKeys is a property; the generated type's CodingKeys has that name, so give it another"
    ),
    (
      "struct A { var a: String; var b: String; enum CodingKeys: String, CodingKey { case a = \"x\"; case b = \"x\" } }",
      "swift-rpc: A.a and A.b have one JSON name, \"x\""
    ),
    (
      "struct A { var next: A? }",
      "swift-rpc: A holds A with no list between, and a Swift struct cannot hold itself; hold it in a list"
    ),
    (
      "struct A { var kids: [B]; var b: B }\nstruct B { var a: A? }",
      "swift-rpc: B holds A holds B with no list between, and a Swift struct cannot hold itself; hold it in a list"
    ),
    (
      "struct A { var a: `class` }\nstruct `class` {}",
      "swift-rpc: a struct of the API is named `class` (Wire/A.swift:2), a word Swift reserves; give it another name"
    ),
    (
      "struct A { var count: Int = 0 }",
      "swift-rpc: A gives count an initial value; a missing key reads as the type's zero value, so the schema writes none"
    ),
    (
      "struct A { var api: API }\nstruct API {}",
      "swift-rpc: a struct of the API is named API (Wire/A.swift:2), the name of a type the apps' code uses; give it another name"
    ),
    (
      "struct A { var tags: [String: [String]] }",
      "swift-rpc: A.tags has type [String: [String]], which the apps cannot read; \(read)"
    ),
    (
      "struct A { var any: Any }",
      "swift-rpc: A.any has type Any, and Any is not a struct declared under \(fixtureDir); \(read)"
    ),
    (
      "struct A { var n: Int32 }",
      "swift-rpc: A.n has type Int32, and Int32 is not a struct declared under \(fixtureDir); \(read)"
    ),
    (
      "enum Kind { case a }\nstruct A { var kind: [Kind] }",
      "swift-rpc: A.kind has type [Kind], and Kind is not a struct declared under \(fixtureDir); \(read)"
    ),
    (
      "typealias Name = String\nstruct A { var name: Name }",
      "swift-rpc: A.name has type Name, and Name is not a struct declared under \(fixtureDir); \(read)"
    ),
    (
      "struct A { var pair: (Int, Int) }",
      "swift-rpc: A.pair has type (Int, Int), which the apps cannot read; \(read)"
    ),
    (
      "struct A { var name: Optional<String> }",
      "swift-rpc: A.name has type Optional<String>, which the apps cannot read; \(read)"
    ),
    (
      "struct A { var name: Swift.String }",
      "swift-rpc: A.name has type Swift.String, which the apps cannot read; \(read)"
    ),
    (
      "struct A { var name: String! }",
      "swift-rpc: A.name has type String!, which the apps cannot read; \(read)"
    ),
    (
      "struct A { var count }",
      "swift-rpc: A.count has no type written after its own name; write it (var count: Int)"
    ),
    (
      "struct A { @Clamped var count: Int }",
      "swift-rpc: A.count has the attribute @Clamped; the apps read a plain stored property"
    ),
    (
      "struct A<T> { var item: String }",
      "swift-rpc: A is generic; the apps read a struct whose every field has one type"
    ),
    (
      "struct A { lazy var name: String = \"\" }",
      "swift-rpc: A has the lazy property name; \(holds)"
    ),
    (
      "struct A {\n#if DEBUG\nvar name: String\n#endif\n}",
      "swift-rpc: A has members under #if; \(holds)"
    ),
    (
      "struct A { var a: String }\nextension A { init(from decoder: Decoder) throws { a = \"\" } }",
      "swift-rpc: A is extended at Wire/A.swift:2; a schema struct is declared in one place, its CodingKeys inside it"
    ),
    (
      "struct A { var a: String\n func encode(to encoder: Encoder) throws {} }",
      "swift-rpc: A has the function encode; \(holds)"
    ),
    (
      "struct A { var a: String; typealias CodingKeys = Keys }",
      "swift-rpc: A names its CodingKeys by a typealias; declare enum CodingKeys: String, CodingKey in the struct"
    ),
    (
      "struct A { var a: String; enum CodingKeys: Int, CodingKey { case a = 1 } }",
      "swift-rpc: A's CodingKeys is not an enum of String raw values; write enum CodingKeys: String, CodingKey"
    ),
    (
      "import Foundation\nstruct A { var at: Date }",
      "swift-rpc: A.at has type Date; a time is a field of type Date?, nil for no time"
    ),
    (
      "import Foundation\nstruct A { var at: Foundation.Date }",
      "swift-rpc: A.at has type Foundation.Date; a time is a field of type Date?, nil for no time"
    ),
    (
      "import Foundation\nstruct A { var at: [Date?] }",
      "swift-rpc: A.at has type [Date?], a list of times, which no app has read; a list of a struct that holds the Date? is read"
    ),
    (
      "import Foundation\nstruct A { var at: [Date]? }",
      "swift-rpc: A.at has type [Date]?, a list of times, which no app has read; a list of a struct that holds the Date? is read"
    ),
    (
      "import Foundation\nstruct A { var at: Date?? }",
      "swift-rpc: A.at has type Date??; a time is a field of type Date? with nothing more around it"
    ),
    (
      "struct A { var a: String; var b: String; enum CodingKeys: String, CodingKey { case a } }",
      "swift-rpc: A.b has no case in A's CodingKeys, so it is not on the wire; give it a case, or move it out of the wire type"
    ),
    (
      "struct A { var a: String; enum CodingKeys: String, CodingKey { case a; case b } }",
      "swift-rpc: A's CodingKeys has a case b, and A has no such stored property"
    ),
    (
      "struct A { var a: String; enum CodingKeys: String, CodingKey { case a = \"a\\(1)\" } }",
      "swift-rpc: A.a's case in CodingKeys has a raw value that is not one plain string"
    ),
    (
      "struct A { var a: String; enum CodingKeys: String, CodingKey { case a = \"a\\tb\" } }",
      "swift-rpc: A.a's case in CodingKeys has a raw value that is not one plain string"
    ),
    (
      "struct A { var a: String; enum CodingKeys: String, CodingKey { case a = \"$a\" } }",
      "swift-rpc: A.a's JSON name \"$a\" is empty or holds a quote or a dollar sign, which the generated files cannot write as it is"
    ),
    (
      "struct A { var a: String; enum CodingKeys: String, CodingKey { case a = \"\" } }",
      "swift-rpc: A.a's JSON name \"\" is empty or holds a quote or a dollar sign, which the generated files cannot write as it is"
    ),
    (
      "struct A { var long: Long }\nstruct Long {}",
      "swift-rpc: a struct of the API is named Long (Wire/A.swift:2), the name of a type the apps' code uses; give it another name"
    ),
    ("struct A { var a: [String: Int }", "swift-rpc: Wire/A.swift does not parse as Swift"),
    (
      "struct B { var a: String }",
      "swift-rpc: the root A is not a struct declared under \(fixtureDir)"
    ),
  ])
  func generateRefusesWhatTheAppsCannotRead(source: String, want: String) {
    #expect(kotlin(roots: ["A"], ["Wire/A.swift": source]) == want)
  }

  /// A name the schema writes between backticks is written so wherever the Swift file names the property.
  @Test func aSwiftKeywordKeepsItsBackticksInTheSwiftFile() throws {
    var config = withKotlin()
    config.methods = []
    config.types = ["A"]
    let schema = [
      "A.swift":
        "import Foundation\nstruct A { var `in`: String; var `do`: String?; var `for`: Date?; var c: Int }"
    ]
    let written = try #require(try generate(config, sources: schema)[config.swiftFile])
    for line in [
      "        public var `in`: String\n", "            `in`: String = \"\",\n",
      "            self.`in` = `in`\n",
      "            case `in` = \"in\"\n",
      "            `in`: c.decodeIfPresent(String.self, forKey: .`in`) ?? \"\",\n",
      "        try c.encode(self.`in`, forKey: .`in`)\n",
      "        try c.encodeIfPresent(self.`do`, forKey: .`do`)\n",
      "        try c.encode(time: self.`for`, forKey: .`for`)\n",
      "        try c.encode(self.c, forKey: .c)\n",
    ] {
      #expect(written.contains(line), "\(line)")
    }
  }

  /// A method's function has its name with the first letter lowered, between backticks where Swift or Kotlin
  /// reserves the word.
  @Test(arguments: [
    ("Is", "`is`", "`is`"), ("Default", "`default`", "default"), ("Init", "`init`", "init"),
    ("Self", "`self`", "self"),
    ("When", "when", "`when`"), ("Any", "any", "any"), ("Get", "get", "get"),
  ])
  func aMethodNamedAsAReservedWordHasItsFunctionBetweenBackticks(
    method: String, swift: String, kotlin: String
  ) throws {
    var config = withKotlin()
    config.methods = [Method(name: method, input: "Extra", output: "Extra")]
    config.types = []
    let written = try generate(config, sources: ["A.swift": "struct Extra {}"])
    let swiftText = try #require(written[config.swiftFile])
    let kotlinText = try #require(written[kotlinFile])
    #expect(
      swiftText.contains(
        "    public func \(swift)(_ input: API.Extra) async throws -> API.Extra {\n        try await call(\"\(method)\", input)\n"
      ))
    #expect(
      kotlinText.contains(
        "suspend fun ApiTransport.\(kotlin)(input: Extra): Extra =\n    call(\"\(method)\", input,")
    )
  }

  /// A struct of the API takes no name the generated files use for a type of their own.
  @Test func theNamesAStructCannotTakeAreTheGeneratedFilesOwn() {
    #expect(
      takenNames.sorted() == [
        "API", "APITransport", "ApiJson", "ApiTimeSerializer", "ApiTransport", "Bool", "Boolean",
        "Codable", "CodingKey",
        "CodingKeys", "Date", "Decoder", "Double", "Encoder", "Foundation", "Hashable", "Int",
        "Int64", "Json",
        "JsonDecoder", "KSerializer", "List", "Long", "PrimitiveKind", "PrimitiveSerialDescriptor",
        "Protocol", "Sendable",
        "SerialDescriptor", "SerialName", "Serializable", "String", "Type",
      ])
  }

  @Test func aFoundationDateWrittenInFullIsATime() {
    let written = kotlin(
      roots: ["A"], ["A.swift": "import Foundation\nstruct A { var at: Foundation.Date? }"])
    #expect(
      fields(of: "A", in: written)
        == "    @SerialName(\"at\") @Serializable(with = ApiTimeSerializer::class) val at: kotlin.time.Instant? = null,\n"
    )
  }

  @Test func generateRefusesAnIncompleteConfigAndAMethodNameThatIsNoIdentifier() {
    var noDir = withKotlin()
    noDir.schemaDir = ""
    var noSwift = withKotlin()
    noSwift.swiftFile = ""
    var inSchema = withKotlin()
    inSchema.swiftFile = fixtureDir + "API.generated.swift"
    var noFile = withKotlin()
    noFile.kotlin?.file = ""
    var noPackage = withKotlin()
    noPackage.kotlin?.package = ""
    var getWithFields = withKotlin()
    getWithFields.kotlin = nil
    getWithFields.methods = [Method(name: "Put", input: "A", output: "A", isGet: true)]
    var getWithKotlin = withKotlin()
    getWithKotlin.methods = [Method(name: "List", input: "Extra", output: "Extra", isGet: true)]
    var badName = withKotlin()
    badName.methods[0].name = "put-note"
    #expect(throws: Refusal("schemaDir is required")) { try generate(noDir, sources: [:]) }
    #expect(throws: Refusal("swiftFile is required")) { try generate(noSwift, sources: [:]) }
    #expect(throws: Refusal("kotlin.file is required")) { try generate(noFile, sources: [:]) }
    #expect(throws: Refusal("kotlin.package is required")) { try generate(noPackage, sources: [:]) }
    #expect(
      throws: Refusal(
        "swiftFile \(fixtureDir)API.generated.swift is inside schemaDir \(fixtureDir), where it would be read as schema; write it where the server and the apps compile it"
      )
    ) { try generate(inSchema, sources: [:]) }
    let schema = ["A.swift": "struct A { var a: String }\nstruct Extra {}\nstruct ErrorBody {}"]
    #expect(
      throws: Refusal(
        "Put is a Get method, and its input A has fields; a Get method's input is a struct with none"
      )
    ) {
      try generate(getWithFields, sources: schema)
    }
    #expect(
      throws: Refusal(
        "List is a Get method, which has no Kotlin client; set kotlin to nil, or isGet to false")
    ) {
      try generate(getWithKotlin, sources: schema)
    }
    #expect(
      throws: Refusal(
        "the method name \"put-note\" is not a letter then letters, digits and _, as a path and a function name are"
      )
    ) {
      try generate(badName, sources: [:])
    }
    #expect(throws: Refusal("schemaDir Missing/ is no folder under \(root.path)")) {
      var missing = withKotlin()
      missing.schemaDir = "Missing/"
      _ = try generate(missing, root: root)
    }
    var noSlash = withKotlin()
    noSlash.schemaDir = "Schema"
    var onePath = withKotlin()
    onePath.kotlin?.file = onePath.swiftFile
    var oneFunction = withKotlin()
    oneFunction.methods = ["Ping", "ping"].map { Method(name: $0, input: "Extra", output: "Extra") }
    #expect(
      throws: Refusal("schemaDir Schema does not end in /, as a folder's path is written here")
    ) {
      try generate(noSlash, sources: [:])
    }
    #expect(throws: Refusal("swiftFile and kotlin.file are one path, ios/App/API.generated.swift"))
    {
      try generate(onePath, sources: [:])
    }
    #expect(throws: Refusal("the methods Ping and ping have one client function, ping")) {
      try generate(oneFunction, sources: [:])
    }
  }

  /// write and staleFiles read schemaDir with its subfolders, its Swift files alone.
  @Test func staleFilesNamesAMissingFileAndOneThatDiffers() throws {
    let config = withKotlin()
    let folder = FileManager.default.temporaryDirectory.appending(
      path: "swift-rpc-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let sources = folder.appending(path: fixtureDir + "Deep")
    try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
    try Data(try fixture().utf8).write(to: sources.appending(path: "Wire.swift"))
    try Data("this is no Swift {".utf8).write(to: sources.appending(path: "notes.txt"))
    #expect(try staleFiles(config, root: folder) == [kotlinFile, config.swiftFile])
    try write(config, root: folder)
    #expect(try staleFiles(config, root: folder) == [])
    try Data("// edited by hand\n".utf8).write(to: folder.appending(path: kotlinFile))
    #expect(try staleFiles(config, root: folder) == [kotlinFile])
  }

  @Test func aSchemaFileThatIsNotUTF8IsRefusedByItsPath() throws {
    let folder = FileManager.default.temporaryDirectory.appending(
      path: "swift-rpc-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let sources = folder.appending(path: fixtureDir)
    try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
    try Data([0xFF, 0xFE, 0x41]).write(to: sources.appending(path: "Bad.swift"))
    #expect(throws: Refusal("\(fixtureDir)Bad.swift is not UTF-8 text")) {
      _ = try generate(withKotlin(), root: folder)
    }
  }

  /// The Swift package is one folder of a repository and the Android app another: a path may leave root.
  @Test func aGeneratedFileMayBeOutsideRoot() throws {
    var config = withKotlin()
    config.kotlin?.file = "../android/Api.generated.kt"
    let folder = FileManager.default.temporaryDirectory.appending(
      path: "swift-rpc-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let packageRoot = folder.appending(path: "server")
    let sources = packageRoot.appending(path: fixtureDir)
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
    try String(contentsOf: root.appending(path: fixtureDir + "Wire.swift"), encoding: .utf8)
  }
}
