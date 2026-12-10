package apigen

import (
	"bytes"
	"encoding/json/jsontext"
	jsonv2 "encoding/json/v2"
	"errors"
	"fmt"
	"reflect"
	"time"
)

// sample fills every field with a value of its own, so a field read under another's name shows.
func sample(t reflect.Type, path string, n *int) any {
	*n++
	switch kindOf(t) {
	case kindString:
		return path
	case kindBool:
		return true
	case kindInt:
		// as an int64's: Go's int is 64 bits on every server, and Swift's and Kotlin's that read it are too
		return 1<<53 + 1 + 2**n
	case kindInt64:
		// odd and above 2^53: a reader that takes numbers as float64 returns its neighbor
		return int64(1<<53 + 1 + 2**n)
	case kindFloat64:
		// a third past an integer: a reader that takes it as a float32 writes it back in fewer digits
		return float64(*n) + 1.0/3
	case kindTime:
		return sampleTime(*n).UnixMilli()
	case kindSlice:
		return []any{sample(t.Elem(), path+"[0]", n)}
	case kindPointer:
		return sample(t.Elem(), path, n)
	case kindStruct:
		m := map[string]any{}
		for i := range t.NumField() {
			f := t.Field(i)
			wire := wireName(f)
			m[wire] = sample(f.Type, path+"."+wire, n)
		}
		return m
	case kindUnreadable:
	}
	panic(fmt.Sprintf("apigen: no sample for %v", t))
}

// sampleTime is the n-th field's time, no two fields' alike, and not on a whole second: a reader that keeps seconds
// alone writes another number.
func sampleTime(n int) time.Time {
	return time.Date(2026, time.December, 11, 8, 17, 29, 0, time.UTC).Add(time.Duration(n)*7919*time.Second + time.Duration(1+n%999)*time.Millisecond)
}

// checkedSamples is each struct type's sample as compact JSON, its keys sorted, by the type's name. Each is checked to
// come back the same, number for number, from the Go type: decoded into it and encoded again.
func checkedSamples(structs []structType) (map[string]jsontext.Value, error) {
	out := map[string]jsontext.Value{}
	for _, s := range structs {
		n := 0
		text, err := jsonv2.Marshal(sample(s.typ, s.name, &n), jsonv2.Deterministic(true))
		if err != nil {
			return nil, err
		}
		v := reflect.New(s.typ)
		if err = jsonv2.Unmarshal(text, v.Interface()); err != nil {
			return nil, fmt.Errorf("apigen: Go cannot read %s's sample: %w", s.name, err)
		}
		back, err := sortedKeys(v.Interface())
		if err != nil {
			return nil, fmt.Errorf("apigen: Go cannot write %s's sample back: %w", s.name, err)
		}
		if !bytes.Equal(back, text) {
			return nil, fmt.Errorf("apigen: Go reads %s's sample back as %s, want %s", s.name, back, text)
		}
		out[s.name] = text
	}
	return out, nil
}

// fixture is every sample by its type's name.
func (w wire) fixture() ([]byte, error) {
	out, err := jsonv2.Marshal(w.samples, jsonv2.Deterministic(true), jsontext.WithIndent("  "), jsontext.EscapeForHTML(true))
	if err != nil {
		return nil, err
	}
	return append(out, '\n'), nil
}

// sortedKeys is v as compact JSON with every object's keys sorted, each number written as v writes it.
func sortedKeys(v any) (jsontext.Value, error) {
	text, err := jsonv2.Marshal(v)
	if err != nil {
		return nil, err
	}
	keepNumbers := jsonv2.UnmarshalFromFunc(func(dec *jsontext.Decoder, v *any) error {
		if dec.PeekKind() != '0' {
			return errors.ErrUnsupported
		}
		number, err := dec.ReadValue()
		*v = number.Clone()
		return err
	})
	var tree any
	if err := jsonv2.Unmarshal(text, &tree, jsonv2.WithUnmarshalers(keepNumbers)); err != nil {
		return nil, err
	}
	return jsonv2.Marshal(tree, jsonv2.Deterministic(true))
}
