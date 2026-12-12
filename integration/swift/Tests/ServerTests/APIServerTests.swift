import App
import Foundation
import Server
import Testing

private func errorBody(_ code: String, message: String = "") -> API.ErrorBody {
  API.ErrorBody(code: code, message: message, retryAfter: 0)
}

private func shelf(name: String, weight: Double = 0) -> API.Shelf {
  API.Shelf(
    name: name, notes: [], top: nil, weight: weight, rating: nil, heights: [], rows: [], slots: [],
    labels: nil, opened: nil, aliases: nil)
}

private func note(id: String) -> API.Note {
  API.Note(
    id: id, body: "", pinned: false, tags: [], length: 0, revision: 0, limit: nil, edits: [],
    title: nil, locked: nil, flags: [], words: 0, views: nil, marks: [], due: nil)
}

private func shelves(_ shelves: [API.Shelf], urlPath: String) -> API.ListShelves.Output {
  API.ListShelves.Output(
    shelves: shelves, urlPath: urlPath, marker: API.Extra(), lastMarker: nil, markers: [])
}

private enum Failure: APIFailure {
  case notSignedIn
  case shelfIsFull
  case saysItIsAnOutput
  case holdsNoNumber

  var status: Int {
    switch self {
    case .notSignedIn: 401
    case .shelfIsFull, .holdsNoNumber: 409
    case .saysItIsAnOutput: 200
    }
  }

  var body: API.ErrorBody {
    switch self {
    case .notSignedIn: errorBody("notSignedIn")
    case .shelfIsFull: errorBody("shelfIsFull", message: "take a note out first")
    case .saysItIsAnOutput: errorBody("saysItIsAnOutput")
    case .holdsNoNumber: API.ErrorBody(code: "holdsNoNumber", message: "", retryAfter: .nan)
    }
  }

  static func body(of unanswered: APIUnanswered) -> API.ErrorBody {
    switch unanswered {
    case .noSuchMethod(name: "HoldsNoNumber"):
      API.ErrorBody(code: "", message: "", retryAfter: .infinity)
    case .noSuchMethod(let name): errorBody("noSuchMethod", message: name)
    case .wrongVerb(let method, let allowed):
      errorBody("wrongVerb", message: "\(method) is sent as a \(allowed.rawValue)")
    // the method is the message only when a why came with it
    case .unreadableInput(let method, let why):
      errorBody("unreadableInput", message: why.isEmpty ? "" : method)
    case .unwritableOutput(let method, let why):
      errorBody("unwritableOutput", message: why.isEmpty ? "" : method)
    }
  }
}

private struct SignedOut: APISignedOutHandler {
  func listShelves() async throws(Failure) -> API.ListShelves.Output {
    shelves([], urlPath: "shelves")
  }

  func putDraft(_ input: API.PutDraft.Input) async throws(Failure) -> API.PutDraft.Output {
    API.PutDraft.Output(shelf: shelf(name: "draft of " + input.note.id))
  }

  func ping() async throws(Failure) {}

  func `is`(_ input: API.Is.Input) async throws(Failure) {}
}

private struct SignedIn: APISignedInHandler {
  func putNote(_ input: API.PutNote.Input, as identity: String) async throws(Failure)
    -> API.PutNote.Output
  {
    switch input.shelf {
    case "full": throw .shelfIsFull
    case "says it is an output": throw .saysItIsAnOutput
    case "holds no number": throw .holdsNoNumber
    default: return API.PutNote.Output(shelf: shelf(name: identity + "'s " + input.note.id))
    }
  }

  func dropNote(_ input: API.DropNote.Input, as identity: String) async throws(Failure) {
    if input.id == "the shelf's last" { throw .shelfIsFull }
  }

  func whoAmI(as identity: String) async throws(Failure) -> API.WhoAmI.Output {
    API.WhoAmI.Output(name: identity)
  }
}

private func answered(to request: APIRequest, identity: String? = "ann") async
  -> APIAnswer<Failure>
{
  await apiAnswer(to: request, signedOut: SignedOut(), signedIn: SignedIn()) {
    () throws(Failure) in
    guard let identity else { throw .notSignedIn }
    return identity
  }
}

private func answerToPutNote(onShelf shelf: String) async -> APIAnswer<Failure> {
  await answered(to: .post(name: "PutNote", body: Data(#"{"shelf":"\#(shelf)"}"#.utf8)))
}

private func text(_ response: APIResponse) -> String {
  String(decoding: response.body, as: UTF8.self)
}

private func refused(_ code: String, message: String = "") -> String {
  #"{"code":"\#(code)","message":"\#(message)","retryAfter":0}"#
}

/// The generated client with no HTTP between: each request goes to apiAnswer as the server would give it.
private struct Loopback: APITransport {
  typealias Failure = Never

  func send(_ request: APIRequest) async -> APIResponse {
    await answered(to: request).response
  }
}

private final class Session {
  var asked = 0
}

private actor Router {
  private let session = Session()

  /// identity reads what the actor alone holds, and nothing here is Sendable.
  func answer(to request: APIRequest) async -> (answer: APIAnswer<Failure>, asked: Int) {
    let answer = await apiAnswer(to: request, signedOut: SignedOut(), signedIn: SignedIn()) {
      () throws(Failure) in
      session.asked += 1
      return "ann"
    }
    return (answer, session.asked)
  }
}

private let note = Data(#"{"note":{"id":"n1"}}"#.utf8)

struct APIServerTests {
  @Test func eachClientFunctionIsAnsweredByItsHandler() async throws {
    let client = Loopback()
    let input = API.PutNote.Input(note: note(id: "n1"), shelf: "")
    #expect(try await client.putNote(input).shelf.name == "ann's n1")
    let draft = API.PutDraft.Input(note: note(id: "n1"), weight: 0)
    #expect(try await client.putDraft(draft).shelf.name == "draft of n1")
    try await client.ping()
    try await client.is(API.Is.Input(default: "d", val: "v", class: "c"))
    try await client.dropNote(API.DropNote.Input(id: "n1"))
    #expect(try await client.whoAmI() == API.WhoAmI.Output(name: "ann"))
    #expect(try await client.listShelves().urlPath == "shelves")
    let full = errorBody("shelfIsFull", message: "take a note out first")
    await #expect(throws: APICallError<Never>.refused(method: "PutNote", status: 409, error: full))
    {
      try await client.putNote(API.PutNote.Input(note: note(id: "n1"), shelf: "full"))
    }
    await #expect(throws: APICallError<Never>.refused(method: "DropNote", status: 409, error: full))
    {
      try await client.dropNote(API.DropNote.Input(id: "the shelf's last"))
    }
  }

  @Test func aSignedInMethodIsAnsweredByItsHandlerWithWhoCalls() async throws {
    let answer = await answered(to: .post(name: "PutNote", body: note))
    #expect(answer.response.status == 200)
    #expect(
      try JSONDecoder().decode(API.PutNote.Output.self, from: answer.response.body).shelf.name
        == "ann's n1")
    #expect(answer.outcome == .output(method: "PutNote"))
    #expect(answer.unwritableErrorBody == nil)
  }

  @Test func aSignedInMethodIsAnsweredWhatIdentityThrowsBeforeItsInputIsRead() async {
    let answer = await answered(
      to: .post(name: "PutNote", body: Data("no JSON".utf8)), identity: nil)
    #expect(answer.response.status == 401)
    #expect(text(answer.response) == refused("notSignedIn"))
    #expect(answer.outcome == .failed(method: "PutNote", .notSignedIn))
    #expect(answer.unwritableErrorBody == nil)
  }

  @Test func aSignedOutMethodIsAnsweredWithNoIdentity() async throws {
    let post = await answered(to: .post(name: "PutDraft", body: note), identity: nil)
    #expect(post.response.status == 200)
    #expect(
      try JSONDecoder().decode(API.PutDraft.Output.self, from: post.response.body).shelf.name
        == "draft of n1")
    #expect(post.outcome == .output(method: "PutDraft"))
    let get = await answered(to: .get(name: "ListShelves"), identity: nil)
    #expect(get.response.status == 200)
    #expect(
      try JSONDecoder().decode(API.ListShelves.Output.self, from: get.response.body).urlPath
        == "shelves")
    #expect(get.outcome == .output(method: "ListShelves"))
  }

  @Test(arguments: ["no JSON", #"{"shelf":"full","note":7}"#])
  func aBodyThatIsNotTheInputIsAnswered400AndReachesNoHandler(body: String) async {
    let answer = await answered(to: .post(name: "PutNote", body: Data(body.utf8)))
    #expect(answer.response.status == 400)
    #expect(text(answer.response) == refused("unreadableInput", message: "PutNote"))
    guard case .unanswered(.unreadableInput(method: "PutNote", let why)) = answer.outcome else {
      Issue.record("the outcome is \(answer.outcome)")
      return
    }
    #expect(!why.isEmpty)
    #expect(answer.unwritableErrorBody == nil)
  }

  @Test(arguments: [
    ("{}", true), (#"{"id":"n1"}"#, true), ("[]", true), ("7", true), ("no JSON", false),
    ("", false),
  ])
  func aMethodWithNoInputReadsAnyJSONAndAnswers400ToAnotherBody(body: String, isRead: Bool) async {
    let ping = await answered(to: .post(name: "Ping", body: Data(body.utf8)))
    let whoAmI = await answered(to: .post(name: "WhoAmI", body: Data(body.utf8)))
    guard isRead else {
      for (method, answer) in [("Ping", ping), ("WhoAmI", whoAmI)] {
        #expect(answer.response.status == 400)
        #expect(text(answer.response) == refused("unreadableInput", message: method))
        guard case .unanswered(.unreadableInput(method: method, _)) = answer.outcome else {
          Issue.record("the outcome is \(answer.outcome)")
          continue
        }
      }
      return
    }
    #expect(ping.response == APIResponse(status: 200, body: Data("{}".utf8)))
    #expect(ping.outcome == .output(method: "Ping"))
    #expect(whoAmI.response == APIResponse(status: 200, body: Data(#"{"name":"ann"}"#.utf8)))
    #expect(whoAmI.outcome == .output(method: "WhoAmI"))
  }

  @Test func aMethodWithNoOutputIsAnswered200AndAnEmptyObjectFromItsHandler() async {
    let dropped = await answered(to: .post(name: "DropNote", body: Data(#"{"id":"n1"}"#.utf8)))
    #expect(dropped.response == APIResponse(status: 200, body: Data("{}".utf8)))
    #expect(dropped.outcome == .output(method: "DropNote"))
    let last = Data(#"{"id":"the shelf's last"}"#.utf8)
    let kept = await answered(to: .post(name: "DropNote", body: last))
    #expect(kept.response.status == 409)
    #expect(kept.outcome == .failed(method: "DropNote", .shelfIsFull))
    let unasked = await answered(to: .post(name: "DropNote", body: last), identity: nil)
    #expect(unasked.outcome == .failed(method: "DropNote", .notSignedIn))
  }

  @Test func aMethodSentWithTheOtherVerbIsAnswered405WhoeverCalls() async {
    for name in ["PutNote", "PutDraft"] {
      let answer = await answered(to: .get(name: name), identity: nil)
      #expect(answer.response.status == 405)
      #expect(text(answer.response) == refused("wrongVerb", message: "\(name) is sent as a POST"))
      #expect(answer.outcome == .unanswered(.wrongVerb(method: name, allowed: .post)))
    }
    let answer = await answered(to: .post(name: "ListShelves", body: Data()))
    #expect(answer.response.status == 405)
    #expect(text(answer.response) == refused("wrongVerb", message: "ListShelves is sent as a GET"))
    #expect(answer.outcome == .unanswered(.wrongVerb(method: "ListShelves", allowed: .get)))
  }

  @Test(arguments: [
    "putNote", "PUTNOTE", "PutNotes", "", "v1/PutNote", "/PutNote", "PutNote/", "Put%4Eote",
    "PutNote\u{0}",
  ])
  func aNameThatIsNoMethodsIsAnswered404WhoeverCalls(name: String) async throws {
    for request in [APIRequest.post(name: name, body: note), .get(name: name)] {
      let answer = await answered(to: request, identity: nil)
      #expect(answer.response.status == 404)
      // read, not compared as text: JSONEncoder writes a / as \/
      #expect(
        try JSONDecoder().decode(API.ErrorBody.self, from: answer.response.body)
          == errorBody("noSuchMethod", message: name))
      #expect(answer.outcome == .unanswered(.noSuchMethod(name: name)))
    }
  }

  @Test func aHandlersFailureIsAnsweredWithItsStatusAndItsBodyItsKeysSorted() async {
    let answer = await answerToPutNote(onShelf: "full")
    #expect(answer.response.status == 409)
    #expect(text(answer.response) == refused("shelfIsFull", message: "take a note out first"))
    #expect(answer.outcome == .failed(method: "PutNote", .shelfIsFull))
    #expect(answer.unwritableErrorBody == nil)
  }

  @Test func aFailureThatGives200IsAnswered500AsA200IsAnOutputsAlone() async {
    let answer = await answerToPutNote(onShelf: "says it is an output")
    #expect(answer.response.status == 500)
    #expect(text(answer.response) == refused("saysItIsAnOutput"))
    #expect(answer.outcome == .failed(method: "PutNote", .saysItIsAnOutput))
    #expect(answer.unwritableErrorBody == nil)
  }

  @Test func anErrorBodyJSONCannotHoldIsAnswered500WithNoFieldSet() async throws {
    let answer = await answerToPutNote(onShelf: "holds no number")
    #expect(answer.response == APIResponse(status: 500, body: Data("{}".utf8)))
    #expect(
      try JSONDecoder().decode(API.ErrorBody.self, from: answer.response.body) == errorBody(""))
    #expect(answer.outcome == .failed(method: "PutNote", .holdsNoNumber))
    // the cause is Foundation's own text, another on each platform
    #expect(answer.unwritableErrorBody?.isEmpty == false)
  }

  @Test func anActorCallsItWithAnIdentityThatReadsTheActorsOwnState() async throws {
    let (answer, asked) = await Router().answer(to: .post(name: "PutNote", body: note))
    #expect(
      try JSONDecoder().decode(API.PutNote.Output.self, from: answer.response.body).shelf.name
        == "ann's n1")
    #expect(asked == 1)
  }

  @Test func theOutputIsWrittenWithItsKeysSortedSoItsBytesAreTheSameEachTime() async {
    let answer = await answered(to: .post(name: "PutDraft", body: note), identity: nil)
    let want =
      #"{"shelf":{"heights":[],"name":"draft of n1","notes":[],"rows":[],"slots":[],"weight":0}}"#
    #expect(text(answer.response) == want)
  }

  @Test func anOutputJSONCannotHoldIsAnswered500() async {
    let answer = await apiAnswer(
      to: .get(name: "ListShelves"), signedOut: NoNumber(), signedIn: SignedIn()
    ) { () throws(Failure) in "ann" }
    #expect(answer.response.status == 500)
    #expect(text(answer.response) == refused("unwritableOutput", message: "ListShelves"))
    guard case .unanswered(.unwritableOutput(method: "ListShelves", let why)) = answer.outcome
    else {
      Issue.record("the outcome is \(answer.outcome)")
      return
    }
    #expect(!why.isEmpty)
    #expect(answer.unwritableErrorBody == nil)
  }

  @Test func anUnansweredRequestsErrorBodyJSONCannotHoldIsAnswered500AndSaysWhichRequest() async {
    let answer = await answered(to: .get(name: "HoldsNoNumber"))
    #expect(answer.response == APIResponse(status: 500, body: Data("{}".utf8)))
    #expect(answer.outcome == .unanswered(.noSuchMethod(name: "HoldsNoNumber")))
    #expect(answer.unwritableErrorBody?.isEmpty == false)
  }
}

private struct NoNumber: APISignedOutHandler {
  func listShelves() async throws(Failure) -> API.ListShelves.Output {
    shelves([shelf(name: "", weight: .nan)], urlPath: "")
  }

  func putDraft(_ input: API.PutDraft.Input) async throws(Failure) -> API.PutDraft.Output {
    API.PutDraft.Output(shelf: shelf(name: ""))
  }

  func ping() async throws(Failure) {}

  func `is`(_ input: API.Is.Input) async throws(Failure) {}
}
