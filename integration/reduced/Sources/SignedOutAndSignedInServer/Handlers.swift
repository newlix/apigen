import Foundation
import SignedOutAndSignedInAPI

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
  func signIn(_ input: API.SignIn.Input) async throws(Refused) -> API.SignIn.Output {
    API.SignIn.Output(token: input.name)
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
    await apiAnswer(to: request, signedOut: SignedOut(), signedIn: SignedIn()) {
      () throws(Refused) in "ann"
    }.response
  }
}

func called() async throws(APICallError<Never>) -> API.SignIn.Output {
  try await Loopback().signIn(API.SignIn.Input(name: "ann"))
}
