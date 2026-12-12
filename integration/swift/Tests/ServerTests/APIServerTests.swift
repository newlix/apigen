import App
import Foundation
import Server
import Testing

private enum Failure: Error, Equatable {
  case notSignedIn
  case shelfIsFull
}

private typealias Failed = APIResponseError<Failure>

private struct SignedOut: APISignedOutHandler {
  func listShelves() async throws(Failure) -> API.ListShelves.Output {
    API.ListShelves.Output(urlPath: "shelves")
  }

  func putDraft(_ input: API.PutDraft.Input) async throws(Failure) -> API.PutDraft.Output {
    API.PutDraft.Output(shelf: API.Shelf(name: "draft of " + input.note.id))
  }

  func ping(_ input: API.Ping.Input) async throws(Failure) -> API.Ping.Output {
    API.Ping.Output()
  }
}

private struct SignedIn: APISignedInHandler {
  func putNote(_ input: API.PutNote.Input, as identity: String) async throws(Failure)
    -> API.PutNote.Output
  {
    if input.shelf == "full" {
      throw .shelfIsFull
    }
    return API.PutNote.Output(
      shelf: API.Shelf(name: identity + "'s " + input.note.id))
  }
}

private func response(to request: APIRequest, identity: String? = "ann") async throws(Failed)
  -> Data
{
  try await apiResponse(to: request, signedOut: SignedOut(), signedIn: SignedIn()) {
    () throws(Failure) in
    guard let identity else { throw .notSignedIn }
    return identity
  }
}

/// The generated client with no HTTP between: each request goes to apiResponse as the server would give it.
private struct Loopback: APITransport {
  typealias Failure = Never

  func send(_ request: APIRequest) async -> APIResponse {
    do {
      return APIResponse(status: 200, body: try await response(to: request))
    } catch {
      return APIResponse(status: 500, body: Data())
    }
  }
}

private final class Session {
  var asked = 0
}

private actor Router {
  private let session = Session()

  /// identity reads what the actor alone holds, and nothing here is Sendable.
  func response(to request: APIRequest) async throws -> (body: Data, asked: Int) {
    let body = try await apiResponse(to: request, signedOut: SignedOut(), signedIn: SignedIn()) {
      () throws(Failure) in
      session.asked += 1
      return "ann"
    }
    return (body, session.asked)
  }
}

private let note = Data(#"{"note":{"id":"n1"}}"#.utf8)

struct APIServerTests {
  @Test func eachClientFunctionIsAnsweredByItsHandler() async throws {
    let client = Loopback()
    let input = API.PutNote.Input(note: API.Note(id: "n1"))
    #expect(try await client.putNote(input).shelf.name == "ann's n1")
    let draft = API.PutDraft.Input(note: API.Note(id: "n1"))
    #expect(try await client.putDraft(draft).shelf.name == "draft of n1")
    #expect(try await client.ping(API.Ping.Input()) == API.Ping.Output())
    #expect(try await client.listShelves().urlPath == "shelves")
    let answered = APIResponse(status: 500, body: Data())
    await #expect(throws: APICallError<Never>.refused(method: "PutNote", response: answered)) {
      try await client.putNote(API.PutNote.Input(note: API.Note(id: "n1"), shelf: "full"))
    }
  }

  @Test func aSignedInMethodIsAnsweredByItsHandlerWithWhoCalls() async throws {
    let body = try await response(to: .post(name: "PutNote", body: note))
    #expect(try JSONDecoder().decode(API.PutNote.Output.self, from: body).shelf.name == "ann's n1")
  }

  @Test func aSignedInMethodThrowsWhatIdentityThrowsBeforeItsInputIsRead() async {
    await #expect(throws: Failed.handler(.notSignedIn)) {
      try await response(to: .post(name: "PutNote", body: Data("no JSON".utf8)), identity: nil)
    }
  }

  @Test func aSignedOutMethodIsAnsweredWithNoIdentity() async throws {
    let post = try await response(to: .post(name: "PutDraft", body: note), identity: nil)
    #expect(
      try JSONDecoder().decode(API.PutDraft.Output.self, from: post).shelf.name == "draft of n1")
    let get = try await response(to: .get(name: "ListShelves"), identity: nil)
    #expect(try JSONDecoder().decode(API.ListShelves.Output.self, from: get).urlPath == "shelves")
  }

  @Test func aBodyThatIsNotTheInputIsUnreadableInputAndReachesNoHandler() async {
    for body in ["no JSON", #"{"shelf":"full","note":7}"#] {
      do {
        _ = try await response(to: .post(name: "PutNote", body: Data(body.utf8)))
        Issue.record("\(body) was answered")
      } catch {
        // error is a Failed here, with no cast: apiResponse throws that type alone
        switch error {
        case .unreadableInput(let method, let why):
          #expect(method == "PutNote")
          #expect(!why.isEmpty)
        case .noSuchMethod, .wrongVerb, .unwritableOutput, .handler:
          Issue.record("\(body) threw \(error)")
        }
      }
    }
  }

  @Test func aMethodSentWithTheOtherVerbIsWrongVerbNamingTheOneAllowed() async {
    await #expect(throws: Failed.wrongVerb(method: "PutNote", allowed: .post)) {
      try await response(to: .get(name: "PutNote"))
    }
    await #expect(throws: Failed.wrongVerb(method: "PutDraft", allowed: .post)) {
      try await response(to: .get(name: "PutDraft"))
    }
    await #expect(throws: Failed.wrongVerb(method: "ListShelves", allowed: .get)) {
      try await response(to: .post(name: "ListShelves", body: Data()))
    }
  }

  @Test(arguments: [
    "putNote", "PUTNOTE", "PutNotes", "", "v1/PutNote", "/PutNote", "PutNote/", "Put%4Eote",
    "PutNote\u{0}",
  ])
  func aNameThatIsNoMethodsIsNoSuchMethod(name: String) async {
    await #expect(throws: Failed.noSuchMethod(name: name)) {
      try await response(to: .post(name: name, body: note))
    }
    await #expect(throws: Failed.noSuchMethod(name: name)) {
      try await response(to: .get(name: name))
    }
  }

  @Test func aHandlersErrorIsThrownAsHandler() async {
    await #expect(throws: Failed.handler(.shelfIsFull)) {
      try await response(to: .post(name: "PutNote", body: Data(#"{"shelf":"full"}"#.utf8)))
    }
  }

  @Test func anActorCallsItWithAnIdentityThatReadsTheActorsOwnState() async throws {
    let (body, asked) = try await Router().response(to: .post(name: "PutNote", body: note))
    #expect(try JSONDecoder().decode(API.PutNote.Output.self, from: body).shelf.name == "ann's n1")
    #expect(asked == 1)
  }

  @Test func theOutputIsWrittenWithItsKeysSortedSoItsBytesAreTheSameEachTime() async throws {
    let body = try await response(to: .post(name: "PutDraft", body: note), identity: nil)
    let want =
      #"{"shelf":{"heights":[],"name":"draft of n1","notes":[],"rows":[],"slots":[],"weight":0}}"#
    #expect(String(decoding: body, as: UTF8.self) == want)
  }

  @Test func anOutputJSONCannotHoldIsUnwritableOutput() async {
    do {
      _ = try await apiResponse(
        to: .get(name: "ListShelves"), signedOut: NoNumber(), signedIn: SignedIn()
      ) { () throws(Failure) in "ann" }
      Issue.record("an output with a Double that is no number was written")
    } catch {
      switch error {
      case .unwritableOutput(let method, let why):
        #expect(method == "ListShelves")
        #expect(!why.isEmpty)
      case .noSuchMethod, .wrongVerb, .unreadableInput, .handler:
        Issue.record("it threw \(error)")
      }
    }
  }
}

private struct NoNumber: APISignedOutHandler {
  func listShelves() async throws(Failure) -> API.ListShelves.Output {
    API.ListShelves.Output(shelves: [API.Shelf(weight: .nan)])
  }

  func putDraft(_ input: API.PutDraft.Input) async throws(Failure) -> API.PutDraft.Output {
    API.PutDraft.Output()
  }

  func ping(_ input: API.Ping.Input) async throws(Failure) -> API.Ping.Output {
    API.Ping.Output()
  }
}
