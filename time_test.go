package apigen

import (
	jsonv2 "encoding/json/v2"
	"testing"
	"time"
)

type Visit struct {
	At Time `json:"at"`
}

func TestATimeIsOneMillisecondWhateverItsZoneOrWhatIsFiner(t *testing.T) {
	t.Parallel()
	at := time.Date(2026, time.December, 11, 8, 0, 0, 123_999_999, time.UTC)
	taipei := time.FixedZone("Asia/Taipei", 8*60*60)
	if TimeOf(at) != TimeOf(at.In(taipei)) {
		t.Errorf("TimeOf(%v) != TimeOf(%v), want one Time of one instant", at, at.In(taipei))
	}
	if TimeOf(at) != TimeOf(at.Truncate(time.Millisecond)) {
		t.Errorf("TimeOf(%v) keeps what is finer than its millisecond, want the millisecond alone", at)
	}
	if TimeOf(at) == TimeOf(at.Truncate(time.Second)) {
		t.Errorf("TimeOf(%v) is its second alone, want its millisecond", at)
	}
	if got, want := TimeOf(at.In(taipei)).Time(), at.Truncate(time.Millisecond); got != want {
		t.Errorf("TimeOf(%v).Time() = %v, want %v in UTC", at.In(taipei), got, want)
	}
	// before 1970 the millisecond a finer time belongs to is the one below it
	before := time.Date(1969, time.December, 31, 23, 59, 59, 999_900_000, time.UTC)
	if got, want := TimeOf(before).Time(), before.Truncate(time.Millisecond); got != want {
		t.Errorf("TimeOf(%v).Time() = %v, want %v", before, got, want)
	}
}

func TestTheZeroTimeIsNoTimeAndTheStartOf1970IsATime(t *testing.T) {
	t.Parallel()
	var none Time
	if TimeOf(time.Time{}) != none || !none.IsZero() {
		t.Errorf("TimeOf(the zero time.Time) = %v, want the zero Time", TimeOf(time.Time{}))
	}
	if got, want := TimeOf(time.UnixMilli(1796976000123)).String(), "2026-12-11 08:00:00.123 +0000 UTC"; got != want {
		t.Errorf("a Time prints as %s, want %s, as its time.Time prints", got, want)
	}
	if got := none.Time(); got != (time.Time{}) {
		t.Errorf("the zero Time's Time() = %v, want the zero time.Time", got)
	}
	if epoch := TimeOf(time.UnixMilli(0)); epoch.IsZero() {
		t.Error("the first millisecond of 1970 is no time, want a time like any other")
	}
}

// A time is its milliseconds since 1970, no time is null, and a null reads as no time over a field that held one.
func TestATimeIsWrittenAsItsMillisecondsAndNoTimeAsNull(t *testing.T) {
	t.Parallel()
	at := TimeOf(time.Date(2026, time.December, 11, 16, 0, 0, 123_000_000, time.FixedZone("Asia/Taipei", 8*60*60)))
	for _, c := range []struct {
		at   Time
		text string
	}{
		{at, `{"at":1796976000123}`},
		{TimeOf(time.UnixMilli(0)), `{"at":0}`},
		{TimeOf(time.UnixMilli(-1)), `{"at":-1}`},
		{Time{}, `{"at":null}`},
	} {
		got, err := jsonv2.Marshal(Visit{At: c.at})
		if err != nil || string(got) != c.text {
			t.Errorf("Marshal(%v) = %s, %v, want %s", c.at.Time(), got, err, c.text)
		}
		held := Visit{At: TimeOf(time.UnixMilli(1))}
		if err = jsonv2.Unmarshal([]byte(c.text), &held); err != nil || held.At != c.at {
			t.Errorf("Unmarshal(%s) = %v, %v, want %v", c.text, held.At.Time(), err, c.at.Time())
		}
	}
}

func TestWhatIsNoWholeNumberIsRefusedAsATimeWithTheFormatItWants(t *testing.T) {
	t.Parallel()
	// the last two: a number past what a Time holds, and the one that would read as no time, which is null's
	for _, text := range []string{`"2026-12-11T08:00:00Z"`, `"1796976000123"`, `1796976000.5`, `1.796976e12`, `true`, `9223372036854775807`, `-62135596800000`} {
		var at Time
		err := at.UnmarshalJSON([]byte(text))
		want := "apigen: " + text + " is not a time, the whole number of milliseconds since 1970"
		if err == nil || err.Error() != want {
			t.Errorf("reading %s: error %v, want %q", text, err, want)
		}
	}
}
