package model

import (
	"regexp"
	"slices"
	"strconv"
	"strings"
	"time"
)

// slotPattern matches a template slot reference such as {{sku}}. Names are
// restricted to word characters so that ordinary braces in label text — a JSON
// snippet in a QR payload, say — are left alone.
var slotPattern = regexp.MustCompile(`\{\{\s*(\w+)\s*\}\}`)

// Slots returns the parameter names referenced anywhere in the label, sorted
// and deduplicated.
//
// This reads the objects rather than the declared ParamDefs, so the user
// interface can offer a field for a slot the moment it is typed, and can point
// out a slot that nothing supplies.
func (l Label) Slots() []string {
	seen := map[string]struct{}{}
	for _, o := range l.Objects {
		for _, s := range slotsIn(o) {
			seen[s] = struct{}{}
		}
	}

	slots := make([]string, 0, len(seen))
	for s := range seen {
		slots = append(slots, s)
	}
	slices.Sort(slots)
	return slots
}

// Bind returns a copy of the label with every template slot replaced.
//
// Binding produces a new label rather than mutating in place because the
// template itself has to survive to be bound again with the next set of
// values. A slot with no value falls back to its declared default, and then to
// the empty string: printing a label with one field blank is more useful than
// refusing to print at all.
func (l Label) Bind(params map[string]string) Label {
	return l.BindAt(time.Now(), params)
}

// BindAt is Bind with the clock supplied.
//
// A date field resolves against a time rather than reading one, so the same
// label binds to the same text in a test as it does on the printer. Every other
// field type ignores it.
func (l Label) BindAt(now time.Time, params map[string]string) Label {
	values := make(map[string]string, len(l.Params))
	for _, p := range l.Params {
		values[p.Name] = p.resolve(now, params[p.Name])
	}
	for name, v := range params {
		// A slot the label never declared has no type and no default, so the
		// supplied value is all there is. Typing {{sku}} and printing it
		// without declaring it first has to work.
		if _, declared := values[name]; !declared {
			values[name] = v
		}
	}

	bound := l
	bound.Objects = make(Objects, len(l.Objects))
	for i, o := range l.Objects {
		bound.Objects[i] = bindObject(o, values)
	}
	return bound
}

// resolve turns a supplied value into the text that goes on the label.
//
// A date ignores what was supplied. It is the one field type whose value is not
// the user's to give: "today" is what makes a production date a production date
// rather than a number somebody typed, and an expiry date is the same fact
// offset. Letting a value through would quietly turn one into the other.
func (p ParamDef) resolve(now time.Time, supplied string) string {
	switch p.Kind {
	case ParamDate:
		return Strftime(p.Format, now.AddDate(0, 0, p.OffsetDays))

	case ParamNumber:
		return p.formatNumber(pick(supplied, p.Default))
	}

	return pick(supplied, p.Default)
}

// formatNumber prints a number to a fixed width and precision.
//
// Something that will not parse is passed through untouched rather than
// replaced with a zero. A field holding "N/A" prints "N/A", which is visibly
// wrong on the label and can be fixed; a silent 0 is indistinguishable from a
// real reading.
func (p ParamDef) formatNumber(value string) string {
	trimmed := strings.TrimSpace(value)
	if trimmed == "" {
		return ""
	}

	n, err := strconv.ParseFloat(trimmed, 64)
	if err != nil {
		return value
	}

	decimals := p.Decimals
	if decimals < 0 {
		decimals = 0
	}
	text := strconv.FormatFloat(n, 'f', decimals, 64)

	// Padding counts the integer part only, so asking for six digits and two
	// decimals gives 000042.50 rather than 042.50 — the width of the number,
	// not the width of the string.
	sign := ""
	if strings.HasPrefix(text, "-") {
		sign, text = "-", text[1:]
	}

	whole, fraction, hasFraction := strings.Cut(text, ".")
	for len(whole) < p.Digits {
		whole = "0" + whole
	}
	if hasFraction {
		return sign + whole + "." + fraction
	}
	return sign + whole
}

func pick(supplied, fallback string) string {
	if supplied != "" {
		return supplied
	}
	return fallback
}

// slotsIn returns the slot names referenced by one object.
func slotsIn(o Object) []string {
	var names []string
	for _, text := range bindableStrings(o) {
		for _, m := range slotPattern.FindAllStringSubmatch(text, -1) {
			names = append(names, m[1])
		}
	}
	return names
}

// bindableStrings returns the strings on an object that carry slot references.
func bindableStrings(o Object) []string {
	switch {
	case o.Text != nil:
		return []string{o.Text.Content}
	case o.Barcode != nil:
		return []string{o.Barcode.Data}
	case o.QR != nil:
		return qrStrings(*o.QR)
	}
	return nil
}

// qrStrings returns every field of a QR code that can carry a slot.
func qrStrings(q QRProps) []string {
	strings := []string{q.Data}
	if q.Email != nil {
		strings = append(strings, q.Email.To, q.Email.Subject, q.Email.Body)
	}
	if q.SMS != nil {
		strings = append(strings, q.SMS.Number, q.SMS.Body)
	}
	if q.WiFi != nil {
		strings = append(strings, q.WiFi.SSID, q.WiFi.Password)
	}
	if q.Geo != nil {
		strings = append(strings, q.Geo.Latitude, q.Geo.Longitude)
	}
	if q.Card != nil {
		strings = append(strings, q.Card.Name, q.Card.Organisation, q.Card.Title,
			q.Card.Phone, q.Card.Email, q.Card.URL)
	}
	return strings
}

// bindObject returns a copy of an object with its slots substituted. The
// payload is copied too, so the template's own props are never written to.
func bindObject(o Object, values map[string]string) Object {
	switch {
	case o.Text != nil:
		text := *o.Text
		text.Content = substitute(text.Content, values)
		o.Text = &text
	case o.Barcode != nil:
		barcode := *o.Barcode
		barcode.Data = substitute(barcode.Data, values)
		o.Barcode = &barcode
	case o.QR != nil:
		o.QR = bindQR(*o.QR, values)
	}
	return o
}

// bindQR substitutes slots in every QR field, copying the nested content so a
// template's own values are never written to.
func bindQR(q QRProps, values map[string]string) *QRProps {
	q.Data = substitute(q.Data, values)

	if q.Email != nil {
		email := *q.Email
		email.To = substitute(email.To, values)
		email.Subject = substitute(email.Subject, values)
		email.Body = substitute(email.Body, values)
		q.Email = &email
	}
	if q.SMS != nil {
		sms := *q.SMS
		sms.Number = substitute(sms.Number, values)
		sms.Body = substitute(sms.Body, values)
		q.SMS = &sms
	}
	if q.WiFi != nil {
		wifi := *q.WiFi
		wifi.SSID = substitute(wifi.SSID, values)
		wifi.Password = substitute(wifi.Password, values)
		q.WiFi = &wifi
	}
	if q.Geo != nil {
		geo := *q.Geo
		geo.Latitude = substitute(geo.Latitude, values)
		geo.Longitude = substitute(geo.Longitude, values)
		q.Geo = &geo
	}
	if q.Card != nil {
		card := *q.Card
		card.Name = substitute(card.Name, values)
		card.Organisation = substitute(card.Organisation, values)
		card.Title = substitute(card.Title, values)
		card.Phone = substitute(card.Phone, values)
		card.Email = substitute(card.Email, values)
		card.URL = substitute(card.URL, values)
		q.Card = &card
	}
	return &q
}

// substitute replaces every slot reference with its value.
func substitute(s string, values map[string]string) string {
	if !strings.Contains(s, "{{") {
		return s
	}

	return slotPattern.ReplaceAllStringFunc(s, func(match string) string {
		name := slotPattern.FindStringSubmatch(match)[1]
		return values[name]
	})
}
