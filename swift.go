package apigen

import (
	"bytes"
	"fmt"
	"reflect"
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
	case reflect.Int:
		return "Int"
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
	case reflect.Int, reflect.Int64, reflect.Float64:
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

/// The wire types of ` + g.cfg.GoDir + ` (Go). An app type that needs another shape
/// converts from these.
public enum API {
`)
	for _, s := range g.structs {
		fmt.Fprintf(&b, "    public struct %s: Codable, Hashable, Sendable {\n", s.name)
		if len(s.fields) == 0 {
			b.WriteString("        public init() {}\n    }\n\n")
			continue
		}
		for _, f := range s.fields {
			fmt.Fprintf(&b, "        public var %s: %s\n", f.name, swiftType(f.typ))
		}
		b.WriteString("\n        public init(\n")
		for i, f := range s.fields {
			fmt.Fprintf(&b, "            %s: %s = %s%s\n", f.name, swiftType(f.typ), swiftDefault(f.typ), comma(i, len(s.fields)))
		}
		b.WriteString("        ) {\n")
		for _, f := range s.fields {
			fmt.Fprintf(&b, "            self.%s = %s\n", f.name, f.name)
		}
		b.WriteString("        }\n\n        enum CodingKeys: String, CodingKey {\n")
		for _, f := range s.fields {
			fmt.Fprintf(&b, "            case %s = %q\n", f.name, f.wire)
		}
		b.WriteString("        }\n    }\n\n")
	}
	b.WriteString(`    /// Every method's path, relative to the server's base URL.
    public static let path = "` + g.cfg.path() + `"
}

`)
	for _, s := range g.structs {
		if len(s.fields) == 0 {
			continue
		}
		fmt.Fprintf(&b, "extension API.%s {\n", s.name)
		b.WriteString("    /// A missing or null key reads as the field's default.\n")
		b.WriteString("    public init(from decoder: Decoder) throws {\n        let c = try decoder.container(keyedBy: CodingKeys.self)\n        try self.init(\n")
		for i, f := range s.fields {
			sep := comma(i, len(s.fields))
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
public protocol APITransport: Sendable {
    func call<Input: Encodable & Sendable, Output: Decodable & Sendable>(_ method: String, _ input: Input) async throws -> Output
    func get<Output: Decodable & Sendable>(_ method: String) async throws -> Output
}
`)
	} else {
		b.WriteString(`/// Sends one call: POST path + method with the input as JSON. A refusal
/// throws; the conforming client decides the error type.
public protocol APITransport: Sendable {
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
			fmt.Fprintf(&b, "    public func %s() async throws -> API.%s {\n        try await get(%q)\n    }\n", lowerFirst(m.Name), m.Output.Name(), m.Name)
			continue
		}
		fmt.Fprintf(&b, "    public func %s(_ input: API.%s) async throws -> API.%s {\n        try await call(%q, input)\n    }\n",
			lowerFirst(m.Name), m.Input.Name(), m.Output.Name(), m.Name)
	}
	b.WriteString("}\n")
	return b.Bytes()
}

// comma separates the i-th of n arguments from the next.
func comma(i, n int) string {
	if i == n-1 {
		return ""
	}
	return ","
}
