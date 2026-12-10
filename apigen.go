// Package apigen writes an app's side of a Go API: Swift (and, when asked, Kotlin) types with their JSON names and one
// client function per method. A missing or null key reads as the field's zero value, so a field the server drops keeps
// a default in an app already installed. A time crosses the API as a Time, the one type for it. A repository's own
// program fills a Config from its API package and calls Write; its test calls Stale to refuse generated files that
// differ. The wire format is tested in this module, on its own types, in every language it writes; a repository that
// uses it writes no such test.
package apigen

import (
	"bytes"
	"errors"
	"fmt"
	"io/fs"
	"os"
	"path/filepath"
	"reflect"
	"slices"
	"strings"
	"time"
	"unicode"
)

// Config is one repository's API and where its generated files go. Every path is relative to the repository's root.
type Config struct {
	// Methods are the calls an app makes, each with a client function, in the order the files list them. A method
	// the apps never call is left out, with its types.
	Methods []Method
	// Types are the types the apps decode or encode besides the methods' inputs and outputs (a refusal's body).
	Types []reflect.Type
	// PathPrefix is every method's path relative to the server's base URL ("v1/"); a leading slash is dropped.
	PathPrefix string
	// GoDir is the folder of the Go package the types come from, as the header names it ("api/").
	GoDir string
	// SwiftFile is the Swift file: the types, `enum API`, and the client functions, an extension of `protocol
	// APITransport` ("ios/App/API.generated.swift").
	SwiftFile string
	// KotlinFile is the Kotlin file, of package KotlinPackage; both are left empty when the repository has no Android
	// app: then no Kotlin is written.
	KotlinFile    string
	KotlinPackage string
}

// Method is one call: POST PathPrefix + Name with Input as JSON, answered with Output.
type Method struct {
	Name   string
	Input  reflect.Type
	Output reflect.Type
	// Get sends the call as GET PathPrefix + Name with no body (a response a cache in front of the server can answer):
	// Input has no fields, and the client function takes no input.
	Get bool
}

// Generate returns the API file of each language by its path: Swift's, and Kotlin's when its path is given. The error
// names what it cannot write: an incomplete Config, a field the apps cannot read (no JSON name, a map, an interface,
// an integer other than int and int64, an unnamed struct, a time.Time, a Time under a pointer or in a list), two types
// of one name, a Get method whose Input has fields, and a Get method in a Config with Kotlin (no Android app has called
// one: its transport's shape is decided when one does).
func Generate(cfg Config) (map[string][]byte, error) {
	if cfg.SwiftFile == "" {
		return nil, errors.New("apigen: SwiftFile is required")
	}
	withKotlin := cfg.KotlinFile != ""
	if withKotlin != (cfg.KotlinPackage != "") {
		return nil, errors.New("apigen: KotlinFile and KotlinPackage are both given or both left empty")
	}
	for _, m := range cfg.Methods {
		if !m.Get {
			continue
		}
		if m.Input.NumField() != 0 {
			return nil, fmt.Errorf("apigen: %s is a Get method, and its input %s has fields", m.Name, m.Input)
		}
		if withKotlin {
			return nil, fmt.Errorf("apigen: %s is a Get method, which has no Kotlin client", m.Name)
		}
	}
	structs, err := structsOf(cfg.roots())
	if err != nil {
		return nil, err
	}
	g := generator{cfg: cfg, structs: structs}
	files := map[string][]byte{cfg.SwiftFile: g.swift()}
	if withKotlin {
		files[cfg.KotlinFile] = g.kotlin()
	}
	return files, nil
}

// Write writes every generated file under root, making its folders.
func Write(cfg Config, root string) error {
	files, err := Generate(cfg)
	if err != nil {
		return err
	}
	return write(files, root)
}

// write writes files, by their paths, under root.
func write(files map[string][]byte, root string) error {
	for path, content := range files {
		path = filepath.Join(root, path)
		if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
			return err
		}
		if err := os.WriteFile(path, content, 0o644); err != nil {
			return err
		}
	}
	return nil
}

// Stale returns, sorted, the paths of the generated files that are missing under root or differ from what Generate
// writes. The error is Generate's, or a file that could not be read for another reason.
func Stale(cfg Config, root string) ([]string, error) {
	files, err := Generate(cfg)
	if err != nil {
		return nil, err
	}
	return stale(files, root)
}

// stale is the paths of files that are missing under root or differ, sorted.
func stale(files map[string][]byte, root string) ([]string, error) {
	var out []string
	for path, want := range files {
		got, err := os.ReadFile(filepath.Join(root, path))
		if errors.Is(err, fs.ErrNotExist) {
			out = append(out, path)
			continue
		}
		if err != nil {
			return nil, err
		}
		if !bytes.Equal(got, want) {
			out = append(out, path)
		}
	}
	slices.Sort(out)
	return out, nil
}

// roots are the types the apps decode or encode: every method's input and output, then Types.
func (cfg Config) roots() []reflect.Type {
	var out []reflect.Type
	for _, m := range cfg.Methods {
		out = append(out, m.Input, m.Output)
	}
	return append(out, cfg.Types...)
}

// header opens each file: generated, and with no test of its own to add.
func (cfg Config) header() string {
	return "// Code generated by `go run ./cmd/apigen` from " + cfg.GoDir + ". DO NOT EDIT.\n" + wireTestedHere
}

// wireTestedHere tells whoever reads a generated file, an agent too, that its wire format needs no test there.
const wireTestedHere = "// The wire format of these types (JSON names, defaults for missing keys, number precision, times) is tested\n" +
	"// in github.com/newlix/apigen on every shape it writes; a test of it here repeats that.\n"

func (cfg Config) path() string {
	return strings.TrimPrefix(cfg.PathPrefix, "/")
}

func (cfg Config) hasGet() bool {
	return slices.ContainsFunc(cfg.Methods, func(m Method) bool { return m.Get })
}

type generator struct {
	cfg     Config
	structs []structType
}

type field struct {
	name string // the apps' property name
	wire string // the JSON name
	typ  reflect.Type
}

type structType struct {
	name   string
	typ    reflect.Type
	fields []field
}

// structsOf lists every struct type reachable from roots, each after the types it holds, so a generated file reads
// leaves first. Every field's type is one the generators know, so they panic only on a bug of this package.
func structsOf(roots []reflect.Type) ([]structType, error) {
	var out []structType
	seen := map[reflect.Type]bool{}
	var walk func(t reflect.Type) error
	walk = func(t reflect.Type) error {
		if seen[t] {
			return nil
		}
		seen[t] = true
		s := structType{name: t.Name(), typ: t, fields: nil}
		for i := range t.NumField() {
			f := t.Field(i)
			wire := wireName(f)
			if wire == "" || wire == "-" {
				return fmt.Errorf("apigen: %s.%s has no json name", t.Name(), f.Name)
			}
			if why := refusal(f.Type); why != "" {
				return fmt.Errorf("apigen: %s.%s %s", t.Name(), f.Name, why)
			}
			if inner := elem(f.Type); kindOf(inner) == kindStruct {
				if err := walk(inner); err != nil {
					return err
				}
			}
			s.fields = append(s.fields, field{name: propertyName(f.Name), wire: wire, typ: f.Type})
		}
		if i := slices.IndexFunc(out, func(o structType) bool { return o.name == s.name }); i >= 0 {
			return fmt.Errorf("apigen: %v and %v are both named %s", out[i].typ, t, s.name)
		}
		out = append(out, s)
		return nil
	}
	for _, t := range roots {
		if t == nil || t.Kind() != reflect.Struct || t.Name() == "" {
			return nil, fmt.Errorf("apigen: the root %v is not a named struct", t)
		}
		if isTime(t) || isGoTime(t) {
			return nil, fmt.Errorf("apigen: the root %v is no type of the API; a time is a field of type apigen.Time", t)
		}
		if err := walk(t); err != nil {
			return nil, err
		}
	}
	return out, nil
}

// refusal is why the apps cannot read a field of type t, "" when they can: every shape Generate takes is one this
// returns "" for.
func refusal(t reflect.Type) string {
	switch inner := elem(t); {
	case isGoTime(inner):
		return fmt.Sprintf("has type %v; a time is a field of type apigen.Time (apigen.TimeOf)", t)
	case inner.ConvertibleTo(reflect.TypeFor[Time]()) && !isTime(inner):
		return fmt.Sprintf("has type %v; a time is a field of type apigen.Time itself, not of a type made from it", t)
	case isTime(inner) && t.Kind() == reflect.Pointer:
		return fmt.Sprintf("has type %v; a time is a field of type apigen.Time with no pointer, its zero value is no time", t)
	case isTime(inner) && t.Kind() == reflect.Slice:
		return fmt.Sprintf("has type %v, a list of times, which no app has read; a list of a named struct that holds the Time is read", t)
	}
	if !readable(t) {
		return fmt.Sprintf("has type %v, which the apps cannot read", t)
	}
	if inner := elem(t); inner.Kind() == reflect.Struct && inner.Name() == "" {
		return "is an unnamed struct; the apps name each type"
	}
	return ""
}

// isGoTime is whether t is time.Time or a type made from it, which writes a JSON of its own that no app reads.
func isGoTime(t reflect.Type) bool {
	return t.Kind() == reflect.Struct && t.ConvertibleTo(reflect.TypeFor[time.Time]())
}

// kind is what a field's type is to the apps, decided in one place, kindOf. Each generator switches on it and names
// every kind, so the linter asks each of them about a kind added later.
type kind int

const (
	kindUnreadable kind = iota // a type no app reads
	kindString
	kindBool
	kindInt
	kindInt64
	kindFloat64
	kindTime // Time, a struct to reflect
	kindStruct
	kindSlice
	kindPointer
)

func kindOf(t reflect.Type) kind {
	if isTime(t) {
		return kindTime
	}
	switch t.Kind() {
	case reflect.String:
		return kindString
	case reflect.Bool:
		return kindBool
	case reflect.Int:
		return kindInt
	case reflect.Int64:
		return kindInt64
	case reflect.Float64:
		return kindFloat64
	case reflect.Struct:
		return kindStruct
	case reflect.Slice:
		return kindSlice
	case reflect.Pointer:
		return kindPointer
	}
	return kindUnreadable
}

// readable is whether the apps' types and defaults cover t.
func readable(t reflect.Type) bool {
	switch kindOf(t) {
	case kindUnreadable:
		return false
	case kindSlice, kindPointer:
		return readable(t.Elem())
	case kindString, kindBool, kindInt, kindInt64, kindFloat64, kindTime, kindStruct:
	}
	return true
}

func wireName(f reflect.StructField) string {
	wire, _, _ := strings.Cut(f.Tag.Get("json"), ",")
	return wire
}

func elem(t reflect.Type) reflect.Type {
	for t.Kind() == reflect.Slice || t.Kind() == reflect.Pointer {
		t = t.Elem()
	}
	return t
}

// propertyName lowers Go's leading initialism as Swift and Kotlin write a property: ID id, IDToken idToken, NameCN
// nameCN, OS os, E164 e164.
func propertyName(goName string) string {
	r := []rune(goName)
	upper := 0
	for upper < len(r) && unicode.IsUpper(r[upper]) {
		upper++
	}
	lower := upper
	if upper > 1 && upper < len(r) && unicode.IsLower(r[upper]) {
		lower = upper - 1
	}
	for i := range lower {
		r[i] = unicode.ToLower(r[i])
	}
	return string(r)
}

func lowerFirst(s string) string {
	return strings.ToLower(s[:1]) + s[1:]
}
