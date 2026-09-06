package model

import (
	"strconv"
	"strings"
	"time"
)

// Strftime formats a time with a subset of the C strftime tokens.
//
// A subset rather than Go's own reference-time layout because the format is
// something a user types into a field, and "2006-01-02" is a magic number
// nobody outside Go recognises. %Y-%m-%d is the notation that appears on every
// other label printer, spreadsheet and date utility a person is likely to have
// met.
//
// An unknown token is left alone, percent and all. Swallowing it would turn a
// typo into silently missing text on a printed label; leaving it visible makes
// the mistake obvious in the preview, which is where it can still be fixed.
func Strftime(format string, t time.Time) string {
	if format == "" {
		format = DefaultDateFormat
	}

	var out strings.Builder
	out.Grow(len(format) + 16)

	for i := 0; i < len(format); i++ {
		if format[i] != '%' || i+1 >= len(format) {
			out.WriteByte(format[i])
			continue
		}

		i++
		if text, ok := expandToken(format[i], t); ok {
			out.WriteString(text)
			continue
		}
		out.WriteByte('%')
		out.WriteByte(format[i])
	}
	return out.String()
}

// DefaultDateFormat is what a date field formats with when nothing is set. ISO
// order, because it sorts, and because it cannot be misread as day-first or
// month-first the way a slashed date can.
const DefaultDateFormat = "%Y-%m-%d"

func expandToken(token byte, t time.Time) (string, bool) {
	switch token {
	case 'Y':
		return pad(t.Year(), 4), true
	case 'y':
		return pad(t.Year()%100, 2), true
	case 'm':
		return pad(int(t.Month()), 2), true
	case 'd':
		return pad(t.Day(), 2), true
	case 'e':
		return strconv.Itoa(t.Day()), true
	case 'b':
		return t.Format("Jan"), true
	case 'B':
		return t.Format("January"), true
	case 'a':
		return t.Format("Mon"), true
	case 'A':
		return t.Format("Monday"), true
	case 'H':
		return pad(t.Hour(), 2), true
	case 'I':
		return pad(hour12(t.Hour()), 2), true
	case 'M':
		return pad(t.Minute(), 2), true
	case 'S':
		return pad(t.Second(), 2), true
	case 'p':
		return t.Format("PM"), true
	case 'P':
		return strings.ToLower(t.Format("PM")), true
	case 'j':
		return pad(t.YearDay(), 3), true
	case 's':
		return strconv.FormatInt(t.Unix(), 10), true
	case 'N':
		return pad(t.Nanosecond()/1e6, 3), true
	case '%':
		return "%", true
	}
	return "", false
}

func hour12(hour int) int {
	hour %= 12
	if hour == 0 {
		return 12
	}
	return hour
}

func pad(n, width int) string {
	s := strconv.Itoa(n)
	if len(s) >= width {
		return s
	}
	return strings.Repeat("0", width-len(s)) + s
}
