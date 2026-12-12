import Testing

@testable import SwiftRPC

private func field(_ name: String, _ type: FieldType) -> Field {
  Field(name: name, isEscaped: false, jsonName: name, type: type)
}

struct WritersTests {
  @Test func initFromDecoderNamesAStructWithAPIUnderEveryListAndOptional() {
    let holder = Structure(
      name: "A",
      fields: [
        field("kids", .value(.list(.structure("B")))),
        field("top", .value(.optional(.structure("B")))),
        field("slots", .value(.list(.optional(.structure("B"))))),
        field("rows", .value(.optional(.list(.structure("B"))))),
      ])
    let swift = swiftText(
      methods: [], pathPrefix: "", schemaFolder: "Schema/",
      structures: [Structure(name: "B", fields: []), holder])
    let want = """
              try self.init(
                  kids: c.decodeIfPresent([API.B].self, forKey: .kids) ?? [],
                  top: c.decodeIfPresent(API.B.self, forKey: .top),
                  slots: c.decodeIfPresent([API.B?].self, forKey: .slots) ?? [],
                  rows: c.decodeIfPresent([API.B].self, forKey: .rows)
              )

      """
    #expect(swift.contains(want), "the Swift file is\n\(swift)")
  }

  @Test func aStructWithNoFieldsIsWrittenInSwiftWithAnInitAloneAndNoExtension() {
    let swift = swiftText(
      methods: [], pathPrefix: "", schemaFolder: "Schema/",
      structures: [Structure(name: "E", fields: [])])
    let want = """
          public struct E: Codable, Hashable, Sendable {
              public init() {}
          }


      """
    #expect(swift.contains(want), "the Swift file is\n\(swift)")
    #expect(!swift.contains("extension API.E"), "the Swift file is\n\(swift)")
  }

  @Test func aTimeIsWrittenInKotlinWithTheTimeSerializer() {
    let kotlin = kotlinText(
      KotlinTarget(file: "Api.generated.kt", package: "app.api", posts: []), pathPrefix: "",
      schemaFolder: "Schema/",
      structures: [Structure(name: "A", fields: [field("due", .time), field("n", .value(.int))])])
    let want = """
      data class A(
          @SerialName("due") @Serializable(with = ApiTimeSerializer::class) val due: kotlin.time.Instant? = null,
          @SerialName("n") val n: Long = 0L,
      )

      """
    #expect(kotlin.contains(want), "the Kotlin file is\n\(kotlin)")
  }

  @Test func aSignedInMethodIsARequirementThatTakesWhoCallsAndASignedOutOneTakesItsInputAlone() {
    let server = serverText(
      methods: [
        .post(name: "PutNote", input: "In", output: "Out", access: .signedIn),
        .post(name: "SignIn", input: "Code", output: "Token", access: .signedOut),
        .get(name: "ListShelves", output: "Shelves"),
      ], apiModule: "NotesAPI", schemaFolder: "Schema/")
    let wants = [
      "import NotesAPI\n",
      """
      public protocol APISignedOutHandler: Sendable {
          /// What a method throws, the one type the server answers an error from.
          associatedtype Failure: Error

          func signIn(_ input: API.Code) async throws(Failure) -> API.Token
          func listShelves() async throws(Failure) -> API.Shelves
      }

      """,
      """
          associatedtype Failure: Error

          func putNote(_ input: API.In, as identity: Identity) async throws(Failure) -> API.Out
      }

      """,
      """
      public func apiResponse<SignedOut: APISignedOutHandler, SignedIn: APISignedInHandler>(
          to request: APIRequest, signedOut: SignedOut, signedIn: SignedIn, identity: () async throws(SignedIn.Failure) -> SignedIn.Identity, isolation: isolated (any Actor)? = #isolation
      ) async throws(APIResponseError<SignedIn.Failure>) -> Data where SignedOut.Failure == SignedIn.Failure {

      """,
    ]
    for want in wants {
      #expect(server.contains(want), "the server's file is\n\(server)")
    }
  }

  @Test func anAPIWithNoSignedInMethodHasNoSignedInHandlerAndTakesNoIdentity() {
    let server = serverText(
      methods: [.post(name: "SignIn", input: "Code", output: "Token", access: .signedOut)],
      apiModule: "API", schemaFolder: "Schema/")
    let want = """
      public func apiResponse<SignedOut: APISignedOutHandler>(
          to request: APIRequest, signedOut: SignedOut
      ) async throws(APIResponseError<SignedOut.Failure>) -> Data {

      """
    #expect(server.contains(want), "the server's file is\n\(server)")
    #expect(!server.contains("SignedIn"), "the server's file is\n\(server)")
    #expect(!server.contains("identity"), "the server's file is\n\(server)")
  }

  @Test func anAPIWithNoSignedOutMethodHasNoSignedOutHandler() {
    let server = serverText(
      methods: [.post(name: "PutNote", input: "In", output: "Out", access: .signedIn)],
      apiModule: "API", schemaFolder: "Schema/")
    let want = """
      public func apiResponse<SignedIn: APISignedInHandler>(
          to request: APIRequest, signedIn: SignedIn, identity: () async throws(SignedIn.Failure) -> SignedIn.Identity, isolation: isolated (any Actor)? = #isolation
      ) async throws(APIResponseError<SignedIn.Failure>) -> Data {

      """
    #expect(server.contains(want), "the server's file is\n\(server)")
    #expect(!server.contains("SignedOut"), "the server's file is\n\(server)")
  }

  @Test func anAPIOfGetsAloneReadsNoInput() {
    let server = serverText(
      methods: [.get(name: "ListShelves", output: "Shelves")], apiModule: "API",
      schemaFolder: "Schema/")
    #expect(!server.contains("func input"), "the server's file is\n\(server)")
    #expect(!server.contains("JSONDecoder"), "the server's file is\n\(server)")
  }

  @Test func aMethodNamedAsAWordSwiftReservesIsARequirementBetweenBackticks() {
    let server = serverText(
      methods: [.post(name: "Default", input: "In", output: "Out", access: .signedIn)],
      apiModule: "API", schemaFolder: "Schema/")
    for want in [
      "    func `default`(_ input: API.In, as identity: Identity)", "signedIn.`default`(",
    ] {
      #expect(server.contains(want), "the server's file is\n\(server)")
    }
  }
}
