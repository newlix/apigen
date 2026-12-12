func serverText(methods: [Method], apiModule: String, schemaFolder: String) -> String {
  var signedOut = ""
  var signedIn = ""
  var answers = ""
  var wrongVerbs = ""
  for method in methods {
    let function = swiftName(lowercasingFirst(method.name))
    switch method {
    case .get(let name, let output):
      signedOut += "    func \(function)() async throws -> API.\(output)\n"
      answers += "    case .get(name: \"\(name)\"):\n"
      answers += "        return try JSONEncoder().encode(try await signedOut.\(function)())\n"
      wrongVerbs += "    case .post(name: \"\(name)\", _):\n"
      wrongVerbs +=
        "        throw APIRequestError.wrongVerb(method: \"\(name)\", allowed: .get)\n"
    case .post(let name, let input, let output, let access):
      answers += "    case .post(name: \"\(name)\", let body):\n"
      switch access {
      case .signedOut:
        signedOut += "    func \(function)(_ input: API.\(input)) async throws -> API.\(output)\n"
        answers +=
          "        return try JSONEncoder().encode(try await signedOut.\(function)(apiInput(body, of: \"\(name)\")))\n"
      case .signedIn:
        signedIn +=
          "    func \(function)(_ input: API.\(input), as identity: Identity) async throws -> API.\(output)\n"
        answers += "        let identity = try await identity()\n"
        answers +=
          "        return try JSONEncoder().encode(try await signedIn.\(function)(apiInput(body, of: \"\(name)\"), as: identity))\n"
      }
      wrongVerbs += "    case .get(name: \"\(name)\"):\n"
      wrongVerbs +=
        "        throw APIRequestError.wrongVerb(method: \"\(name)\", allowed: .post)\n"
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

      \(signedIn)}


      """
    generics.append("SignedIn: APISignedInHandler")
    handlers.append("signedIn: SignedIn")
    handlers.append("identity: () async throws -> SignedIn.Identity")
    // without it the closure is sent off the caller's actor, and one that reads the actor's state does not compile
    handlers.append("isolation: isolated (any Actor)? = #isolation")
  }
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

    /// Why a request reached no handler. Every other error apiResponse throws is the handler's own\(signedIn.isEmpty ? "" : ", identity's")
    /// or the EncodingError of an output that JSON cannot hold.
    public enum APIRequestError: Error, Equatable, Sendable {
        /// The API has no method of this name: a 404.
        case noSuchMethod(name: String)
        /// The method is sent with the other verb, allowed: a 405.
        case wrongVerb(method: String, allowed: APIVerb)
        /// The body is not the method's input as JSON: a 400.
        case unreadableInput(method: String, why: String)
    }

    /// The JSON of the method's output, from the handler the request names.\(signedIn.isEmpty ? "" : " identity is called for a signed-in\n/// method alone, before its input is read, and what it throws is thrown here.")
    public func apiResponse<\(generics.joined(separator: ", "))>(
        to request: APIRequest, \(handlers.joined(separator: ", "))
    ) async throws -> Data {
        switch request {
    \(answers)\(wrongVerbs)    case .get(let name), .post(let name, _):
            throw APIRequestError.noSuchMethod(name: name)
        }
    }

    """
  if methods.contains(where: { if case .post = $0 { true } else { false } }) {
    out += """

      private func apiInput<Input: Decodable>(_ body: Data, of method: String) throws -> Input {
          do {
              return try JSONDecoder().decode(Input.self, from: body)
          } catch {
              throw APIRequestError.unreadableInput(method: method, why: "\\(error)")
          }
      }

      """
  }
  return out
}
