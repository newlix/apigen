package apigen

import (
	"encoding/json/jsontext"
	jsonv2 "encoding/json/v2"
	"errors"
	"fmt"
	"reflect"
	"slices"
	"strconv"
	"strings"
	"testing"
	"time"
	"unsafe"
)

// faultsOf finds a value two fields share, or an empty list, in one sample. A number is told by its text, as a lossy
// reader would not: 2^53+3 and 2^53+5 are one float64.
func faultsOf(v jsontext.Value, path string, seen map[string]string) []string {
	var faults []string
	switch v.Kind() {
	case jsontext.KindString, jsontext.KindNumber:
		key := string(v)
		if other, ok := seen[key]; ok {
			faults = append(faults, fmt.Sprintf("%s has the value of %s, %s", path, other, v))
		}
		seen[key] = path
	case jsontext.KindBeginArray:
		var list []jsontext.Value
		if err := jsonv2.Unmarshal(v, &list); err != nil {
			return []string{fmt.Sprintf("%s: %v", path, err)}
		}
		if len(list) == 0 {
			faults = append(faults, path+" is an empty list")
		}
		for i, e := range list {
			faults = append(faults, faultsOf(e, fmt.Sprintf("%s[%d]", path, i), seen)...)
		}
	case jsontext.KindBeginObject:
		var object map[string]jsontext.Value
		if err := jsonv2.Unmarshal(v, &object); err != nil {
			return []string{fmt.Sprintf("%s: %v", path, err)}
		}
		for k, e := range object {
			faults = append(faults, faultsOf(e, path+"."+k, seen)...)
		}
	}
	return faults
}

func TestEveryTypesSampleSetsEachFieldToAValueOfItsOwn(t *testing.T) {
	t.Parallel()
	var samples map[string]map[string]jsontext.Value
	if err := jsonv2.Unmarshal(integrationFiles(t)[integrationFixture], &samples); err != nil {
		t.Fatalf("the fixture does not decode: %v", err)
	}
	types := wireTypes(integrationKotlin())
	if len(samples) != len(types) {
		t.Errorf("the fixture has %d samples, want one for each of the %d types", len(samples), len(types))
	}
	for _, typ := range types {
		sample, ok := samples[typ.Name()]
		if !ok {
			t.Errorf("the fixture has no sample of %s", typ.Name())
			continue
		}
		seen := map[string]string{}
		for i := range typ.NumField() {
			wire := wireName(typ.Field(i))
			value, ok := sample[wire]
			if !ok {
				t.Errorf("the fixture's %s sets no %s", typ.Name(), wire)
				continue
			}
			for _, fault := range faultsOf(value, typ.Name()+"."+wire, seen) {
				t.Errorf("the fixture's %s: %s", typ.Name(), fault)
			}
		}
	}
}

func TestTheAppsTestsRoundTripAndReadDefaultsOfEveryType(t *testing.T) {
	t.Parallel()
	files := integrationFiles(t)
	swiftTest, kotlinTest := string(files[integrationSwiftTest]), string(files[integrationKotlinTest])
	var fixture map[string]jsontext.Value
	if err := jsonv2.Unmarshal(files[integrationFixture], &fixture); err != nil {
		t.Fatalf("the fixture does not decode: %v", err)
	}
	types := wireTypes(integrationKotlin())
	for _, typ := range types {
		n := typ.Name()
		// the Swift test judges by Go's text of the sample, compact as JSONEncoder writes it with sorted keys
		goText := fixture[n].Clone()
		if err := goText.Compact(); err != nil {
			t.Fatal(err)
		}
		for _, want := range []string{
			"try #expect(roundTripped(API." + n + ".self, #\"" + string(goText) + "\"#) == #\"" + string(goText) + "\"#, " + strconv.Quote(n) + ")\n",
			fmt.Sprintf("try #expect(Set([decoded(API.%s.self, json)]) == [API.%s()], \"%s from \\(json)\")\n", n, n, n),
		} {
			if !strings.Contains(swiftTest, want) {
				t.Errorf("APIWireTests.swift has no %q", want)
			}
		}
		for _, want := range []string{
			fmt.Sprintf("assertEquals(%q, sample(%q), roundTripped(%s.serializer(), sample(%q)))\n", n, n, n, n),
			fmt.Sprintf("decoded(%s.serializer(), json))\n", n),
		} {
			if !strings.Contains(kotlinTest, want) {
				t.Errorf("ApiWireTest.kt has no %q", want)
			}
		}
	}
	for _, want := range []string{
		fmt.Sprintf("try #expect(samples().count == %d)", len(types)),
		"        let url = URL(fileURLWithPath: #filePath)\n            " + strings.Repeat(".deletingLastPathComponent()", 5) + "\n",
		"\nimport App\n",
		`#"{"code":null,"message":null}"#`,
		`let keys = [API.Note(): "none", API.Note(words: 1): "one"]`,
		`let made = API.Note(due: Date(timeIntervalSince1970: 1796976000.1234))`,
		`#expect(String(decoding: written, as: UTF8.self).contains(#""due":1796976000123"#))`,
		`#expect(try decoder.decode(API.Note.self, from: written).due == Date(timeIntervalSince1970: 1796976000.123))`,
		`#expect(try roundTripped(API.Note.self, #"{"due":71269749820}"#).contains(#""due":71269749820"#))`,
		`decoder.dateDecodingStrategy = .iso8601`,
		`encoder.dateEncodingStrategy = .iso8601`,
		`#expect(try !String(decoding: encoder.encode(API.Note()), as: UTF8.self).contains(#""due""#))`,
		`#expect(throws: EncodingError.self) { try encoder.encode(API.Note(due: Date(timeIntervalSince1970: .infinity))) }`,
		`for text in [#""tomorrow""#, #""1796976000123""#] {`,
	} {
		if !strings.Contains(swiftTest, want) {
			t.Errorf("APIWireTests.swift has no %q", want)
		}
	}
	// a plain import sees only what is public, as an app sees a package's types; the defaults test builds each type
	// with its memberwise init and hashes it in a Set
	if strings.Contains(swiftTest, "@testable") {
		t.Error("APIWireTests.swift imports App @testable, which would pass on types that are not public")
	}
	for _, want := range []string{
		fmt.Sprintf("assertEquals(%d, samples.size)", len(types)),
		`File("../../integration/wire.json")`,
		`assertEquals("Extra from $json", Extra, decoded(Extra.serializer(), json))`,
		`assertEquals("Shelf from $json", Shelf(), decoded(Shelf.serializer(), json))`,
		`val keys = mapOf(Note() to "none", Note(words = 1L) to "one")`,
		`val made = Note(due = Instant.fromEpochSeconds(1796976000L, 123_400_000))`,
		`assertEquals(JsonPrimitive(1796976000123L), written["due"])`,
		`assertEquals(Instant.fromEpochMilliseconds(1796976000123L), ApiJson.decodeFromJsonElement(Note.serializer(), written).due)`,
		`for (text in listOf("\"tomorrow\"", "\"1796976000123\"", "1796976000123.5")) {`,
	} {
		if !strings.Contains(kotlinTest, want) {
			t.Errorf("ApiWireTest.kt has no %q", want)
		}
	}
	// the helpers find, decode and encode; every judgment is in a @Test function's body, where a failure names its type
	for file, text := range map[string]string{"APIWireTests.swift": swiftTest, "ApiWireTest.kt": kotlinTest} {
		helpers, _, _ := strings.Cut(text, "@Test")
		for _, judgment := range []string{"#expect(", "assertEquals("} {
			if strings.Contains(helpers, judgment) {
				t.Errorf("%s judges with %s before its first @Test, want judgments only in the tests' bodies", file, judgment)
			}
		}
	}
}

func TestANumbersSampleIsOneALossyReaderWouldChange(t *testing.T) {
	t.Parallel()
	for n := range 50 {
		at := n
		whole, ok := sample(reflect.TypeFor[int64](), "x", &at).(int64)
		if !ok || int64(float64(whole)) == whole {
			t.Errorf("the int64 sample %d (after %d fields) survives a float64: a reader that loses its last digits would pass", whole, n)
		}
		at = n
		ms, ok := sample(reflect.TypeFor[Time](), "x", &at).(int64)
		if !ok || ms%1000 == 0 {
			t.Errorf("the Time sample %d (after %d fields) is on a whole second: a reader that keeps seconds alone would pass", ms, n)
		}
		at = n
		fraction, ok := sample(reflect.TypeFor[float64](), "x", &at).(float64)
		// a float32 that reads it writes the shortest text of its own value, which must not be the sample's text
		if short := strconv.FormatFloat(float64(float32(fraction)), 'g', -1, 32); !ok || short == strconv.FormatFloat(fraction, 'g', -1, 64) {
			t.Errorf("the float64 sample %v (after %d fields) is written %s by a float32 too", fraction, n, short)
		}
	}
}

// lossyMillis reads its number through a float64, as a reader that rounds above 2^53 does.
type lossyMillis int64

func (m *lossyMillis) UnmarshalJSON(text []byte) error {
	var f float64
	err := jsonv2.Unmarshal(text, &f)
	*m = lossyMillis(f)
	return err
}

type Clock struct {
	At lossyMillis `json:"at"`
}

// Go's side of the wire tests: every integration type's sample decodes and encodes back number for number.
func TestGoReadsEveryIntegrationTypesSampleBack(t *testing.T) {
	t.Parallel()
	structs, err := structsOf(integrationKotlin().roots())
	if err != nil {
		t.Fatal(err)
	}
	if _, err = checkedSamples(structs); err != nil {
		t.Error(err)
	}
}

func TestGosRoundTripFailsOnALossyReader(t *testing.T) {
	t.Parallel()
	structs, err := structsOf([]reflect.Type{reflect.TypeFor[Clock]()})
	if err != nil {
		t.Fatal(err)
	}
	want := `apigen: Go reads Clock's sample back as {"at":9007199254740996}, want {"at":9007199254740997}`
	if _, err = checkedSamples(structs); err == nil || err.Error() != want {
		t.Errorf("checkedSamples with a lossy reader: error %v, want %q", err, want)
	}
}

var errRefused = errors.New("refused")

// refusingReader refuses every number it is given to read.
type refusingReader int64

func (*refusingReader) UnmarshalJSON([]byte) error { return errRefused }

// refusingWriter reads its number and refuses to write it.
type refusingWriter int64

func (*refusingWriter) UnmarshalJSON([]byte) error { return nil }

func (refusingWriter) MarshalJSON() ([]byte, error) { return nil, errRefused }

type Unreadable struct {
	At refusingReader `json:"at"`
}

type Unwritable struct {
	At refusingWriter `json:"at"`
}

func TestGosRoundTripFailsOnASampleItsTypeCannotRead(t *testing.T) {
	t.Parallel()
	roundTripFails(t, reflect.TypeFor[Unreadable](), "apigen: Go cannot read Unreadable's sample: ")
}

func TestGosRoundTripFailsOnAValueItsTypeCannotWriteBack(t *testing.T) {
	t.Parallel()
	roundTripFails(t, reflect.TypeFor[Unwritable](), "apigen: Go cannot write Unwritable's sample back: ")
}

// roundTripFails checks that checkedSamples of typ fails with the refusal, its message opening with want.
func roundTripFails(t *testing.T, typ reflect.Type, want string) {
	t.Helper()
	structs, err := structsOf([]reflect.Type{typ})
	if err != nil {
		t.Fatal(err)
	}
	if _, err = checkedSamples(structs); !errors.Is(err, errRefused) || !strings.HasPrefix(err.Error(), want) {
		t.Errorf("checkedSamples of %v: error %v, want %q… wrapping %q", typ, err, want, errRefused)
	}
}

func TestASwiftRawStringOutlastsEveryQuoteAndHashInIt(t *testing.T) {
	t.Parallel()
	for s, want := range map[string]string{
		`{"a":1}`:   `#"{"a":1}"#`,
		`{"#a":1}`:  `##"{"#a":1}"##`,
		`{"##a":1}`: `###"{"##a":1}"###`,
	} {
		if got := swiftRawString(s); got != want {
			t.Errorf("swiftRawString(%s) = %s, want %s", s, got, want)
		}
	}
}

// The integration projects: the API files Generate writes for the module's own types, and beside them the fixture and
// the two apps' wire tests, which the module's own machinery writes.
const (
	integrationFixture       = "integration/wire.json"
	integrationSwiftModule   = "App"
	integrationSwiftTest     = "integration/swift/Tests/AppTests/APIWireTests.swift"
	integrationKotlinPackage = "app.api"
	integrationKotlinDir     = "integration/kotlin"
	integrationKotlinTest    = "integration/kotlin/src/test/kotlin/app/api/ApiWireTest.kt"
)

// integrationSwift is the module's own types for the Swift project, with a Get method, which Kotlin has none of.
func integrationSwift() Config {
	cfg := swiftOnly()
	cfg.Methods[1].Get = true
	cfg.SwiftFile = "integration/swift/Sources/App/API.generated.swift"
	return cfg
}

// integrationKotlin is the same types, every method a POST, for the Kotlin project.
func integrationKotlin() Config {
	cfg := integrationSwift()
	cfg.Methods[1].Get = false
	cfg.KotlinFile = "integration/kotlin/src/main/kotlin/app/api/Api.generated.kt"
	cfg.KotlinPackage = integrationKotlinPackage
	return cfg
}

// integrationFiles is every file of the integration projects that the module writes, by its path.
func integrationFiles(t *testing.T) map[string][]byte {
	t.Helper()
	swift, kotlin := integrationSwift(), integrationKotlin()
	structs, err := structsOf(kotlin.roots())
	if err != nil {
		t.Fatal(err)
	}
	samples, err := checkedSamples(structs)
	if err != nil {
		t.Fatal(err)
	}
	w := wire{structs: structs, samples: samples}
	fixture, err := w.fixture()
	if err != nil {
		t.Fatal(err)
	}
	return map[string][]byte{
		swift.SwiftFile:       generate(t, swift)[swift.SwiftFile],
		kotlin.KotlinFile:     generate(t, kotlin)[kotlin.KotlinFile],
		integrationFixture:    fixture,
		integrationSwiftTest:  w.swiftTest(),
		integrationKotlinTest: w.kotlinTest(),
	}
}

func TestTheIntegrationProjectsHoldWhatGenerateWritesNow(t *testing.T) {
	t.Parallel()
	files := integrationFiles(t)
	if *update {
		if err := write(files, "."); err != nil {
			t.Fatal(err)
		}
	}
	paths, err := stale(files, ".")
	if err != nil {
		t.Fatal(err)
	}
	for _, path := range paths {
		t.Errorf("%s is stale: go test -update rewrites it", path)
	}
}

// shapeOf is a field type's pointers and slices from the outside in ("*", "[]"), and its leaf's kind.
func shapeOf(t reflect.Type) ([]string, reflect.Kind) {
	var wrappers []string
	for ; t.Kind() == reflect.Pointer || t.Kind() == reflect.Slice; t = t.Elem() {
		wrappers = append(wrappers, map[reflect.Kind]string{reflect.Pointer: "*", reflect.Slice: "[]"}[t.Kind()])
	}
	return wrappers, t.Kind()
}

// shapeKey names the shape a fixture must hold for a field type: its wrappers and leaf, a struct with no fields apart
// (Kotlin's data object), and past one wrapper its wrappers alone, since the generators decide by a field's outermost
// wrapper and recurse below it.
func shapeKey(t reflect.Type) string {
	wrappers, leaf := shapeOf(t)
	if isTime(elem(t)) {
		return strings.Join(wrappers, "") + "apigen.Time"
	}
	if len(wrappers) > 1 {
		return strings.Join(wrappers, "") + " of any type"
	}
	if leaf == reflect.Struct && elem(t).NumField() == 0 {
		return strings.Join(wrappers, "") + "empty struct"
	}
	return strings.Join(wrappers, "") + leaf.String()
}

// Every shape Generate takes, asked of the check Generate uses, has a field of the integration types: a shape added
// later with no fixture fails here, before an app reads it untested.
func TestEveryShapeGenerateTakesIsHeldByAnIntegrationType(t *testing.T) {
	t.Parallel()
	swift, kotlin := integrationSwift(), integrationKotlin()
	structs, err := structsOf(kotlin.roots())
	if err != nil {
		t.Fatal(err)
	}
	held := map[string]bool{}
	for _, s := range structs {
		for _, f := range s.fields {
			held[shapeKey(f.typ)] = true
		}
	}
	type unnamed = struct {
		X string `json:"x"`
	}
	leaves := []reflect.Type{
		reflect.TypeFor[bool](), reflect.TypeFor[int](), reflect.TypeFor[int8](), reflect.TypeFor[int16](),
		reflect.TypeFor[int32](), reflect.TypeFor[int64](), reflect.TypeFor[uint](), reflect.TypeFor[uint8](),
		reflect.TypeFor[uint16](), reflect.TypeFor[uint32](), reflect.TypeFor[uint64](), reflect.TypeFor[uintptr](),
		reflect.TypeFor[float32](), reflect.TypeFor[float64](), reflect.TypeFor[complex64](),
		reflect.TypeFor[complex128](), reflect.TypeFor[[1]string](), reflect.TypeFor[chan string](),
		reflect.TypeFor[func()](), reflect.TypeFor[any](), reflect.TypeFor[map[string]string](),
		reflect.TypeFor[string](), reflect.TypeFor[Note](), reflect.TypeFor[Extra](), reflect.TypeFor[unnamed](),
		reflect.TypeFor[unsafe.Pointer](), reflect.TypeFor[Time](), reflect.TypeFor[time.Time](),
	}
	wraps := []func(reflect.Type) reflect.Type{reflect.PointerTo, reflect.SliceOf}
	for _, leaf := range leaves {
		candidates := []reflect.Type{leaf}
		for _, outer := range wraps {
			candidates = append(candidates, outer(leaf))
			for _, inner := range wraps {
				candidates = append(candidates, outer(inner(leaf)))
			}
		}
		for _, c := range candidates {
			if refusal(c) == "" && !held[shapeKey(c)] {
				t.Errorf("Generate takes a field of type %v, and no integration type holds one of shape %s", c, shapeKey(c))
			}
		}
	}
	isStruct := func(t reflect.Type) bool { return kindOf(elem(t)) == kindStruct }
	holds := func(what func(reflect.StructField) bool) bool {
		return slices.ContainsFunc(structs, func(s structType) bool { return slices.ContainsFunc(reflect.VisibleFields(s.typ), what) })
	}
	reached, err := structsOf(slices.DeleteFunc(kotlin.roots(), func(t reflect.Type) bool { return slices.Contains(kotlin.Types, t) }))
	if err != nil {
		t.Fatal(err)
	}
	for _, c := range []struct {
		shape string
		held  bool
	}{
		{"an empty struct", slices.ContainsFunc(structs, func(s structType) bool { return len(s.fields) == 0 })},
		{"a struct nested two deep", holds(func(f reflect.StructField) bool {
			return isStruct(f.Type) && slices.ContainsFunc(reflect.VisibleFields(elem(f.Type)), func(g reflect.StructField) bool { return isStruct(g.Type) })
		})},
		{"a Go initialism in a field name", holds(func(f reflect.StructField) bool { return propertyName(f.Name) != lowerFirst(f.Name) })},
		{"a root type outside the methods", len(reached) < len(structs)},
		{"a Get method", slices.ContainsFunc(swift.Methods, func(m Method) bool { return m.Get })},
	} {
		if !c.held {
			t.Errorf("no integration type or method holds %s", c.shape)
		}
	}
}
