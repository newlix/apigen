# OneRPC

Agents write this project entirely, and it is fully optimized for agent vibe coding, debugging, and RSI.

Writes both sides' code of an API from one schema: the Swift file a Swift server and its Swift apps compile, and, when
asked, the Kotlin file of an Android app and the Swift file of the server's handlers. The first two hold the API's
types with their JSON names and one client function per method; the server's holds one function per method for the
server to write, so a method the server does not handle does not compile. A missing or null key reads as the field's zero value, so a server can drop a field without breaking an app
already installed. The Swift types are public, `Codable`, `Hashable` and `Sendable`, with a public memberwise init
that takes each field, an optional one (`T?`, `Date?`) defaulting to nil: a field added to the schema is an argument
every place that builds the type gives.

The schema is plain Swift in a folder no target compiles, which `OneRPC` reads as syntax. A method is an enum that
says who calls it and holds what it takes and what it answers; a struct two methods share is declared beside them.
Each struct's `var` properties are its fields, and a field's JSON name is its property's own name (or its raw value
in a `CodingKeys` enum the struct declares).

```swift
// Schema/Notes.swift
import Foundation

struct Note {
  var id: String
  var due: Date?
}

enum PutNote: SignedIn {
  struct Input {
    var note: Note
  }

  struct Output {
    var note: Note
  }
}

enum ListNotes: Get {
  struct Output {
    var notes: [Note]
  }
}

struct ErrorBody: Error {
  var code: String
  var message: String
}
```

- `enum Name: SignedIn` is a method of a signed-in caller, `enum Name: SignedOut` one called before sign-in; each
  holds `struct Input` and `struct Output`, with no fields when it takes or answers nothing. Its path is the path
  prefix and `Name`, sent as a POST of its input's JSON.
- `enum Name: Get` holds `struct Output` alone: it is sent as a GET with no body and called signed out, as a cache in
  front of the server can answer it.
- A schema struct outside the methods is one their fields hold, or the one written `: Error`, the schema's error
  body: every schema has exactly one, the body of each response of another status than 200, which a client function
  throws and a server's failure gives. It has a field at least. One no method reaches or that inherits more is refused.
- A file's top level holds `import` lines, schema structs and methods, nothing else: a struct inside another
  declaration is refused, and so is an enum with no marker (a field holds no enum: write it as `String`).
- A method's name begins with a capital letter and is ASCII letters, digits and `_`, as its path is; it is no
  struct's name and no name the generated files use. Its `Input` and `Output` are its own: no field holds them.

```swift
// swift-tools-version: 6.2
// Package.swift: only the generate executable depends on OneRPC, which brings swift-syntax; the test target
// depends on generate, and no target the server or an app links depends on either
import PackageDescription

let package = Package(
  name: "server",
  platforms: [.macOS(.v13)],
  dependencies: [.package(url: "https://github.com/newlix/OneRPC.git", branch: "main")],
  targets: [
    .target(name: "API"),
    .executableTarget(name: "generate", dependencies: [.product(name: "OneRPC", package: "OneRPC")]),
    .testTarget(name: "GenerateTests", dependencies: ["generate"]),
  ]
)
```

```swift
// Sources/generate/main.swift
import Foundation
import OneRPC

func config() -> Config {
  Config(
    pathPrefix: "v1/", schemaFolder: "Schema/", swiftFolder: "Sources/API/",
    kotlin: Kotlin(sourceRoot: "android/app/src/main/java/", package: "app.api"), server: nil)
}

do {
  try write(config(), root: URL(fileURLWithPath: "."))
} catch {
  print(error)
  exit(1)
}
```

`swift run generate`, from the package's folder, writes the files. A test of the repository reads the same `config()`
and fails while a generated file differs from what the schema generates. It binds the paths first, so its failure
prints them:

```swift
// Tests/GenerateTests/GenerateTests.swift
import Foundation
import OneRPC
import Testing

@testable import generate

@Test func theGeneratedFilesAreWhatTheSchemaGenerates() throws {
  let root = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
  let stale = try staleFiles(config(), root: root)
  #expect(stale == [], "not what Schema/ generates: swift run generate, and commit the result")
}
```

## Config

- `pathPrefix`: what every method's path starts with, relative to the server's base URL: `""` or folders each ending
  in a slash, `"v1/"`. The Swift file holds it as `API.pathPrefix`.
- `schemaFolder`: the schema's folder, ending in `/`, read with its subfolders.
- `swiftFolder`: the folder `API.generated.swift` is written to, a target the server and the apps compile.
- `kotlin`: `Kotlin(sourceRoot:package:)`, the Kotlin source root folder and the package the file declares
  (`app.api`); the file is `Api.generated.kt` under the package's folders,
  `android/app/src/main/java/app/api/Api.generated.kt`. `kotlin: nil` writes no Kotlin file.
- `server`: `Server(folder:apiModule:)`, the folder `API.server.generated.swift`, the server's handlers, is written
  to, and the module that compiles `API.generated.swift`, which it imports. The folder is another than `swiftFolder`,
  a target the apps do not compile. `server: nil` writes none.
- Each folder is relative to the root given and ends in `/`; it may leave root (`../android/`). `swiftFolder` and
  `server.folder` are outside `schemaFolder`. The files' names are fixed, so tools and agents can tell a generated
  file by its name, and generating overwrites no other file.

## Client

Each method is a function on `APITransport` (in Kotlin, `ApiTransport`), which the app implements with `send` alone:
it sends the request's verb, path and body and returns the status and body the server answered, whatever the status.
The function writes its input and reads its output itself, so the wire format is no coder of the app's. Who needs a
token is `send`'s business. A method whose `Input` has no field has a function that takes no input, `ping()`, and
posts `{}`; one whose `Output` has no field has a function that returns nothing, and reads any JSON as its answer (in
Kotlin, any JSON object). No type is generated for either.

```swift
struct HTTP: APITransport {
  let server: URL

  func send(_ request: APIRequest) async throws -> APIResponse {
    var sent = URLRequest(url: server.appending(path: request.path))
    sent.httpMethod = request.verb.rawValue
    sent.httpBody = request.body
    let (body, answer) = try await URLSession.shared.data(for: sent)
    guard let answer = answer as? HTTPURLResponse else { throw URLError(.badServerResponse) }
    return APIResponse(status: answer.statusCode, body: body)
  }
}

let output = try await HTTP(server: server).putNote(API.PutNote.Input(note: note))
```

`send` reads the request's `verb`, `path` and `body`; its cases, `.get(name:)` and `.post(name:body:)`, are what a
server gives `apiAnswer`. A function throws `APICallError<Failure>`, `Failure` being what `send` throws, each case
with the method's name: `.sendFailed` with what `send` threw, a timeout after the request reached the server too, so
the server may have run the method; `.refused` for an answer of another status than 200, with the status and the
schema's error body read from it; `.unreadableAnswer` for a body that is not JSON of what its status says it holds;
and `.unwritableInput` for an input JSON cannot hold, before anything is sent. In Kotlin a function throws
`ApiRefused`, `ApiUnreadableAnswer` or `ApiUnwritableInput`, each an `ApiCallException`, and what `send` threw as it
is.

```swift
do {
  try await http.putNote(input)
} catch .refused(_, 409, let error) {
  show(error.message)
}
```

A missing key reads as its zero value in the error body too, so any JSON object another machine answered with (a
proxy's 502) is `.refused` with no field set, told apart by its status.

## Server

The server's file holds `apiAnswer`, `APIAnswer`, `APIFailure`, `APIUnanswered` and the handler protocols, two, each
with one function per method: `APISignedOutHandler`, and `APISignedInHandler`, whose functions also take who calls, a
type the server chooses as `Identity`. A function throws `Failure`, the one error type the server chooses for both
protocols and for `identity`. It is an `APIFailure`: it gives the `status` and the `body`, the schema's error body, of
the response it is answered as, and the body of a request `apiAnswer` answers itself. A method whose `Input` has no
field has a function that takes no input (a signed-in one, who calls alone: `func signOut(as identity: Identity)`),
and one whose `Output` has no field has a function that returns nothing. An API with no method of one kind has no
protocol of that kind. The file imports Foundation and `apiModule` alone.

```swift
enum Refused: APIFailure {
  case notSignedIn
  case noSuchNote(id: String)

  var status: Int {
    switch self {
    case .notSignedIn: 401
    case .noSuchNote: 404
    }
  }

  var body: API.ErrorBody { … }

  static func body(of unanswered: APIUnanswered) -> API.ErrorBody {
    switch unanswered {
    case .noSuchMethod: API.ErrorBody(code: "noSuchMethod", message: "")
    case .wrongVerb: API.ErrorBody(code: "wrongVerb", message: "")
    case .unreadableInput: API.ErrorBody(code: "unreadableInput", message: "")
    case .unwritableOutput: API.ErrorBody(code: "serverFault", message: "")
    }
  }
}
```

```swift
struct SignedIn: APISignedInHandler {
  func putNote(_ input: API.PutNote.Input, as identity: UserID) async throws(Refused) -> API.PutNote.Output {
    …
  }
}
```

`apiAnswer` answers one request: the server gives it `.post(name:body:)` or `.get(name:)`, the name being the
path after `API.pathPrefix` and the body the bytes the server read and bounded, its handlers, and `identity`, which
reads who calls from the request and throws when nobody is signed in. It calls `identity` for a signed-in method
alone, before it reads the input. It starts no task of its own, and when the API has a signed-in method it runs on the
caller's actor, so `identity` may read what that actor holds.

```swift
let answer = await apiAnswer(
  to: .post(name: name, body: requestBody), signedOut: SignedOut(), signedIn: SignedIn()
) { () async throws(Refused) in try await userID(of: request) }
```

It throws nothing: every request gets an `APIAnswer<Refused>`. The server sends its `response`, the status and body of
an `APIResponse`, as they are, and logs its `outcome`, what the response was answered from. `.output(method:)` is a
handled request: a 200 with the output as JSON, its keys sorted, the same bytes each time, `{}` for a method with no
output. `.failed(method:_:)` holds what the handler or `identity` threw, answered as its `status` with its `body` as
JSON; a 200 is an output's alone, so a failure that gives 200 is answered 500. `.unanswered` holds the `APIUnanswered`
of a request `apiAnswer` answers itself, with its own status and `Failure.body(of:)`: `.noSuchMethod`, a name that is
not a method's letter for letter (404); `.wrongVerb`, a get that was posted or a post that was got (405);
`.unreadableInput`, a body that is not the method's input, or for a method with no input no JSON at all (400);
`.unwritableOutput`, an output JSON cannot hold, a `Double` that is no number (500). An error body JSON cannot hold is
answered 500 with `{}`, under the outcome it was the body of, and `unwritableErrorBody` says why; it is nil for every
other answer. The `identity` closure says its type, `() async throws(Refused) in`, even one that throws nothing: the
compiler refuses it without.

A field is written `var name: Type`, where the name begins with a small letter and is not `self` or `hashValue` (a
JSON name of another spelling is a case's raw value in `CodingKeys`), and the type is `String`, `Bool`, `Int`, `Int64`
(Kotlin `Long` for both; 64 bits on every server and phone these run on), `Double`, `Date?`, `T?` (never `T??`), `[T]`
or a schema struct, found by its own name, which begins with a capital letter. A schema struct holds fields and a
`CodingKeys` enum, nothing else, and its `CodingKeys` holds cases alone, one for each field.

What `generate`, `write` and `staleFiles` cannot write they refuse by throwing one `Refusal`, every fault on a line
of its own (a file that cannot be read or written throws Foundation's own error): the `Config`'s by its values'
order, and with one the schema is not read; else the schema's by file path then line, each with the way to write it:

```
OneRPC: Schema/Notes.swift:5: Note.due has type Date; a time is a field of type Date?, nil for no time
OneRPC: Schema/Notes.swift:11: Body is declared inside PutNote.Input; declare it at the top level
```

A word Swift or Kotlin reserves is written between backticks.

## Time

A time is a field of type `Date?`, the one form for it: `Date`, `[Date]`, `Date??` and `Foundation.Date?` are refused.

On the wire it is the whole number of milliseconds since 1970 in UTC, `1796976000123`, which JavaScript's
`Date.getTime()` gives and `new Date(ms)` takes; no time is no key as Swift writes it and `null` as Kotlin does, and
both read either. The apps hold a Swift `Date?` and a Kotlin `kotlin.time.Instant?`, `nil` and `null` for no time or a
missing key; the generated types read and write the number themselves, so the client's and the server's coders need
no date strategy, and a coder of the app's own (a cache on disk) reads and writes the same whatever its date strategy.
A time the app made is written as the nearest millisecond by both: a Swift `Date` holds seconds as a `Double`, a hair
under some whole milliseconds, so dropping what is finer would write the millisecond before.

## Tests

The wire format (JSON names, zero values for missing keys, number precision, times) is tested on this module's own schema,
`Tests/OneRPCTests/Fixtures/Wire.swift`, whose fields hold every shape `generate` takes; a test fails when it takes a
shape no such field holds. `integration/` holds what the module writes from it: the two generated API files and the
server's, a sample of every type in `wire.json`, and each app's wire tests; the client tests and the server tests
beside them are written by hand. Each number's sample is one a narrower reader changes (an odd
`Int` or `Int64` above 2^53, a `Double` a third past an integer, a time off the whole second). `swift test` fails
while a file under `integration/` is stale, and `ONERPC_UPDATE=1 swift test` rewrites them.

`./integration.sh <mac-ssh-host>`, from Linux, runs these and prints each as ran and passed, FAILED or NOT RUN, with
what a failing test wanted and got:
- generated: the module's test that `integration/` holds what the module writes now;
- Swift: `swift test` in `integration/swift`, on Linux and on the Mac given. The wire tests: every type decodes its
  sample and encodes it back digit for digit, reads a missing, null or unknown key as its zero values, is built by its
  memberwise init (with each argument that is not optional, the optional ones nil; in Kotlin with no argument) as a
  dictionary key apart from one of another `Int`, and writes a time the app made as the nearest millisecond and
  refuses a text where a time goes. The client tests: a function sends its verb, its path and its input's JSON, reads
  its output, takes no input and returns nothing for a method that has none, and throws each case of `APICallError`.
  The server tests: `apiAnswer` answers each kind of method from its handler, one with no input or no output too,
  writes the same bytes each time, answers each failure and each unanswered request with its status and error body and
  gives its outcome, and answers each client function given it as the transport;
- missing conformance: on Linux, the tests' handlers without one method's function, and their failure without its body
  of an unanswered request, do not compile;
- Kotlin: `./gradlew test` in `integration/kotlin`, the same wire tests and client tests.

It exits non-zero unless each ran and passed.

## Gate

```
scripts/gate.sh <mac-ssh-host>
```

swift-format's lint with `.swift-format`, no `@testable` in `Tests/AcceptanceTests`, the build with every warning
an error, `swift test`, and `./integration.sh`; it prints each step with its seconds, then `gate: ok`. Both scripts
run `swift test` with `ONERPC_UPDATE` unset: they check `integration/` and never rewrite it.
