import App
import Foundation
import Testing

private struct Offline: Error, Equatable {}

private actor Sent {
  var requests: [APIRequest] = []

  func add(_ request: APIRequest) {
    requests.append(request)
  }
}

/// Answers every request with one answer and keeps what it was sent.
private struct Transport: APITransport {
  let answer: Result<APIResponse, Offline>
  let sent = Sent()

  init(status: Int, body: String) {
    answer = .success(APIResponse(status: status, body: Data(body.utf8)))
  }

  init(throwing error: Offline) {
    answer = .failure(error)
  }

  func send(_ request: APIRequest) async throws(Offline) -> APIResponse {
    await sent.add(request)
    return try answer.get()
  }
}

private func note(id: String, due: Date? = nil) -> API.Note {
  API.Note(
    id: id, body: "", pinned: false, tags: [], length: 0, revision: 0, limit: nil, edits: [],
    title: nil, locked: nil, flags: [], words: 0, views: nil, marks: [], due: due)
}

private func shelf(name: String) -> API.Shelf {
  API.Shelf(
    name: name, notes: [], top: nil, weight: 0, rating: nil, heights: [], rows: [], slots: [],
    labels: nil, opened: nil, aliases: nil)
}

struct APIClientTests {
  @Test func aPostIsSentAsItsInputsJSONToItsMethodsPathAndItsOutputIsRead() async throws {
    let transport = Transport(status: 200, body: #"{"shelf":{"name":"inbox"}}"#)
    let input = API.PutNote.Input(note: note(id: "n1"), shelf: "inbox")
    let output = try await transport.putNote(input)
    #expect(output == API.PutNote.Output(shelf: shelf(name: "inbox")))
    let sent = await transport.sent.requests
    let request = try #require(sent.first)
    #expect(sent.count == 1)
    #expect(request.verb.rawValue == "POST")
    #expect(request.path == "v1/PutNote")
    let body = try #require(request.body)
    #expect(try JSONDecoder().decode(API.PutNote.Input.self, from: body) == input)
    #expect(String(decoding: body, as: UTF8.self).hasPrefix(#"{"note":{"body":"","edits":[],"#))
  }

  @Test func aGetIsSentToItsMethodsPathWithNoBody() async throws {
    let transport = Transport(status: 200, body: #"{"url_path":"shelves"}"#)
    let output = try await transport.listShelves()
    #expect(output.urlPath == "shelves")
    let sent = await transport.sent.requests
    #expect(sent == [.get(name: "ListShelves")])
    #expect(sent.map(\.verb.rawValue) == ["GET"])
    #expect(sent.map(\.path) == ["v1/ListShelves"])
    #expect(sent.map(\.body) == [nil])
  }

  @Test(arguments: [404, 204])
  func anAnswerOfAnotherStatusThan200IsThrownWithItsStatusAndTheErrorBody(status: Int) async {
    let transport = Transport(status: status, body: #"{"code":"gone"}"#)
    let gone = API.ErrorBody(code: "gone", message: "", retryAfter: 0)
    await #expect(
      throws: APICallError<Offline>.refused(method: "ListShelves", status: status, error: gone)
    ) {
      try await transport.listShelves()
    }
  }

  @Test func anotherStatusWithAJSONObjectThatIsNotTheServersIsRefusedWithNoFieldSet() async {
    let transport = Transport(status: 502, body: #"{"error":"bad gateway"}"#)
    let noFieldSet = API.ErrorBody(code: "", message: "", retryAfter: 0)
    await #expect(
      throws: APICallError<Offline>.refused(method: "ListShelves", status: 502, error: noFieldSet)
    ) {
      try await transport.listShelves()
    }
  }

  @Test(arguments: ["a proxy's page", "", "[]", "7", "null", #""gone""#])
  func anotherStatusWhoseBodyIsNoJSONObjectIsThrownAsUnreadableWithTheAnswer(body: String) async {
    let transport = Transport(status: 502, body: body)
    let answered = APIResponse(status: 502, body: Data(body.utf8))
    do {
      let output = try await transport.listShelves()
      Issue.record("listShelves read \(output) from a 502")
    } catch .unreadableAnswer(let method, let response, let why) {
      #expect(method == "ListShelves")
      #expect(response == answered)
      #expect(!why.isEmpty)
    } catch {
      Issue.record("listShelves threw \(error), not unreadableAnswer")
    }
  }

  @Test func a200WhoseBodyIsNotTheOutputIsThrownAsUnreadableWithTheAnswer() async {
    let transport = Transport(status: 200, body: "a proxy's page")
    let answered = APIResponse(status: 200, body: Data("a proxy's page".utf8))
    do {
      let output = try await transport.listShelves()
      Issue.record("listShelves read \(output) from a body that is no JSON")
    } catch .unreadableAnswer(let method, let response, let why) {
      #expect(method == "ListShelves")
      #expect(response == answered)
      #expect(!why.isEmpty)
    } catch {
      Issue.record("listShelves threw \(error), not unreadableAnswer")
    }
  }

  @Test func whatSendThrowsIsThrownAsSendFailed() async {
    let transport = Transport(throwing: Offline())
    await #expect(
      throws: APICallError<Offline>.sendFailed(method: "ListShelves", failure: Offline())
    ) {
      try await transport.listShelves()
    }
  }

  @Test func aMethodWithNoInputIsPostedAnEmptyObjectAndOneWithNoOutputReturnsNothing() async throws
  {
    let nothing = Transport(status: 200, body: "{}")
    let pinged: Void = try await nothing.ping()
    let dropped: Void = try await nothing.dropNote(API.DropNote.Input(id: "n1"))
    #expect(pinged == dropped)
    #expect(
      await nothing.sent.requests == [
        .post(name: "Ping", body: Data("{}".utf8)),
        .post(name: "DropNote", body: Data(#"{"id":"n1"}"#.utf8)),
      ])
    let named = Transport(status: 200, body: #"{"name":"ann"}"#)
    #expect(try await named.whoAmI() == API.WhoAmI.Output(name: "ann"))
    #expect(await named.sent.requests == [.post(name: "WhoAmI", body: Data("{}".utf8))])
  }

  @Test(arguments: [
    ("{}", true), (#"{"name":"ann"}"#, true), ("[]", true), ("7", true), ("no JSON", false),
    ("", false),
  ])
  func aMethodWithNoOutputReadsAnyJSONAndThrowsAnotherBodyAsUnreadable(body: String, isRead: Bool)
    async
  {
    let transport = Transport(status: 200, body: body)
    do {
      try await transport.ping()
      #expect(isRead, "ping read \(body)")
    } catch .unreadableAnswer(let method, let response, _) {
      #expect(!isRead, "ping did not read \(body)")
      #expect(method == "Ping")
      #expect(response == APIResponse(status: 200, body: Data(body.utf8)))
    } catch {
      Issue.record("ping threw \(error), not unreadableAnswer")
    }
  }

  @Test func anInputJSONCannotHoldIsThrownAndNothingIsSent() async {
    let transport = Transport(status: 200, body: "{}")
    let endless = API.PutNote.Input(
      note: note(id: "", due: Date(timeIntervalSince1970: .infinity)), shelf: "")
    do {
      let output = try await transport.putNote(endless)
      Issue.record("putNote sent a time that is no number and read \(output)")
    } catch .unwritableInput(let method, let why) {
      #expect(method == "PutNote")
      #expect(!why.isEmpty)
    } catch {
      Issue.record("putNote threw \(error), not unwritableInput")
    }
    #expect(await transport.sent.requests == [])
  }
}
