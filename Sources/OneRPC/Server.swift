func serverText(
  methods: [Method], errorBody: String, apiModule: String, schemaFolder: String
) -> String {
  var signedOut = ""
  var signedIn = ""
  var answers = ""
  var wrongVerbs = ""
  for method in methods {
    let function = swiftName(lowercasingFirst(method.name))
    let handled = { (output: String, call: String) in
      """
                  let output: API.\(output)
                  do { output = try await \(call) } catch { throw .failure(error) }
                  return APIResponse(status: 200, body: try Failed.output(output, of: "\(method.name)"))

      """
    }
    let name = method.name
    let output = method.output.name
    switch method.call {
    case .get:
      signedOut += "    func \(function)() async throws(Failure) -> API.\(output)\n"
      answers += "        case .get(name: \"\(name)\"):\n"
      answers += handled(output, "signedOut.\(function)()")
      wrongVerbs += "        case .post(name: \"\(name)\", _):\n"
      wrongVerbs +=
        "            throw .unanswered(.wrongVerb(method: \"\(name)\", allowed: .get))\n"
    case .post(let input, let access):
      let input = input.name
      answers += "        case .post(name: \"\(name)\", let body):\n"
      let read = "            let input: API.\(input) = try Failed.input(body, of: \"\(name)\")\n"
      switch access {
      case .signedOut:
        signedOut +=
          "    func \(function)(_ input: API.\(input)) async throws(Failure) -> API.\(output)\n"
        answers += read + handled(output, "signedOut.\(function)(input)")
      case .signedIn:
        signedIn +=
          "    func \(function)(_ input: API.\(input), as identity: Identity) async throws(Failure) -> API.\(output)\n"
        answers += "            let caller: SignedIn.Identity\n"
        answers +=
          "            do { caller = try await identity() } catch { throw .failure(error) }\n"
        answers += read + handled(output, "signedIn.\(function)(input, as: caller)")
      }
      wrongVerbs += "        case .get(name: \"\(name)\"):\n"
      wrongVerbs +=
        "            throw .unanswered(.wrongVerb(method: \"\(name)\", allowed: .post))\n"
    }
  }
  var out = header(schemaFolder: schemaFolder)
  out += """

    import Foundation
    import \(apiModule)


    """
  var generics: [String] = []
  var handlers: [String] = []
  if !signedOut.isEmpty {
    out += """
      /// The methods a caller has before it signs in.
      public protocol APISignedOutHandler: Sendable {
          /// What a method throws: an APIFailure, answered as its status and body.
          associatedtype Failure: APIFailure

      \(signedOut)}


      """
    generics.append("SignedOut: APISignedOutHandler")
    handlers.append("signedOut: SignedOut")
  }
  if !signedIn.isEmpty {
    out += """
      /// The methods of a signed-in caller, each given who calls.
      public protocol APISignedInHandler: Sendable {
          /// Who calls, as the server knows them.
          associatedtype Identity: Sendable
          /// What a method throws: an APIFailure, answered as its status and body.
          associatedtype Failure: APIFailure

      \(signedIn)}


      """
    generics.append("SignedIn: APISignedInHandler")
    handlers.append("signedIn: SignedIn")
    handlers.append("identity: () async throws(SignedIn.Failure) -> SignedIn.Identity")
    // without it the closure is sent off the caller's actor, and one that reads the actor's state does not compile
    handlers.append("isolation: isolated (any Actor)? = #isolation")
  }
  let failure = signedIn.isEmpty ? "SignedOut.Failure" : "SignedIn.Failure"
  let oneFailure =
    signedOut.isEmpty || signedIn.isEmpty ? "" : " where SignedOut.Failure == SignedIn.Failure"
  let hasPost = methods.contains { if case .post = $0.call { true } else { false } }
  out += """
    /// A request apiResponse answers itself, with neither a handler's output nor what one threw, and why.
    public enum APIUnanswered: Hashable, Sendable {
        /// The API has no method of this name.
        case noSuchMethod(name: String)
        /// The method is sent with the other verb, allowed.
        case wrongVerb(method: String, allowed: APIVerb)
        /// The body is not the method's input as JSON.
        case unreadableInput(method: String, why: String)
        /// The handler's output is one JSON cannot hold (a Double that is no number): the server's fault.
        case unwritableOutput(method: String, why: String)

        /// The status apiResponse answers it with.
        public var status: Int {
            switch self {
            case .noSuchMethod: 404
            case .wrongVerb: 405
            case .unreadableInput: 400
            case .unwritableOutput: 500
            }
        }
    }

    /// What a handler throws: the response the caller is answered with in place of the method's output.
    public protocol APIFailure: Error {
        /// The status of its response. 200 is an output's alone: a failure that gives it is answered 500.
        var status: Int { get }
        var body: API.\(errorBody) { get }
        /// What the caller is told when apiResponse answers the request itself, under that case's own status.
        static func body(of unanswered: APIUnanswered) -> API.\(errorBody)
    }

    /// The answer to one request, whatever comes of it: 200 and the JSON of the method's output, its keys sorted,
    /// from the handler the request names; the status and the JSON of the body of what was thrown; or, for a request
    /// it answers itself, an APIUnanswered's status and the JSON of Failure.body(of:).\(signedIn.isEmpty ? "" : " identity is called for a\n/// signed-in method alone, before its input is read.")
    public func apiResponse<\(generics.joined(separator: ", "))>(
        to request: APIRequest, \(handlers.joined(separator: ", "))
    ) async -> APIResponse\(oneFailure) {
        typealias Failed = APIAnswerError<\(failure)>
        do throws(Failed) {
            switch request {
    \(answers)\(wrongVerbs)        case .get(let name), .post(let name, _):
                throw .unanswered(.noSuchMethod(name: name))
            }
        } catch {
            return error.response
        }
    }

    private enum APIAnswerError<Failure: APIFailure>: Error {
        case unanswered(APIUnanswered)
        case failure(Failure)

        var response: APIResponse {
            let status: Int
            let body: API.\(errorBody)
            switch self {
            case .unanswered(let unanswered):
                status = unanswered.status
                body = Failure.body(of: unanswered)
            case .failure(let failure):
                status = failure.status == 200 ? 500 : failure.status
                body = failure.body
            }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            do {
                return APIResponse(status: status, body: try encoder.encode(body))
            } catch {
                // the error body holds a number JSON cannot write: {} reads as the error body with no field set
                return APIResponse(status: 500, body: Data("{}".utf8))
            }
        }

    \(hasPost ? serverInput : "")    static func output<Output: Encodable>(_ output: Output, of method: String) throws(Self) -> Data {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            do {
                return try encoder.encode(output)
            } catch {
                throw .unanswered(.unwritableOutput(method: method, why: "\\(error)"))
            }
        }
    }

    """
  return out
}

private let serverInput = #"""
      static func input<Input: Decodable>(_ body: Data, of method: String) throws(Self) -> Input {
          do {
              return try JSONDecoder().decode(Input.self, from: body)
          } catch {
              throw .unanswered(.unreadableInput(method: method, why: "\(error)"))
          }
      }


  """#
