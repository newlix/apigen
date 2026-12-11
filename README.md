# swift-rpc

Agents write this project entirely, and it is fully optimized for agent vibe coding, debugging, and RSI.

Writes both sides' code of an API from one schema: the Swift file a Swift server and its Swift apps compile, and, when
asked, the Kotlin file of an Android app. Each holds the API's types with their JSON names and one client function per
method. A missing or null key reads as the field's zero value, so a server can drop a field without breaking an app
already installed. The Swift types are public, `Codable`, `Hashable` and `Sendable`, with a public memberwise init
whose every argument defaults to its field's zero value.

The schema is plain Swift structs in a folder no target compiles. `SwiftRPC` reads it as syntax: each struct's `var`
properties are its fields, a field's JSON name is its property's own name (or its raw value in a `CodingKeys` enum the
struct declares), and `Config` lists the methods and any other types the apps use.

```swift
// Schema/Note.swift
import Foundation

struct Note {
  var id: String
  var due: Date?
}

struct PutNoteInput {
  var note: Note
}

struct PutNoteOutput {
  var note: Note
}

struct ErrorBody {
  var code: String
  var message: String
}
```

```swift
// swift-tools-version: 6.2
// Package.swift: only the generate executable depends on SwiftRPC, which brings swift-syntax; the test target
// depends on generate, and no target the server or an app links depends on either
import PackageDescription

let package = Package(
  name: "server",
  platforms: [.macOS(.v13)],
  dependencies: [.package(url: "https://github.com/newlix/swift-rpc.git", branch: "main")],
  targets: [
    .target(name: "API"),
    .executableTarget(name: "generate", dependencies: [.product(name: "SwiftRPC", package: "swift-rpc")]),
    .testTarget(name: "GenerateTests", dependencies: ["generate"]),
  ]
)
```

```swift
// Sources/generate/main.swift
import Foundation
import SwiftRPC

func config() -> Config {
  Config(
    methods: [.post(name: "PutNote", input: "PutNoteInput", output: "PutNoteOutput")],
    otherTypes: ["ErrorBody"], pathPrefix: "v1/", schemaFolder: "Schema/",
    swiftFile: "Sources/API/API.generated.swift",
    kotlin: Kotlin(file: "android/app/src/main/java/app/api/Api.generated.kt", package: "app.api"))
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
import SwiftRPC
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

- `methods`: the calls an app makes, each `.post(name:input:output:)` or `.get(name:output:)`. A get is sent as a
  GET with no body, and has no Kotlin client. A method the apps never call is left out.
- `otherTypes`: the types the apps read besides the methods' inputs and outputs (an error response's body).
- `pathPrefix`: what every method's path starts with, relative to the server's base URL: `""` or folders each ending
  in a slash, `"v1/"`. The generated files hold it as `API.pathPrefix` and `API_PATH_PREFIX`.
- `schemaFolder`: the schema's folder, ending in `/`, read with its subfolders.
- `swiftFile`, `kotlin.file`: where the files go, relative to the root given; a path may leave it
  (`../android/…`), and `swiftFile` is outside `schemaFolder`. Name them `*.generated.swift` and `*.generated.kt`, so
  tools and agents can tell a generated file by its name. `kotlin.package` is the package the Kotlin file declares
  (`app.api`). `kotlin: nil` writes no Kotlin file.

The generated client functions call `APITransport.post` (and `get`), which the app implements; in Kotlin,
`ApiTransport.post`, which writes and reads with `ApiJson`. Who needs a token is that transport's business.

A field is written `var name: Type`, where the name begins with a small letter and is not `self` or `hashValue` (a
JSON name of another spelling is a case's raw value in `CodingKeys`), and the type is `String`, `Bool`, `Int`, `Int64`
(Kotlin `Long` for both; 64 bits on every server and phone these run on), `Double`, `Date?`, `T?`, `[T]` or a struct of the schema, found by its
own name, which begins with a capital letter, wherever it is declared. A schema struct holds fields, a `CodingKeys` enum and nested structs, nothing else,
and its `CodingKeys` holds cases alone, one for each field.

What `generate`, `write` and `staleFiles` cannot write they refuse by throwing a `Refusal`. One about the schema opens
with its file and line and names the type, the field and the way to write it; one about the `Config` names its value:

```
swift-rpc: Schema/Note.swift:6: Note.due has type Date; a time is a field of type Date?, nil for no time
```

A word Swift or Kotlin reserves is written between backticks.

## Time

A time is a field of type `Date?`, the one form for it: `Date`, `[Date]`, `Date??` and `Foundation.Date?` are refused.

On the wire it is the whole number of milliseconds since 1970 in UTC, `1796976000123`, which JavaScript's
`Date.getTime()` gives and `new Date(ms)` takes; no time is no key as Swift writes it and `null` as Kotlin does, and
both read either. The apps hold a Swift `Date?` and a Kotlin `kotlin.time.Instant?`, `nil` and `null` for no time or a
missing key; the generated code reads and writes the number itself, whatever date strategy the app's `JSONDecoder`
has. A time the app made is written to the millisecond: Kotlin drops what is finer, and Swift, whose `Date` holds
seconds as a `Double`, writes the nearest.

## Tests

The wire format (JSON names, zero values for missing keys, number precision, times) is tested on this module's own schema,
`Tests/SwiftRPCTests/Fixtures/Wire.swift`, whose fields hold every shape `generate` takes; a test fails when it takes a
shape no such field holds. `integration/` holds what the module writes from it: the two generated API files, a sample
of every type in `wire.json`, and each app's wire tests. Each number's sample is one a narrower reader changes (an odd
`Int` or `Int64` above 2^53, a `Double` a third past an integer, a time off the whole second). `swift test` fails
while a file under `integration/` is stale, and `SWIFTRPC_UPDATE=1 swift test` rewrites them.

`./integration.sh <mac-ssh-host>`, from Linux, runs these and prints each as ran and passed, FAILED or NOT RUN, with
what a failing test wanted and got:
- generated: the module's test that `integration/` holds what the module writes now;
- Swift: `swift test` in `integration/swift`, on Linux and on the Mac given: every type decodes its sample and
  encodes it back digit for digit, reads a missing, null or unknown key as its zero values, is built by its
  memberwise init with no argument and with one (an `Int`) as distinct dictionary keys, and writes a time the app made
  to the millisecond and refuses a text where a time goes;
- Kotlin: `./gradlew test` in `integration/kotlin`, the same four tests.

It exits non-zero unless each ran and passed.

## Gate

```
scripts/gate.sh <mac-ssh-host>
```

swift-format's lint with `.swift-format`, no `@testable` in `Tests/AcceptanceTests`, the build with every warning
an error, `swift test`, and `./integration.sh`; it prints each step with its seconds, then `gate: ok`. Both scripts
run `swift test` with `SWIFTRPC_UPDATE` unset: they check `integration/` and never rewrite it.
