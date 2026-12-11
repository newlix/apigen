# swift-rpc

Writes both sides' code of an API from one schema: the Swift file a Swift server and its Swift apps compile, and, when
asked, the Kotlin file of an Android app. Each holds the API's types with their JSON names and one client function per
method. A missing or null key reads as the field's zero value, so a server can drop a field without breaking an app
already installed. The Swift types are public, `Codable`, `Hashable` and `Sendable`, with a public memberwise init
whose every argument defaults to its field's zero value.

The schema is plain Swift structs in a folder no target compiles. `SwiftRPC` reads it as syntax: each struct's stored
properties are its fields, a property's JSON name is its own name (or its raw value in a `CodingKeys` enum the struct
declares), and `Config` names the methods' and the other root types by name.

```swift
// Schema/Note.swift
import Foundation

struct Note {
  var id: String
  var due: Date?
}
```

```swift
// Sources/generate/main.swift, a small executable of the repository
import SwiftRPC
import Foundation

let config = Config(
  methods: [Method(name: "PutNote", input: "PutNoteInput", output: "PutNoteOutput")],
  types: ["ErrorBody"], pathPrefix: "v1/", schemaDir: "Schema/", swiftFile: "Sources/API/API.generated.swift",
  kotlin: Kotlin(file: "android/app/src/main/java/app/api/Api.generated.kt", package: "app.api"))
try write(config, root: URL(fileURLWithPath: "."))
```

A test of the repository holds the same `Config` and fails while a generated file differs from what the schema
generates. It binds the paths first, so its failure prints them:

```swift
let stale = try staleFiles(config, root: root)
#expect(stale == [])
```

The repository gets the API files alone,
no test and no fixture: the wire format is tested here, on this module's own schema holding every shape it writes, in
both languages (see Tests), and each generated file's header says so.

## Config

Paths are relative to the root given, and may leave it (`../android/…`). `schemaDir` ends in `/`, and `swiftFile` is
outside it. Name a generated file `*.generated.swift` or `*.generated.kt`, so tools and agents can tell it is generated
by its name. A method the apps never call is left out of `methods`. Who needs a token is the app's transport's
business: the generated client functions call `APITransport.call` (and `get`), which the app implements. `kotlin: nil`
writes no Kotlin file, and a `Method` with `isGet: true` is sent as a GET with no body (Swift only; its input has no
fields).

A field holds `String`, `Bool`, `Int`, `Int64` (Kotlin `Long` for both; 64 bits on every server and phone these run
on), `Double`, `Date?`, `T?`, `[T]` or a struct of the schema, found by its own name wherever it is declared. A schema
struct holds stored properties, a `CodingKeys` enum and nested structs, nothing else: `generate` refuses any other
member (a function, an init, a computed or static property, an initial value), an extension of it, any other type, a
struct that holds itself with no list between, and a name the generated files use themselves, naming the type and the
field; `write` and `staleFiles` throw the same. A word Swift or Kotlin reserves is written between backticks.

## Time

A time is a field of type `Date?`, the one form for it: `Date`, `[Date]` and `Date??` are refused.

On the wire it is the whole number of milliseconds since 1970 in UTC, `1796976000123`, which JavaScript's
`Date.getTime()` gives and `new Date(ms)` takes; no time is no key as Swift writes it and `null` as Kotlin does, and
both read either. The apps hold a Swift `Date?` and a Kotlin `kotlin.time.Instant?`, `nil` and `null` for no time or a
missing key; the generated code reads and writes the number itself, whatever date strategy the app's `JSONDecoder`
has. A time the app made is written to the millisecond: Kotlin drops what is finer, and Swift, whose `Date` holds
seconds as a `Double`, writes the nearest.

## Tests

The wire format (JSON names, defaults for missing keys, number precision, times) is tested on this module's own schema,
`Tests/SwiftRPCTests/Fixtures/Wire.swift`, whose fields hold every shape `generate` takes; a test fails when it takes a
shape no such field holds. `integration/` holds what the module writes from it: the two generated API files, a sample
of every type in `wire.json`, and each app's wire tests. Each number's sample is one a narrower reader changes (an odd
`Int` or `Int64` above 2^53, a `Double` a third past an integer, a time off the whole second). `swift test` fails
while a file under `integration/` is stale, and `SWIFTRPC_UPDATE=1 swift test` rewrites them.

`./integration.sh [mac-ssh-host]` runs, and prints each as ran and passed, FAILED or NOT RUN:
- Swift: `swift test` in `integration/swift`, here and, from Linux, on the Mac given: every type decodes its sample and
  encodes it back digit for digit, reads a missing, null or unknown key as its defaults, is built by its memberwise
  init with no argument and with one (an `Int`) as distinct dictionary keys, and writes a time the app made to the
  millisecond and refuses a text where a time goes;
- Kotlin: `./gradlew test` in `integration/kotlin`, the same four tests.

It exits non-zero unless each ran and passed.

## Gate

```
scripts/gate.sh
./integration.sh <mac-ssh-host>
```

`scripts/gate.sh` is swift-format's lint with `.swift-format`, the build with every warning an error, and `swift test`;
it prints each step with its seconds, then `gate: ok`. `./integration.sh` runs the apps' wire tests (see Tests).
