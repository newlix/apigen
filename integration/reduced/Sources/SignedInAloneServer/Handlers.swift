import Foundation
import SignedInAloneAPI

struct Refused: APIFailure {
  var status: Int { 401 }
  var body: API.ErrorBody { API.ErrorBody(code: "notSignedIn") }

  static func body(of unanswered: APIUnanswered) -> API.ErrorBody {
    switch unanswered {
    case .noSuchMethod: API.ErrorBody(code: "noSuchMethod")
    case .wrongVerb: API.ErrorBody(code: "wrongVerb")
    case .unreadableInput: API.ErrorBody(code: "unreadableInput")
    case .unwritableOutput: API.ErrorBody(code: "unwritableOutput")
    }
  }
}

struct SignedIn: APISignedInHandler {
  func putNote(_ input: API.PutNote.Input, as identity: String) async throws(Refused)
    -> API.PutNote.Output
  {
    API.PutNote.Output(notes: [identity + "'s " + input.note])
  }
}

/// The generated client with no HTTP between: each request goes to apiAnswer as the server would give it.
struct Loopback: APITransport {
  typealias Failure = Never

  func send(_ request: APIRequest) async -> APIResponse {
    await apiAnswer(to: request, signedIn: SignedIn()) { () throws(Refused) in "ann" }.response
  }
}

func called() async throws(APICallError<Never>) -> API.PutNote.Output {
  try await Loopback().putNote(API.PutNote.Input(note: "milk"))
}
