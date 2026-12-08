// Package apigen writes an app's side of a Go API: Swift (and, when asked, Kotlin) types with their JSON names, one
// client function per method, and a fixture with one sample of every type with every field set, which each app's
// generated test decodes and encodes back. A missing or null key reads as the field's zero value, so a field the
// server drops keeps a default in an app already installed. A repository's own program fills a Config from its API
// package and calls Write; its test calls Stale to refuse generated files that differ.
package apigen

import (
	"bytes"
	"encoding/json/jsontext"
	"errors"
	"fmt"
	"io/fs"
	"os"
	"path/filepath"
	"reflect"
	"slices"
	"strings"
	"unicode"
)

// Config is one repository's API and where its generated files go. Every path is relative to the repository's root.
type Config struct {
	// Methods are the calls an app makes, each with a client function, in the order the files list them. A method
	// the apps never call is left out, with its types.
	Methods []Method
	// Types are the types the apps decode or encode besides the methods' inputs and outputs (a refusal's body).
	Types []reflect.Type
	// Path is every method's path relative to the base URL ("v1/"); a leading slash is dropped.
	Path string
	// BaseURL names whose base URL Path is relative to, as the doc comments say it ("the API's").
	BaseURL string
	// Source is the folder of the Go package the types come from, as the header names it ("api/").
	Source string
	// Rules is the Go file that says why a missing key reads as its default, which the decoders' doc comments name
	// ("api/api.go").
	Rules string
	// Fixture is the samples' JSON, which the apps' tests read.
	Fixture string
	Swift   Swift
	// Kotlin is left zero when the repository has no Android app: then no Kotlin is written.
	Kotlin Kotlin
}

// Method is one call: POST Path + Name with Input as JSON, answered with Output.
type Method struct {
	Name   string
	Input  reflect.Type
	Output reflect.Type
	// Get sends the call as GET Path + Name with no body (a response a cache in front of the server can answer):
	// Input has no fields, and the client function takes no input.
	Get bool
}

// Swift is where the Swift files go.
type Swift struct {
	// File holds the types, `enum API`, and the client functions, an extension of `protocol APITransport`.
	File string
	// TestFile is the round-trip test (Swift Testing). It finds Fixture by climbing from its own path to the root.
	TestFile string
	// Module is the app module the test imports with @testable.
	Module string
}

// Kotlin is where the Kotlin files go.
type Kotlin struct {
	File     string
	TestFile string
	// Package is both files' package.
	Package string
	// ModuleDir is the Gradle module whose unit tests run TestFile ("android/app"): the test opens Fixture
	// relative to it.
	ModuleDir string
}

// Generate returns every generated file by its path. The error names what it cannot write: an incomplete Config, a
// field the apps cannot read (no JSON name, a map, an interface, an int that is not int64, an unnamed struct), two
// types of one name, a type whose sample Go reads back changed, a Get method whose Input has fields, and a Get method
// in a Config with Kotlin (no Android app has called one: its transport's shape is decided when one does).
func Generate(cfg Config) (map[string][]byte, error) {
	if cfg.Swift.File == "" || cfg.Swift.TestFile == "" || cfg.Swift.Module == "" || cfg.Fixture == "" {
		return nil, errors.New("apigen: Swift.File, Swift.TestFile, Swift.Module and Fixture are required")
	}
	withKotlin := cfg.Kotlin != (Kotlin{})
	if withKotlin && (cfg.Kotlin.File == "" || cfg.Kotlin.TestFile == "" || cfg.Kotlin.Package == "" || cfg.Kotlin.ModuleDir == "") {
		return nil, errors.New("apigen: Kotlin needs File, TestFile, Package and ModuleDir, or none of them")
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
	samples, err := checkedSamples(structs)
	if err != nil {
		return nil, err
	}
	g := generator{cfg: cfg, structs: structs, samples: samples}
	fixture, err := g.fixture()
	if err != nil {
		return nil, err
	}
	files := map[string][]byte{
		cfg.Swift.File:     g.swift(),
		cfg.Swift.TestFile: g.swiftTest(),
		cfg.Fixture:        fixture,
	}
	if withKotlin {
		files[cfg.Kotlin.File] = g.kotlin()
		files[cfg.Kotlin.TestFile] = g.kotlinTest()
	}
	return files, nil
}

// Write writes every generated file under root, making its folders.
func Write(cfg Config, root string) error {
	files, err := Generate(cfg)
	if err != nil {
		return err
	}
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
	var stale []string
	for path, want := range files {
		got, err := os.ReadFile(filepath.Join(root, path))
		if errors.Is(err, fs.ErrNotExist) {
			stale = append(stale, path)
			continue
		}
		if err != nil {
			return nil, err
		}
		if !bytes.Equal(got, want) {
			stale = append(stale, path)
		}
	}
	slices.Sort(stale)
	return stale, nil
}

// roots are the types the apps decode or encode: every method's input and output, then Types.
func (cfg Config) roots() []reflect.Type {
	var out []reflect.Type
	for _, m := range cfg.Methods {
		out = append(out, m.Input, m.Output)
	}
	return append(out, cfg.Types...)
}

func (cfg Config) header() string {
	return "// Code generated by `go run ./cmd/apigen` from " + cfg.Source + ". DO NOT EDIT.\n"
}

func (cfg Config) path() string {
	return strings.TrimPrefix(cfg.Path, "/")
}

func (cfg Config) hasGet() bool {
	return slices.ContainsFunc(cfg.Methods, func(m Method) bool { return m.Get })
}

type generator struct {
	cfg     Config
	structs []structType
	samples map[string]jsontext.Value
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
			if !readable(f.Type) {
				return fmt.Errorf("apigen: %s.%s has type %v, which the apps cannot read", t.Name(), f.Name, f.Type)
			}
			if inner := elem(f.Type); inner.Kind() == reflect.Struct {
				if inner.Name() == "" {
					return fmt.Errorf("apigen: %s.%s is an unnamed struct; the apps name each type", t.Name(), f.Name)
				}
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
		if err := walk(t); err != nil {
			return nil, err
		}
	}
	return out, nil
}

// readable is whether the apps' types, defaults and samples cover t.
func readable(t reflect.Type) bool {
	switch t.Kind() {
	case reflect.String, reflect.Bool, reflect.Int64, reflect.Float64, reflect.Struct:
		return true
	case reflect.Slice, reflect.Pointer:
		return readable(t.Elem())
	}
	return false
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

// nullObject is s with every key null, which each app reads as s's defaults.
func nullObject(s structType) string {
	keys := make([]string, 0, len(s.fields))
	for _, f := range s.fields {
		keys = append(keys, fmt.Sprintf("%q:null", f.wire))
	}
	return "{" + strings.Join(keys, ",") + "}"
}

// climb is how many folders up from path the repository's root is.
func climb(path string) int {
	return len(strings.Split(filepath.ToSlash(filepath.Clean(path)), "/"))
}
