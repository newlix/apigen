# apigen

Writes an app's side of a Go API from the Go types: Swift (and, when asked, Kotlin) types with their JSON names, one
client function per method, a fixture with one sample of every type with every field set, and the apps' tests that
decode each sample and encode it back. A missing or null key reads as the field's zero value, so a server can drop a
field without breaking an app already installed.

A repository keeps a small program, `cmd/apigen`, that fills a `Config` from its API package and calls `Write`, and a
test that calls `Stale` so a generated file that differs from what the Go types generate fails the build.

## Config

```go
type Config struct {
	Methods []Method       // the calls an app makes, in the order the files list them
	Types   []reflect.Type // types the apps read besides the methods' (a refusal's body)
	Path    string         // every method's path relative to the base URL ("v1/")
	BaseURL string         // whose base URL, as the doc comments say it ("the server's")
	Source  string         // the Go package's folder, named in the header ("api/")
	Rules   string         // the Go file that explains the defaults ("api/api.go")
	Fixture string         // the samples' JSON ("api/testdata/wire.json")
	Swift   Swift          // File, TestFile, Module (the app module the test imports)
	Kotlin  Kotlin         // File, TestFile, Package, ModuleDir; left zero: no Kotlin
}

type Method struct {
	Name          string
	Input, Output reflect.Type
	Get           bool // sent as GET with no body; Input has no fields; Swift only
}
```

Paths are relative to the repository's root. A method the apps never call is left out of `Methods`. Who needs a
token is the app's transport's business: the generated client functions call `APITransport.call` (and `get`), which the
app implements.

The types may hold strings, bools, int64, float64, pointers, slices and named structs, each field with a `json` tag and
each struct's name its own. `Generate` returns an error naming the type and field for any other shape, and for a Get
method whose input has fields or that sits in a Config with Kotlin; `Write` and `Stale` return it too.

## Precision

The samples' numbers change if read as a narrower type (an odd int64 above 2^53, a float64 a third past an integer),
and every language compares their digits: `Generate`, so `Write` and `Stale`, refuses a type whose sample Go reads
back changed, and the generated Swift and Kotlin tests fail on an app that reads one lossily.

## Use

```go
// cmd/apigen/main.go
func main() {
	if err := apigen.Write(config(), "."); err != nil {
		log.Fatal(err)
	}
}

// cmd/apigen/main_test.go
func TestTheAppsWireCodeIsGeneratedFromAPI(t *testing.T) {
	stale, err := apigen.Stale(config(), "../..")
	if err != nil {
		t.Fatal(err)
	}
	for _, path := range stale {
		t.Errorf("%s is stale: run go run ./cmd/apigen and commit the result", path)
	}
}
```

## Tests in every language

`./proof.sh [mac-ssh-host]` runs `go test`, then the generated wire tests of this module's own types: `swift test` in
`proof/swift` (here on macOS, else on the Mac given) and `./gradlew test` in `proof/kotlin`, each on a temporary copy.
It prints each language as proven or NOT PROVEN, never proven for one that did not run, and exits non-zero unless all
three ran and passed. `go test -update` rewrites the generated files under `proof/`, and `go test` fails while they are
stale.

## Gate

```
go tool -modfile=golangci.mod golangci-lint fmt --diff
go tool -modfile=golangci.mod golangci-lint run ./...
go test -count=1 ./...
./proof.sh <mac-ssh-host>
```

The linter's requirements are in `golangci.mod`, so a module that requires this one does not take them on.
