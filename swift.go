package apigen

import (
	"bytes"
	"fmt"
	"reflect"
	"strings"
)

func swiftType(t reflect.Type) string {
	return swiftTypeWithPrefix(t, "")
}

// swiftTypeOutsideAPI names t where code outside `enum API` refers to it (the init(from:) extensions): every struct,
// nested at any depth, is API.X.
func swiftTypeOutsideAPI(t reflect.Type) string {
	return swiftTypeWithPrefix(t, "API.")
}

func swiftTypeWithPrefix(t reflect.Type, structPrefix string) string {
	switch t.Kind() {
	case reflect.String:
		return "String"
	case reflect.Bool:
		return "Bool"
	case reflect.Int64:
		return "Int64"
	case reflect.Float64:
		return "Double"
	case reflect.Slice:
		return "[" + swiftTypeWithPrefix(t.Elem(), structPrefix) + "]"
	case reflect.Pointer:
		return swiftTypeWithPrefix(t.Elem(), structPrefix) + "?"
	case reflect.Struct:
		return structPrefix + t.Name()
	}
	panic(fmt.Sprintf("apigen: no Swift type for %v", t))
}

// swiftDefault is what a missing or null key reads as: a field the server dropped keeps its zero value in an
// installed app.
func swiftDefault(t reflect.Type) string {
	switch t.Kind() {
	case reflect.String:
		return `""`
	case reflect.Bool:
		return "false"
	case reflect.Int64, reflect.Float64:
		return "0"
	case reflect.Slice:
		return "[]"
	case reflect.Pointer:
		return "nil"
	case reflect.Struct:
		return ".init()"
	}
	panic(fmt.Sprintf("apigen: no Swift default for %v", t))
}

func (g generator) swift() []byte {
	var b bytes.Buffer
	b.WriteString(g.cfg.header())
	b.WriteString(`
import Foundation

/// The wire types of ` + g.cfg.Source + ` (Go). An app type that needs another shape
/// converts from these.
enum API {
`)
	for _, s := range g.structs {
		if len(s.fields) == 0 {
			fmt.Fprintf(&b, "    struct %s: Codable, Equatable, Sendable {}\n\n", s.name)
			continue
		}
		fmt.Fprintf(&b, "    struct %s: Codable, Equatable, Sendable {\n", s.name)
		for _, f := range s.fields {
			fmt.Fprintf(&b, "        var %s: %s = %s\n", f.name, swiftType(f.typ), swiftDefault(f.typ))
		}
		b.WriteString("\n        enum CodingKeys: String, CodingKey {\n")
		for _, f := range s.fields {
			fmt.Fprintf(&b, "            case %s = %q\n", f.name, f.wire)
		}
		b.WriteString("        }\n    }\n\n")
	}
	b.WriteString(`    /// Every method's path, relative to ` + g.cfg.BaseURL + ` base URL.
    static let path = "` + g.cfg.path() + `"
}

`)
	for _, s := range g.structs {
		if len(s.fields) == 0 {
			continue
		}
		fmt.Fprintf(&b, "extension API.%s {\n", s.name)
		fmt.Fprintf(&b, "    /// A missing or null key reads as the field's default (%s).\n", g.cfg.Rules)
		b.WriteString("    init(from decoder: Decoder) throws {\n        let c = try decoder.container(keyedBy: CodingKeys.self)\n        try self.init(\n")
		for i, f := range s.fields {
			sep := ","
			if i == len(s.fields)-1 {
				sep = ""
			}
			if f.typ.Kind() == reflect.Pointer {
				fmt.Fprintf(&b, "            %s: c.decodeIfPresent(%s.self, forKey: .%s)%s\n", f.name, swiftTypeOutsideAPI(f.typ.Elem()), f.name, sep)
				continue
			}
			fmt.Fprintf(&b, "            %s: c.decodeIfPresent(%s.self, forKey: .%s) ?? %s%s\n", f.name, swiftTypeOutsideAPI(f.typ), f.name, swiftDefault(f.typ), sep)
		}
		b.WriteString("        )\n    }\n}\n\n")
	}
	if g.cfg.hasGet() {
		b.WriteString(`/// Sends one call: POST path + method with the input as JSON, or GET
/// path + method with no body. A refusal throws; the conforming client
/// decides the error type.
protocol APITransport: Sendable {
    func call<Input: Encodable & Sendable, Output: Decodable & Sendable>(_ method: String, _ input: Input) async throws -> Output
    func get<Output: Decodable & Sendable>(_ method: String) async throws -> Output
}
`)
	} else {
		b.WriteString(`/// Sends one call: POST path + method with the input as JSON. A refusal
/// throws; the conforming client decides the error type.
protocol APITransport: Sendable {
    func call<Input: Encodable & Sendable, Output: Decodable & Sendable>(_ method: String, _ input: Input) async throws -> Output
}
`)
	}
	b.WriteString("\nextension APITransport {\n")
	for i, m := range g.cfg.Methods {
		if i > 0 {
			b.WriteString("\n")
		}
		if m.Get {
			fmt.Fprintf(&b, "    func %s() async throws -> API.%s {\n        try await get(%q)\n    }\n", lowerFirst(m.Name), m.Output.Name(), m.Name)
			continue
		}
		fmt.Fprintf(&b, "    func %s(_ input: API.%s) async throws -> API.%s {\n        try await call(%q, input)\n    }\n",
			lowerFirst(m.Name), m.Input.Name(), m.Output.Name(), m.Name)
	}
	b.WriteString("}\n")
	return b.Bytes()
}

// swiftTest judges in the test body, one #expect per type: its helpers only find, decode and encode, and say what
// they could not find in their #require.
func (g generator) swiftTest() []byte {
	var b bytes.Buffer
	b.WriteString(g.cfg.header())
	fmt.Fprintf(&b, `
import Foundation
import Testing
@testable import %s

/// Every wire type decodes its sample, as in %s, and
/// encodes back to the same JSON: the names and types match Go's.
struct APIWireTests {
    private static let unknownKey = #"{"zz_key_this_build_does_not_know":1}"#

    /// read each time, not a stored static: [String: Any] is not Sendable under Swift 6.
    private func samples() throws -> [String: Any] {
        let url = URL(fileURLWithPath: #filePath)
            %s
            .appendingPathComponent(%q)
        return try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any], "\(url.path) holds a JSON object")
    }
`, g.cfg.Swift.Module, g.cfg.Fixture, strings.Repeat(".deletingLastPathComponent()", climb(g.cfg.Swift.TestFile)), g.cfg.Fixture)
	b.WriteString(`
    /// The JSON decoded as T and encoded back, its keys sorted.
    private func roundTripped<T: Codable>(_: T.Type, _ json: String) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try String(decoding: encoder.encode(decoded(T.self, json)), as: UTF8.self)
    }

    private func decoded<T: Codable>(_: T.Type, _ json: String) throws -> T {
        try JSONDecoder().decode(T.self, from: Data(json.utf8))
    }

    /// Each sample, as Go writes it, encodes back to the same text, every
    /// number digit for digit: a reader that rounds writes other digits.
    @Test func everyTypeRoundTripsItsSample() throws {
`)
	for _, s := range g.structs {
		text := swiftRawString(string(g.samples[s.name]))
		fmt.Fprintf(&b, "        try #expect(roundTripped(API.%s.self, %s) == %s, %q)\n", s.name, text, text, s.name)
	}
	fmt.Fprintf(&b, "        try #expect(samples().count == %d)\n    }\n", len(g.structs))
	b.WriteString(`
    /// A key the server dropped or never sent, a null, and a key this
    /// build does not know: each still decodes, as the defaults.
    @Test func everyTypeReadsAMissingNullOrUnknownKeyAsItsDefaults() throws {
`)
	for _, s := range g.structs {
		fmt.Fprintf(&b, "        for json in [\"{}\", %s, Self.unknownKey] {\n            try #expect(decoded(API.%s.self, json) == API.%s(), \"%s from \\(json)\")\n        }\n", swiftRawString(nullObject(s)), s.name, s.name, s.name)
	}
	b.WriteString("    }\n}\n")
	return b.Bytes()
}

// swiftRawString is s as a Swift raw string literal, with one more # than any run of them after a quote in s.
func swiftRawString(s string) string {
	hashes := "#"
	for strings.Contains(s, `"`+hashes) {
		hashes += "#"
	}
	return hashes + `"` + s + `"` + hashes
}
