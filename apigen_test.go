package apigen

import (
	"encoding/json/jsontext"
	jsonv2 "encoding/json/v2"
	"flag"
	"fmt"
	"os"
	"path/filepath"
	"reflect"
	"slices"
	"strconv"
	"strings"
	"testing"
)

type Note struct {
	ID     string   `json:"id"`
	Body   string   `json:"body"`
	Pinned bool     `json:"pinned"`
	Tags   []string `json:"tags"`
	// two int64 side by side get samples 2 apart above 2^53, which a float64 reads as one number in Note's sample
	CreatedAt int64  `json:"created_at"`
	Revision  int64  `json:"revision"`
	EditedAt  *int64 `json:"edited_at"`
}

type Shelf struct {
	Name   string    `json:"name"`
	Notes  []Note    `json:"notes"`
	Rows   [][]*Note `json:"rows"`
	Weight float64   `json:"weight"`
	Top    *Note     `json:"top"`
}

type PutNoteInput struct {
	Note  Note   `json:"note"`
	Shelf string `json:"shelf"`
}

type PutNoteOutput struct {
	Shelf Shelf `json:"shelf"`
}

type ListShelvesInput struct{}

type ListShelvesOutput struct {
	Shelves []Shelf `json:"shelves"`
	URLPath string  `json:"url_path"`
}

type ErrorBody struct {
	Code    string `json:"code"`
	Message string `json:"message"`
}

type Extra struct{}

// ShelfOf holds the package's Note, which a test's own Note shares a name with.
type ShelfOf struct {
	Note Note `json:"note"`
}

var update = flag.Bool("update", false, "write the golden files under testdata/ from what Generate writes now")

func swiftOnly() Config {
	return Config{
		Methods: []Method{
			{Name: "PutNote", Input: reflect.TypeFor[PutNoteInput](), Output: reflect.TypeFor[PutNoteOutput](), Get: false},
			{Name: "ListShelves", Input: reflect.TypeFor[ListShelvesInput](), Output: reflect.TypeFor[ListShelvesOutput](), Get: false},
		},
		Types:   []reflect.Type{reflect.TypeFor[Extra](), reflect.TypeFor[ErrorBody]()},
		Path:    "/v1/",
		BaseURL: "the server's",
		Source:  "api/",
		Rules:   "api/api.go",
		Fixture: "api/testdata/wire.json",
		Swift:   Swift{File: "ios/App/API.swift", TestFile: "ios/AppTests/APIWireTests.swift", Module: "App"},
		Kotlin:  Kotlin{File: "", TestFile: "", Package: "", ModuleDir: ""},
	}
}

func withKotlin() Config {
	cfg := swiftOnly()
	cfg.Kotlin = Kotlin{
		File:      "android/app/src/main/java/app/api/Api.kt",
		TestFile:  "android/app/src/test/java/app/api/ApiWireTest.kt",
		Package:   "app.api",
		ModuleDir: "android/app",
	}
	return cfg
}

// generate is Generate on a Config the test expects it to take.
func generate(t *testing.T, cfg Config) map[string][]byte {
	t.Helper()
	files, err := Generate(cfg)
	if err != nil {
		t.Fatalf("Generate: %v", err)
	}
	return files
}

// wireTypes are the struct types reachable from cfg's roots, found apart from structsOf.
func wireTypes(cfg Config) []reflect.Type {
	var out []reflect.Type
	var walk func(t reflect.Type)
	walk = func(t reflect.Type) {
		t = elem(t)
		if t.Kind() != reflect.Struct || slices.Contains(out, t) {
			return
		}
		out = append(out, t)
		for i := range t.NumField() {
			walk(t.Field(i).Type)
		}
	}
	for _, t := range cfg.roots() {
		walk(t)
	}
	return out
}

func TestFilesAreWrittenForSwiftAndForKotlinOnlyWhenItsPathsAreGiven(t *testing.T) {
	t.Parallel()
	for _, c := range []struct {
		name string
		cfg  Config
		want []string
	}{
		{"swift only", swiftOnly(), []string{"api/testdata/wire.json", "ios/App/API.swift", "ios/AppTests/APIWireTests.swift"}},
		{"with kotlin", withKotlin(), []string{
			"android/app/src/main/java/app/api/Api.kt", "android/app/src/test/java/app/api/ApiWireTest.kt",
			"api/testdata/wire.json", "ios/App/API.swift", "ios/AppTests/APIWireTests.swift",
		}},
	} {
		var got []string
		for path := range generate(t, c.cfg) {
			got = append(got, path)
		}
		slices.Sort(got)
		if !slices.Equal(got, c.want) {
			t.Errorf("Generate(%s) writes %q, want %q", c.name, got, c.want)
		}
	}
}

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
	cfg := swiftOnly()
	var samples map[string]map[string]jsontext.Value
	if err := jsonv2.Unmarshal(generate(t, cfg)[cfg.Fixture], &samples); err != nil {
		t.Fatalf("the fixture does not decode: %v", err)
	}
	types := wireTypes(cfg)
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

func TestAMissingKeyDecodesToItsDefaultInSwiftAndKotlin(t *testing.T) {
	t.Parallel()
	cfg := withKotlin()
	files := generate(t, cfg)
	swift, kotlin := string(files[cfg.Swift.File]), string(files[cfg.Kotlin.File])
	for _, want := range []string{
		"        var body: String = \"\"\n",
		"        var editedAt: Int64? = nil\n",
		"        var rows: [[Note?]] = []\n",
		"            case editedAt = \"edited_at\"\n",
		"            body: c.decodeIfPresent(String.self, forKey: .body) ?? \"\",\n",
		"            pinned: c.decodeIfPresent(Bool.self, forKey: .pinned) ?? false,\n",
		"            editedAt: c.decodeIfPresent(Int64.self, forKey: .editedAt)\n",
		"            rows: c.decodeIfPresent([[API.Note?]].self, forKey: .rows) ?? [],\n",
		"            weight: c.decodeIfPresent(Double.self, forKey: .weight) ?? 0,\n",
		"            shelf: c.decodeIfPresent(API.Shelf.self, forKey: .shelf) ?? .init()\n",
		"    /// A missing or null key reads as the field's default (api/api.go).\n",
		"    struct ListShelvesInput: Codable, Equatable, Sendable {}\n",
		"    var urlPath: String = \"\"\n",
	} {
		if !strings.Contains(swift, want) {
			t.Errorf("API.swift has no %q", want)
		}
	}
	for _, want := range []string{
		"    @SerialName(\"body\") val body: String = \"\",\n",
		"    @SerialName(\"pinned\") val pinned: Boolean = false,\n",
		"    @SerialName(\"edited_at\") val editedAt: Long? = null,\n",
		"    @SerialName(\"rows\") val rows: List<List<Note?>> = emptyList(),\n",
		"    @SerialName(\"weight\") val weight: Double = 0.0,\n",
		"    @SerialName(\"shelf\") val shelf: Shelf = Shelf(),\n",
		"@Serializable data object ListShelvesInput\n",
		"  coerceInputValues = true\n",
	} {
		if !strings.Contains(kotlin, want) {
			t.Errorf("Api.kt has no %q", want)
		}
	}
}

func TestTheAppsTestsRoundTripAndReadDefaultsOfEveryType(t *testing.T) {
	t.Parallel()
	cfg := withKotlin()
	files := generate(t, cfg)
	swiftTest, kotlinTest := string(files[cfg.Swift.TestFile]), string(files[cfg.Kotlin.TestFile])
	var fixture map[string]jsontext.Value
	if err := jsonv2.Unmarshal(files[cfg.Fixture], &fixture); err != nil {
		t.Fatalf("the fixture does not decode: %v", err)
	}
	types := wireTypes(cfg)
	for _, typ := range types {
		n := typ.Name()
		// the Swift test judges by Go's text of the sample, compact as JSONEncoder writes it with sorted keys
		goText := fixture[n].Clone()
		if err := goText.Compact(); err != nil {
			t.Fatal(err)
		}
		for _, want := range []string{
			"try #expect(roundTripped(API." + n + ".self, #\"" + string(goText) + "\"#) == #\"" + string(goText) + "\"#, " + strconv.Quote(n) + ")\n",
			fmt.Sprintf("try #expect(decoded(API.%s.self, json) == API.%s(), \"%s from \\(json)\")\n", n, n, n),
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
		"        let url = URL(fileURLWithPath: #filePath)\n            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()\n",
		"@testable import App\n",
		`#"{"code":null,"message":null}"#`,
	} {
		if !strings.Contains(swiftTest, want) {
			t.Errorf("APIWireTests.swift has no %q", want)
		}
	}
	for _, want := range []string{
		fmt.Sprintf("assertEquals(%d, samples.size)", len(types)),
		`File("../../api/testdata/wire.json")`,
		`assertEquals("Extra from $json", Extra, decoded(Extra.serializer(), json))`,
		`assertEquals("Shelf from $json", Shelf(), decoded(Shelf.serializer(), json))`,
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

func TestAGetMethodHasAClientFunctionWithNoInput(t *testing.T) {
	t.Parallel()
	cfg := swiftOnly()
	post := string(generate(t, cfg)[cfg.Swift.File])
	cfg.Methods[1].Get = true
	get := string(generate(t, cfg)[cfg.Swift.File])
	for _, c := range []struct {
		swift, text string
		want        bool
	}{
		{post, "    func listShelves(_ input: API.ListShelvesInput) async throws -> API.ListShelvesOutput {\n        try await call(\"ListShelves\", input)\n", true},
		{post, "func get<", false},
		{get, "    func listShelves() async throws -> API.ListShelvesOutput {\n        try await get(\"ListShelves\")\n", true},
		{get, "    func get<Output: Decodable & Sendable>(_ method: String) async throws -> Output\n", true},
		{get, "    func putNote(_ input: API.PutNoteInput) async throws -> API.PutNoteOutput {\n        try await call(\"PutNote\", input)\n", true},
	} {
		if got := strings.Contains(c.swift, c.text); got != c.want {
			t.Errorf("API.swift contains %q: %v, want %v", c.text, got, c.want)
		}
	}
}

func TestStaleNamesAMissingFileAndOneThatDiffers(t *testing.T) {
	t.Parallel()
	cfg := withKotlin()
	root := t.TempDir()
	if err := Write(cfg, root); err != nil {
		t.Fatal(err)
	}
	stale, err := Stale(cfg, root)
	if err != nil || len(stale) != 0 {
		t.Errorf("Stale right after Write = %q, %v, want none", stale, err)
	}
	if err = os.WriteFile(filepath.Join(root, cfg.Swift.File), []byte("// edited by hand\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err = os.Remove(filepath.Join(root, cfg.Fixture)); err != nil {
		t.Fatal(err)
	}
	stale, err = Stale(cfg, root)
	want := []string{cfg.Fixture, cfg.Swift.File}
	if err != nil || !slices.Equal(stale, want) {
		t.Errorf("Stale after an edit and a removal = %q, %v, want %q", stale, err, want)
	}
}

// Every byte of the output (the header, the doc comments' strings, the path without its slash, the order of types and
// methods, the Kotlin client functions) is pinned by a copy under testdata/, which a change of the output rewrites with
// -update and shows in its diff.
func TestTheOutputIsTheGoldenFilesUnderTestdata(t *testing.T) {
	t.Parallel()
	withGet := swiftOnly()
	withGet.Methods[1].Get = true
	for name, cfg := range map[string]Config{"swift-get": withGet, "with-kotlin": withKotlin()} {
		root := filepath.Join("testdata", name)
		if *update {
			if err := os.RemoveAll(root); err != nil {
				t.Fatal(err)
			}
			if err := Write(cfg, root); err != nil {
				t.Fatal(err)
			}
		}
		stale, err := Stale(cfg, root)
		if err != nil || len(stale) != 0 {
			t.Errorf("Stale(%s, %s) = %q, %v, want none: go test -update rewrites them", name, root, stale, err)
		}
	}
}

// errorOf is Generate's error text, "" when it wrote the files.
func errorOf(cfg Config) string {
	if _, err := Generate(cfg); err != nil {
		return err.Error()
	}
	return ""
}

// The apps' decoders and the fixture cover tagged exported fields of named structs, pointers, slices, strings, bools,
// int64 and float64; Generate refuses every other shape before an app is built, naming the type and the field.
func TestGenerateRefusesAShapeTheAppsCannotRead(t *testing.T) {
	t.Parallel()
	type unexported struct {
		Name string `json:"name"`
		//lint:ignore U1000 the field exists only for apigen to refuse
		note string
	}
	type withMap struct {
		Tags map[string][]string `json:"tags"`
	}
	type withInterface struct {
		Any any `json:"any"`
	}
	type withInt struct {
		N int `json:"n"`
	}
	type withAnonymous struct {
		Inner struct {
			X string `json:"x"`
		} `json:"inner"`
	}
	type Note struct {
		Text string `json:"text"`
	}
	type twoNotes struct {
		Mine  Note    `json:"mine"`
		Other ShelfOf `json:"other"`
	}
	for _, c := range []struct {
		root reflect.Type
		want string
	}{
		{reflect.TypeFor[unexported](), "apigen: unexported.note has no json name"},
		{reflect.TypeFor[withMap](), "apigen: withMap.Tags has type map[string][]string, which the apps cannot read"},
		{reflect.TypeFor[withInterface](), "apigen: withInterface.Any has type interface {}, which the apps cannot read"},
		{reflect.TypeFor[withInt](), "apigen: withInt.N has type int, which the apps cannot read"},
		{reflect.TypeFor[withAnonymous](), "apigen: withAnonymous.Inner is an unnamed struct; the apps name each type"},
		{reflect.TypeFor[twoNotes](), "apigen: apigen.Note and apigen.Note are both named Note"},
		{reflect.TypeFor[string](), "apigen: the root string is not a named struct"},
	} {
		cfg := swiftOnly()
		cfg.Types = []reflect.Type{c.root}
		if got := errorOf(cfg); got != c.want {
			t.Errorf("Generate with %v: error %q, want %q", c.root, got, c.want)
		}
	}
}

func TestGenerateRefusesAnIncompleteConfig(t *testing.T) {
	t.Parallel()
	getWithInput := swiftOnly()
	getWithInput.Methods[0].Get = true
	getInKotlin := withKotlin()
	getInKotlin.Methods[1].Get = true
	halfKotlin := swiftOnly()
	halfKotlin.Kotlin.File = "Api.kt"
	noSwift := swiftOnly()
	noSwift.Swift.Module = ""
	for _, c := range []struct {
		name string
		cfg  Config
		want string
	}{
		{"a Get method with input fields", getWithInput, "apigen: PutNote is a Get method, and its input apigen.PutNoteInput has fields"},
		{"a Get method with Kotlin", getInKotlin, "apigen: ListShelves is a Get method, which has no Kotlin client"},
		{"Kotlin without its test", halfKotlin, "apigen: Kotlin needs File, TestFile, Package and ModuleDir, or none of them"},
		{"no Swift module", noSwift, "apigen: Swift.File, Swift.TestFile, Swift.Module and Fixture are required"},
	} {
		if got := errorOf(c.cfg); got != c.want {
			t.Errorf("Generate with %s: error %q, want %q", c.name, got, c.want)
		}
	}
}

// The init(from:) extensions sit outside `enum API`, so a struct at any depth needs the prefix.
func TestSwiftTypeOutsideAPIQualifiesNestedStructs(t *testing.T) {
	t.Parallel()
	for _, c := range []struct {
		typ  reflect.Type
		want string
	}{
		{reflect.TypeFor[string](), "String"},
		{reflect.TypeFor[Note](), "API.Note"},
		{reflect.TypeFor[[]Note](), "[API.Note]"},
		{reflect.TypeFor[[]*Note](), "[API.Note?]"},
		{reflect.TypeFor[[][]Note](), "[[API.Note]]"},
	} {
		if got := swiftTypeOutsideAPI(c.typ); got != c.want {
			t.Errorf("swiftTypeOutsideAPI(%v) = %q, want %q", c.typ, got, c.want)
		}
	}
}

func TestAPropertyLowersGosLeadingInitialism(t *testing.T) {
	t.Parallel()
	for goName, want := range map[string]string{
		"ID": "id", "URL": "url", "IDToken": "idToken", "NameCN": "nameCN", "OS": "os", "E164": "e164",
		"URLPath": "urlPath", "ID2": "id2", "Name": "name", "XPos": "xPos",
	} {
		if got := propertyName(goName); got != want {
			t.Errorf("propertyName(%q) = %q, want %q", goName, got, want)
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

// Every adopter's Stale and Write check, by Generate, that Go reads each sample back number for number.
func TestGenerateRefusesASampleGoReadsBackChanged(t *testing.T) {
	t.Parallel()
	cfg := swiftOnly()
	cfg.Types = []reflect.Type{reflect.TypeFor[Clock]()}
	want := `apigen: Go reads Clock's sample back as {"at":9007199254740996}, want {"at":9007199254740997}`
	if got := errorOf(cfg); got != want {
		t.Errorf("Generate with a lossy reader: error %q, want %q", got, want)
	}
	if _, err := Stale(cfg, t.TempDir()); err == nil || err.Error() != want {
		t.Errorf("Stale with a lossy reader: error %v, want %q", err, want)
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

// integration is the module's own types generated into the projects under integration/, whose tests integration.sh
// runs with Swift and Kotlin.
func integration() Config {
	cfg := swiftOnly()
	cfg.Fixture = "integration/wire.json"
	cfg.Swift = Swift{File: "integration/swift/Sources/App/API.swift", TestFile: "integration/swift/Tests/AppTests/APIWireTests.swift", Module: "App"}
	cfg.Kotlin = Kotlin{
		File:      "integration/kotlin/src/main/kotlin/app/api/Api.kt",
		TestFile:  "integration/kotlin/src/test/kotlin/app/api/ApiWireTest.kt",
		Package:   "app.api",
		ModuleDir: "integration/kotlin",
	}
	return cfg
}

func TestTheIntegrationProjectsHoldWhatGenerateWritesNow(t *testing.T) {
	t.Parallel()
	if *update {
		if err := Write(integration(), "."); err != nil {
			t.Fatal(err)
		}
	}
	stale, err := Stale(integration(), ".")
	if err != nil {
		t.Fatal(err)
	}
	for _, path := range stale {
		t.Errorf("%s is stale: go test -update rewrites it", path)
	}
}
