package model

import (
	"database/sql/driver"
	"fmt"
	"time"
)

// UnixTime is a time.Time that persists as a Unix epoch integer in
// milliseconds. SQLite has no native time type, so keeping the serialization on
// the model type lets every store implementation use the model directly in
// prepared statements.
type UnixTime time.Time

// Now returns the current time as a UnixTime, truncated to the millisecond
// resolution that survives a store round-trip unchanged.
func Now() UnixTime {
	return UnixTime(time.Now().Truncate(time.Millisecond))
}

// Time returns the underlying time.Time.
func (t UnixTime) Time() time.Time { return time.Time(t) }

// Value implements driver.Valuer.
func (t UnixTime) Value() (driver.Value, error) {
	return time.Time(t).UnixMilli(), nil
}

// Scan implements sql.Scanner.
func (t *UnixTime) Scan(src any) error {
	switch v := src.(type) {
	case int64:
		*t = UnixTime(time.UnixMilli(v))
		return nil
	case nil:
		*t = UnixTime(time.Time{})
		return nil
	}
	return fmt.Errorf("cannot scan %T into UnixTime", src)
}

// MarshalJSON emits RFC 3339 so the API stays readable and the Elm client can
// use a standard decoder.
func (t UnixTime) MarshalJSON() ([]byte, error) {
	return time.Time(t).MarshalJSON()
}

// UnmarshalJSON parses RFC 3339.
func (t *UnixTime) UnmarshalJSON(data []byte) error {
	var tt time.Time
	if err := tt.UnmarshalJSON(data); err != nil {
		return err
	}
	*t = UnixTime(tt)
	return nil
}
