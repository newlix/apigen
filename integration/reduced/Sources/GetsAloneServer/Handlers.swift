import Foundation
import GetsAloneAPI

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

struct SignedOut: APISignedOutHandler {
  func listNotes() async throws(Refused) -> API.ListNotes.Output {
    API.ListNotes.Output(notes: [])
  }
}

/// The generated client with no HTTP between: each request goes to apiAnswer as the server would give it.
struct Loopback: APITransport {
  typealias Failure = Never

  func send(_ request: APIRequest) async -> APIResponse {
    await apiAnswer(to: request, signedOut: SignedOut()).response
  }
}

func called() async throws(APICallError<Never>) -> API.ListNotes.Output {
  try await Loopback().listNotes()
}
