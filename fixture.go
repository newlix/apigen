package apigen

import (
	"encoding/json/jsontext"
	jsonv2 "encoding/json/v2"
	"fmt"
	"reflect"
)

// sample fills every field with a value of its own, so a field read under another's name shows.
func sample(t reflect.Type, path string, n *int) any {
	*n++
	switch t.Kind() {
	case reflect.String:
		return path
	case reflect.Bool:
		return true
	case reflect.Int64:
		// odd and above 2^53: a reader that takes numbers as float64 returns its neighbor
		return int64(1<<53 + 1 + 2**n)
	case reflect.Float64:
		// a float32 cannot hold it
		return float64(*n) + 0.1
	case reflect.Slice:
		return []any{sample(t.Elem(), path+"[0]", n)}
	case reflect.Pointer:
		return sample(t.Elem(), path, n)
	case reflect.Struct:
		m := map[string]any{}
		for i := range t.NumField() {
			f := t.Field(i)
			wire := wireName(f)
			m[wire] = sample(f.Type, path+"."+wire, n)
		}
		return m
	}
	panic(fmt.Sprintf("apigen: no sample for %v", t))
}

// fixture is one sample of every struct type, by its name.
func (g generator) fixture() ([]byte, error) {
	all := map[string]any{}
	for _, s := range g.structs {
		n := 0
		all[s.name] = sample(s.typ, s.name, &n)
	}
	out, err := jsonv2.Marshal(all, jsonv2.Deterministic(true), jsontext.WithIndent("  "), jsontext.EscapeForHTML(true))
	if err != nil {
		return nil, err
	}
	return append(out, '\n'), nil
}
