import Testing

@testable import OneRPC

private func structure(_ name: String, isHeld: Bool) -> Structure? {
  isHeld ? Structure(name: name, fields: [field("id", .value(.string))]) : nil
}

private func post(
  _ name: String, _ access: Access, takes: Bool = true, answers: Bool = true
) -> Method {
  Method(
    name: name,
    call: .post(input: structure(name + ".Input", isHeld: takes), access: access),
    output: structure(name + ".Output", isHeld: answers))
}

private func get(_ name: String) -> Method {
  Method(name: name, call: .get, output: structure(name + ".Output", isHeld: true))
}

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
      Schema(
        shared: [Structure(name: "B", fields: []), holder], methods: [], errorBody: "Refused"),
      pathPrefix: "", schemaFolder: "Schema/")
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
      Schema(shared: [Structure(name: "E", fields: [])], methods: [], errorBody: "Refused"),
      pathPrefix: "",
      schemaFolder: "Schema/")
    let want = """
          public struct E: Codable, Hashable, Sendable {
              public init() {}
          }


      """
    #expect(swift.contains(want), "the Swift file is\n\(swift)")
    #expect(!swift.contains("extension API.E"), "the Swift file is\n\(swift)")
  }

  @Test func aTimeIsWrittenInKotlinWithTheTimeSerializer() {
    let timed = Structure(name: "A", fields: [field("due", .time), field("n", .value(.int))])
    let kotlin = kotlinText(
      Schema(shared: [timed], methods: [], errorBody: "Refused"), package: "app.api",
      pathPrefix: "",
      schemaFolder: "Schema/")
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
        post("PutNote", .signedIn),
        post("SignIn", .signedOut),
        get("ListShelves"),
      ], errorBody: "Refused", apiModule: "NotesAPI", schemaFolder: "Schema/")
    let wants = [
      "import NotesAPI\n",
      """
      public protocol APISignedOutHandler: Sendable {
          /// What a method throws: an APIFailure, answered as its status and body.
          associatedtype Failure: APIFailure

          func signIn(_ input: API.SignIn.Input) async throws(Failure) -> API.SignIn.Output
          func listShelves() async throws(Failure) -> API.ListShelves.Output
      }

      """,
      """
          associatedtype Failure: APIFailure

          func putNote(_ input: API.PutNote.Input, as identity: Identity) async throws(Failure) -> API.PutNote.Output
      }

      """,
      """
      public func apiAnswer<SignedOut: APISignedOutHandler, SignedIn: APISignedInHandler>(
          to request: APIRequest, signedOut: SignedOut, signedIn: SignedIn, identity: () async throws(SignedIn.Failure) -> SignedIn.Identity, isolation: isolated (any Actor)? = #isolation
      ) async -> APIAnswer<SignedIn.Failure> where SignedOut.Failure == SignedIn.Failure {

      """,
    ]
    for want in wants {
      #expect(server.contains(want), "the server's file is\n\(server)")
    }
  }

  @Test func aHandlerTakesNoInputOfAMethodThatTakesNothingAndReturnsNothingOfOneThatAnswersNothing()
  {
    let server = serverText(
      methods: [
        post("Drop", .signedIn, answers: false),
        post("WhoAmI", .signedIn, takes: false),
        post("SignOut", .signedIn, takes: false, answers: false),
        post("Report", .signedOut, answers: false),
        post("Next", .signedOut, takes: false),
        post("Ping", .signedOut, takes: false, answers: false),
      ], errorBody: "Refused", apiModule: "API", schemaFolder: "Schema/")
    for want in [
      "    func drop(_ input: API.Drop.Input, as identity: Identity) async throws(Failure)\n",
      "    func whoAmI(as identity: Identity) async throws(Failure) -> API.WhoAmI.Output\n",
      "    func signOut(as identity: Identity) async throws(Failure)\n",
      "    func report(_ input: API.Report.Input) async throws(Failure)\n",
      "    func next() async throws(Failure) -> API.Next.Output\n",
      "    func ping() async throws(Failure)\n",
      """
              case .post(name: "WhoAmI", let body):
                  let caller: SignedIn.Identity
                  do { caller = try await identity() } catch { throw .failed(method: "WhoAmI", error) }
                  let _: APINothing = try Failed.input(body, of: "WhoAmI")
                  let output: API.WhoAmI.Output
                  do { output = try await signedIn.whoAmI(as: caller) } catch { throw .failed(method: "WhoAmI", error) }
                  let response = APIResponse(status: 200, body: try Failed.output(output, of: "WhoAmI"))

      """,
      """
              case .post(name: "Report", let body):
                  let input: API.Report.Input = try Failed.input(body, of: "Report")
                  do { try await signedOut.report(input) } catch { throw .failed(method: "Report", error) }
                  let response = APIResponse(status: 200, body: Data("{}".utf8))

      """,
      "private struct APINothing: Decodable {}\n",
    ] {
      #expect(server.contains(want), "the server's file is\n\(server)")
    }
  }

  @Test func aServerWhoseEveryPostTakesAnInputHoldsNoTypeToReadNothingAs() {
    let server = serverText(
      methods: [post("Drop", .signedIn, answers: false)], errorBody: "Refused", apiModule: "API",
      schemaFolder: "Schema/")
    #expect(!server.contains("APINothing"), "the server's file is\n\(server)")
  }

  @Test func anAPIWithNoSignedInMethodHasNoSignedInHandlerAndTakesNoIdentity() {
    let server = serverText(
      methods: [post("SignIn", .signedOut)],
      errorBody: "Refused", apiModule: "API", schemaFolder: "Schema/")
    let want = """
      public func apiAnswer<SignedOut: APISignedOutHandler>(
          to request: APIRequest, signedOut: SignedOut
      ) async -> APIAnswer<SignedOut.Failure> {

      """
    #expect(server.contains(want), "the server's file is\n\(server)")
    #expect(!server.contains("SignedIn"), "the server's file is\n\(server)")
    #expect(!server.contains("identity"), "the server's file is\n\(server)")
  }

  @Test func anAPIWithNoSignedOutMethodHasNoSignedOutHandler() {
    let server = serverText(
      methods: [post("PutNote", .signedIn)],
      errorBody: "Refused", apiModule: "API", schemaFolder: "Schema/")
    let want = """
      public func apiAnswer<SignedIn: APISignedInHandler>(
          to request: APIRequest, signedIn: SignedIn, identity: () async throws(SignedIn.Failure) -> SignedIn.Identity, isolation: isolated (any Actor)? = #isolation
      ) async -> APIAnswer<SignedIn.Failure> {

      """
    #expect(server.contains(want), "the server's file is\n\(server)")
    #expect(!server.contains("SignedOut"), "the server's file is\n\(server)")
  }

  @Test func anAPIOfGetsAloneReadsNoInput() {
    let server = serverText(
      methods: [get("ListShelves")], errorBody: "Refused", apiModule: "API",
      schemaFolder: "Schema/")
    #expect(!server.contains("func input"), "the server's file is\n\(server)")
    #expect(!server.contains("JSONDecoder"), "the server's file is\n\(server)")
  }

  @Test func aMethodNamedAsAWordSwiftReservesIsARequirementBetweenBackticks() {
    let server = serverText(
      methods: [post("Default", .signedIn)],
      errorBody: "Refused", apiModule: "API", schemaFolder: "Schema/")
    for want in [
      "    func `default`(_ input: API.Default.Input, as identity: Identity)",
      "signedIn.`default`(",
    ] {
      #expect(server.contains(want), "the server's file is\n\(server)")
    }
  }
}
