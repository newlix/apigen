package apigen

import (
	"fmt"
	"math"
	"reflect"
	"strconv"
	"time"
)

// Time is an instant to the millisecond, the one type a time crosses the API in: a field of a Go API type holds a
// Time, never a time.Time, a bare number or a string. On the wire it is the whole number of milliseconds since 1970 in
// UTC, as JavaScript's Date.getTime gives and new Date takes, and no time (the zero value) is null; the apps read it as
// Swift's Date? and Kotlin's Instant?, null or a missing key as none. Two Times of one millisecond are ==, whatever
// zone they were made in.
type Time struct {
	// ms counts the milliseconds from January 1 of year 1, UTC, where time.Time's zero is: the zero value is the zero
	// time, and the first millisecond of 1970 is a time like any other.
	ms int64
}

// yearOneToUnix is the milliseconds from January 1 of year 1 to January 1 of 1970, both UTC.
const yearOneToUnix = 62135596800_000

// TimeOf is t to the millisecond, the rest dropped; the zero time.Time is the zero Time.
func TimeOf(t time.Time) Time {
	return Time{ms: t.UnixMilli() + yearOneToUnix}
}

// Time is t as a time.Time in UTC; the zero Time is the zero time.Time.
func (t Time) Time() time.Time {
	return time.UnixMilli(t.ms - yearOneToUnix).UTC()
}

// String is t as its time.Time prints.
func (t Time) String() string {
	return t.Time().String()
}

// IsZero is whether t is no time.
func (t Time) IsZero() bool {
	return t.ms == 0
}

// MarshalJSON writes t as its milliseconds since 1970, and no time as null.
func (t Time) MarshalJSON() ([]byte, error) {
	if t.IsZero() {
		return []byte("null"), nil
	}
	return strconv.AppendInt(nil, t.ms-yearOneToUnix, 10), nil
}

// UnmarshalJSON reads a null as no time, and a whole number as the milliseconds since 1970.
func (t *Time) UnmarshalJSON(text []byte) error {
	if string(text) == "null" {
		*t = Time{}
		return nil
	}
	ms, err := strconv.ParseInt(string(text), 10, 64)
	// past the first, ms + yearOneToUnix is more than an int64 holds; the second is the zero Time, which is null
	if err != nil || ms > math.MaxInt64-yearOneToUnix || ms == -yearOneToUnix {
		return fmt.Errorf("apigen: %s is not a time, the whole number of milliseconds since 1970", text)
	}
	*t = Time{ms: ms + yearOneToUnix}
	return nil
}

// isTime is whether t is Time, which kindOf asks before reflect's kind: that is a struct's.
func isTime(t reflect.Type) bool {
	return t == reflect.TypeFor[Time]()
}

// hasTime is whether a field of s is a Time: the generated file then holds the code that reads and writes one.
func hasTime(s structType) bool {
	for _, f := range s.fields {
		if kindOf(f.typ) == kindTime {
			return true
		}
	}
	return false
}
