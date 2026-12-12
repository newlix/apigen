import App
import Foundation
import Server
import Testing

private struct NotSignedIn: Error {}
private struct ShelfIsFull: Error {}

private struct SignedOut: APISignedOutHandler {
  func listShelves() async throws -> API.ListShelvesOutput {
    API.ListShelvesOutput(urlPath: "shelves")
  }

  func putDraft(_ input: API.PutNoteInput) async throws -> API.PutNoteOutput {
    API.PutNoteOutput(shelf: API.Shelf(name: "draft of " + input.note.id))
  }
}

private struct SignedIn: APISignedInHandler {
  func putNote(_ input: API.PutNoteInput, as identity: String) async throws -> API.PutNoteOutput {
    if input.shelf == "full" {
      throw ShelfIsFull()
    }
    return API.PutNoteOutput(shelf: API.Shelf(name: identity + "'s " + input.note.id))
  }
}

private func response(to request: APIRequest, identity: String? = "ann") async throws -> Data {
  try await apiResponse(to: request, signedOut: SignedOut(), signedIn: SignedIn()) {
    guard let identity else { throw NotSignedIn() }
    return identity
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
      session.asked += 1
      return "ann"
    }
    return (body, session.asked)
  }
}

private let note = Data(#"{"note":{"id":"n1"}}"#.utf8)

struct APIServerTests {
  @Test func aSignedInMethodIsAnsweredByItsHandlerWithWhoCalls() async throws {
    let body = try await response(to: .post(name: "PutNote", body: note))
    #expect(try JSONDecoder().decode(API.PutNoteOutput.self, from: body).shelf.name == "ann's n1")
  }

  @Test func aSignedInMethodThrowsWhatIdentityThrowsBeforeItsInputIsRead() async {
    await #expect(throws: NotSignedIn.self) {
      try await response(to: .post(name: "PutNote", body: Data("no JSON".utf8)), identity: nil)
    }
  }

  @Test func aSignedOutMethodIsAnsweredWithNoIdentity() async throws {
    let post = try await response(to: .post(name: "PutDraft", body: note), identity: nil)
    #expect(
      try JSONDecoder().decode(API.PutNoteOutput.self, from: post).shelf.name == "draft of n1")
    let get = try await response(to: .get(name: "ListShelves"), identity: nil)
    #expect(try JSONDecoder().decode(API.ListShelvesOutput.self, from: get).urlPath == "shelves")
  }

  @Test func aBodyThatIsNotTheInputIsUnreadableInputAndReachesNoHandler() async {
    for body in ["no JSON", #"{"shelf":"full","note":7}"#] {
      do {
        _ = try await response(to: .post(name: "PutNote", body: Data(body.utf8)))
        Issue.record("\(body) was answered")
      } catch APIRequestError.unreadableInput(let method, let why) {
        #expect(method == "PutNote")
        #expect(!why.isEmpty)
      } catch {
        Issue.record("\(body) threw \(error)")
      }
    }
  }

  @Test func aMethodSentWithTheOtherVerbIsWrongVerbNamingTheOneAllowed() async {
    await #expect(throws: APIRequestError.wrongVerb(method: "PutNote", allowed: .post)) {
      try await response(to: .get(name: "PutNote"))
    }
    await #expect(throws: APIRequestError.wrongVerb(method: "PutDraft", allowed: .post)) {
      try await response(to: .get(name: "PutDraft"))
    }
    await #expect(throws: APIRequestError.wrongVerb(method: "ListShelves", allowed: .get)) {
      try await response(to: .post(name: "ListShelves", body: Data()))
    }
  }

  @Test(arguments: ["putNote", "PutNotes", "", "v1/PutNote"])
  func aNameThatIsNoMethodsIsNoSuchMethod(name: String) async {
    await #expect(throws: APIRequestError.noSuchMethod(name: name)) {
      try await response(to: .post(name: name, body: note))
    }
    await #expect(throws: APIRequestError.noSuchMethod(name: name)) {
      try await response(to: .get(name: name))
    }
  }

  @Test func aHandlersErrorIsThrownAsItIs() async {
    await #expect(throws: ShelfIsFull.self) {
      try await response(to: .post(name: "PutNote", body: Data(#"{"shelf":"full"}"#.utf8)))
    }
  }

  @Test func anActorCallsItWithAnIdentityThatReadsTheActorsOwnState() async throws {
    let (body, asked) = try await Router().response(to: .post(name: "PutNote", body: note))
    #expect(try JSONDecoder().decode(API.PutNoteOutput.self, from: body).shelf.name == "ann's n1")
    #expect(asked == 1)
  }
}
