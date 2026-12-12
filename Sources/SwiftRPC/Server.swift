func serverText(methods: [Method], apiModule: String, schemaFolder: String) -> String {
  var signedOut = ""
  var signedIn = ""
  var answers = ""
  var wrongVerbs = ""
  for method in methods {
    let function = swiftName(lowercasingFirst(method.name))
    let handled = { (output: String, call: String) in
      """
              let output: API.\(output)
              do { output = try await \(call) } catch { throw .handler(error) }
              return try Failed.output(output, of: "\(method.name)")

      """
    }
    switch method {
    case .get(let name, let output):
      signedOut += "    func \(function)() async throws(Failure) -> API.\(output)\n"
      answers += "    case .get(name: \"\(name)\"):\n"
      answers += handled(output, "signedOut.\(function)()")
      wrongVerbs += "    case .post(name: \"\(name)\", _):\n"
      wrongVerbs += "        throw .wrongVerb(method: \"\(name)\", allowed: .get)\n"
    case .post(let name, let input, let output, let access):
      answers += "    case .post(name: \"\(name)\", let body):\n"
      let read = "        let input: API.\(input) = try Failed.input(body, of: \"\(name)\")\n"
      switch access {
      case .signedOut:
        signedOut +=
          "    func \(function)(_ input: API.\(input)) async throws(Failure) -> API.\(output)\n"
        answers += read + handled(output, "signedOut.\(function)(input)")
      case .signedIn:
        signedIn +=
          "    func \(function)(_ input: API.\(input), as identity: Identity) async throws(Failure) -> API.\(output)\n"
        answers += "        let caller: SignedIn.Identity\n"
        answers += "        do { caller = try await identity() } catch { throw .handler(error) }\n"
        answers += read + handled(output, "signedIn.\(function)(input, as: caller)")
      }
      wrongVerbs += "    case .get(name: \"\(name)\"):\n"
      wrongVerbs += "        throw .wrongVerb(method: \"\(name)\", allowed: .post)\n"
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
          /// What a method throws, the one type the server answers an error from.
          associatedtype Failure: Error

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
          /// What a method throws, the one type the server answers an error from.
          associatedtype Failure: Error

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
  let hasPost = methods.contains { if case .post = $0 { true } else { false } }
  out += """
    /// What the server read of one HTTP request: name is the path after API.pathPrefix.
    public enum APIRequest: Sendable {
        case get(name: String)
        case post(name: String, body: Data)
    }

    public enum APIVerb: String, Sendable {
        case get = "GET"
        case post = "POST"
    }

    /// Everything apiResponse throws.
    public enum APIResponseError<Failure: Error>: Error {
        /// The API has no method of this name: a 404.
        case noSuchMethod(name: String)
        /// The method is sent with the other verb, allowed: a 405.
        case wrongVerb(method: String, allowed: APIVerb)
        /// The body is not the method's input as JSON: a 400.
        case unreadableInput(method: String, why: String)
        /// The handler's output is one JSON cannot hold (a Double that is no number): the server's fault.
        case unwritableOutput(method: String, why: String)
        /// What the method's handler\(signedIn.isEmpty ? "" : ", or identity,") threw.
        case handler(Failure)
    }

    extension APIResponseError: Equatable where Failure: Equatable {}

    /// The JSON of the method's output, its keys sorted, from the handler the request names.\(signedIn.isEmpty ? "" : " identity is called\n/// for a signed-in method alone, before its input is read.")
    public func apiResponse<\(generics.joined(separator: ", "))>(
        to request: APIRequest, \(handlers.joined(separator: ", "))
    ) async throws(APIResponseError<\(failure)>) -> Data\(oneFailure) {
        typealias Failed = APIResponseError<\(failure)>
        switch request {
    \(answers)\(wrongVerbs)    case .get(let name), .post(let name, _):
            throw .noSuchMethod(name: name)
        }
    }

    private extension APIResponseError {
    \(hasPost ? serverInput : "")    static func output<Output: Encodable>(_ output: Output, of method: String) throws(Self) -> Data {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            do {
                return try encoder.encode(output)
            } catch {
                throw .unwritableOutput(method: method, why: "\\(error)")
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
              throw .unreadableInput(method: method, why: "\(error)")
          }
      }


  """#
