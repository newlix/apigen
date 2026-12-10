package apigen

import (
	"bytes"
	"fmt"
	"reflect"
	"slices"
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
	switch kindOf(t) {
	case kindString:
		return "String"
	case kindBool:
		return "Bool"
	case kindInt:
		return "Int"
	case kindInt64:
		return "Int64"
	case kindFloat64:
		return "Double"
	case kindTime:
		// Foundation's, whatever the API names a type of its own
		return "Foundation.Date?"
	case kindSlice:
		return "[" + swiftTypeWithPrefix(t.Elem(), structPrefix) + "]"
	case kindPointer:
		return swiftTypeWithPrefix(t.Elem(), structPrefix) + "?"
	case kindStruct:
		return structPrefix + t.Name()
	case kindUnreadable:
	}
	panic(fmt.Sprintf("apigen: no Swift type for %v", t))
}

// swiftDefault is what a missing or null key reads as: a field the server dropped keeps its zero value in an
// installed app.
func swiftDefault(t reflect.Type) string {
	switch kindOf(t) {
	case kindString:
		return `""`
	case kindBool:
		return "false"
	case kindInt, kindInt64, kindFloat64:
		return "0"
	case kindSlice:
		return "[]"
	case kindPointer, kindTime:
		return "nil"
	case kindStruct:
		return ".init()"
	case kindUnreadable:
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
			switch kindOf(f.typ) {
			case kindTime:
				fmt.Fprintf(&b, "            %s: c.time(forKey: .%s)%s\n", f.name, f.name, sep)
			case kindPointer:
				fmt.Fprintf(&b, "            %s: c.decodeIfPresent(%s.self, forKey: .%s)%s\n", f.name, swiftTypeOutsideAPI(f.typ.Elem()), f.name, sep)
			case kindString, kindBool, kindInt, kindInt64, kindFloat64, kindStruct, kindSlice, kindUnreadable:
				fmt.Fprintf(&b, "            %s: c.decodeIfPresent(%s.self, forKey: .%s) ?? %s%s\n", f.name, swiftTypeOutsideAPI(f.typ), f.name, swiftDefault(f.typ), sep)
			}
		}
		b.WriteString("        )\n    }\n")
		if hasTime(s) {
			b.WriteString("\n    /// Each field as Swift writes it for a type with no time, and each time by encode(time:forKey:).\n")
			b.WriteString("    public func encode(to encoder: Encoder) throws {\n        var c = encoder.container(keyedBy: CodingKeys.self)\n")
			for _, f := range s.fields {
				switch kindOf(f.typ) {
				case kindTime:
					fmt.Fprintf(&b, "        try c.encode(time: self.%s, forKey: .%s)\n", f.name, f.name)
				case kindPointer:
					fmt.Fprintf(&b, "        try c.encodeIfPresent(self.%s, forKey: .%s)\n", f.name, f.name)
				case kindString, kindBool, kindInt, kindInt64, kindFloat64, kindStruct, kindSlice, kindUnreadable:
					fmt.Fprintf(&b, "        try c.encode(self.%s, forKey: .%s)\n", f.name, f.name)
				}
			}
			b.WriteString("    }\n")
		}
		b.WriteString("}\n\n")
	}
	if slices.ContainsFunc(g.structs, hasTime) {
		b.WriteString(swiftTimeCoding)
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

// swiftTimeCoding reads and writes a time as the number Go's Time writes, whatever date strategy the app's JSONDecoder
// and JSONEncoder have. Writing rounds: a Date holds seconds as a Double, and the nearest millisecond is the one read.
const swiftTimeCoding = `private extension KeyedDecodingContainer {
    /// A time as the server writes it, the milliseconds since 1970; a missing
    /// or null key is no time.
    func time(forKey key: Key) throws -> Date? {
        guard let milliseconds = try decodeIfPresent(Int64.self, forKey: key) else { return nil }
        return Date(timeIntervalSince1970: Double(milliseconds) / 1000)
    }
}

private extension KeyedEncodingContainer {
    /// A time to its nearest millisecond; no time writes no key, and a time
    /// that is no number of milliseconds (infinite, not a number) is refused.
    mutating func encode(time: Date?, forKey key: Key) throws {
        guard let time else { return }
        guard let milliseconds = Int64(exactly: (time.timeIntervalSince1970 * 1000).rounded()) else {
            throw EncodingError.invalidValue(time, .init(codingPath: codingPath + [key], debugDescription: "\(time.timeIntervalSince1970) seconds since 1970 is no time the API holds"))
        }
        try encode(milliseconds, forKey: key)
    }
}

`

// comma separates the i-th of n arguments from the next.
func comma(i, n int) string {
	if i == n-1 {
		return ""
	}
	return ","
}
