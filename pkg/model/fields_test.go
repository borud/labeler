package model_test

import (
	"testing"
	"time"

	"github.com/borud/labeler/pkg/model"
)

// A fixed instant, so every expectation below is a constant rather than
// something recomputed from the same code it is checking.
var noon = time.Date(2026, time.September, 6, 14, 32, 9, 250e6, time.UTC)

func TestStrftime(t *testing.T) {
	tests := []struct {
		format string
		want   string
	}{
		{"%Y-%m-%d", "2026-09-06"},
		{"%d %b %Y", "06 Sep 2026"},
		{"%A %e %B %y", "Sunday 6 September 26"},
		{"%H:%M:%S", "14:32:09"},
		{"%I:%M %p", "02:32 PM"},
		{"%I:%M %P", "02:32 pm"},
		{"%j", "249"},
		{"%N", "250"},
		{"100%% sure", "100% sure"},
		{"", "2026-09-06"},

		// An unknown token survives instead of vanishing. A typo that removes
		// text from a printed label is far harder to notice than one that
		// leaves the mistake sitting there in the preview.
		{"%Q", "%Q"},

		// A trailing percent is not the start of anything.
		{"50%", "50%"},
	}

	for _, tt := range tests {
		if got := model.Strftime(tt.format, noon); got != tt.want {
			t.Errorf("Strftime(%q) = %q, want %q", tt.format, got, tt.want)
		}
	}
}

func TestDateFieldsResolveAgainstTheClock(t *testing.T) {
	label := fieldLabel(
		model.ParamDef{Name: "made", Kind: model.ParamDate, Format: "%Y-%m-%d"},
		model.ParamDef{Name: "expires", Kind: model.ParamDate, Format: "%Y-%m-%d", OffsetDays: 365},
	)

	bound := label.BindAt(noon, nil)

	if got := fieldBoundText(bound, 0); got != "2026-09-06" {
		t.Errorf("made = %q, want today", got)
	}
	if got := fieldBoundText(bound, 1); got != "2027-09-06" {
		t.Errorf("expires = %q, want a year on", got)
	}
}

// A date is not the operator's to type. "Today" is what makes a production date
// a production date; a supplied value would quietly turn it into a number
// somebody wrote down.
func TestASuppliedValueCannotOverrideADate(t *testing.T) {
	label := fieldLabel(model.ParamDef{Name: "made", Kind: model.ParamDate, Format: "%Y-%m-%d"})

	bound := label.BindAt(noon, map[string]string{"made": "1999-01-01"})

	if got := fieldBoundText(bound, 0); got != "2026-09-06" {
		t.Errorf("made = %q, want the clock to win", got)
	}
}

func TestNumberFormatting(t *testing.T) {
	tests := []struct {
		name     string
		digits   int
		decimals int
		value    string
		want     string
	}{
		{"pads to width", 6, 0, "42", "000042"},
		{"leaves a wider number alone", 3, 0, "123456", "123456"},
		{"rounds to the requested places", 0, 2, "3.14159", "3.14"},
		{"adds the places asked for", 0, 2, "7", "7.00"},

		// The padding is the width of the number, not the width of the string:
		// the decimals do not eat into the digits.
		{"pads the integer part only", 6, 2, "42.5", "000042.50"},
		{"keeps the sign outside the padding", 4, 0, "-7", "-0007"},

		// Something unparseable prints as itself. A silent zero is
		// indistinguishable from a real reading of zero.
		{"passes text through", 4, 0, "N/A", "N/A"},
		{"leaves an empty value empty", 4, 0, "", ""},
	}

	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			label := fieldLabel(model.ParamDef{
				Name: "n", Kind: model.ParamNumber, Digits: tt.digits, Decimals: tt.decimals,
			})

			bound := label.BindAt(noon, map[string]string{"n": tt.value})

			if got := fieldBoundText(bound, 0); got != tt.want {
				t.Errorf("got %q, want %q", got, tt.want)
			}
		})
	}
}

func TestNumberFallsBackToItsDefault(t *testing.T) {
	label := fieldLabel(model.ParamDef{Name: "n", Kind: model.ParamNumber, Digits: 4, Default: "7"})

	if got := fieldBoundText(label.BindAt(noon, nil), 0); got != "0007" {
		t.Errorf("got %q, want the default formatted", got)
	}
}

// Every label saved before field types existed has params with no kind, and
// they have to keep behaving exactly as they did.
func TestAnUntypedFieldIsStillText(t *testing.T) {
	label := fieldLabel(model.ParamDef{Name: "sku", Default: "unset"})

	if got := fieldBoundText(label.BindAt(noon, map[string]string{"sku": "AB-1"}), 0); got != "AB-1" {
		t.Errorf("got %q, want the supplied value", got)
	}
	if got := fieldBoundText(label.BindAt(noon, nil), 0); got != "unset" {
		t.Errorf("got %q, want the default", got)
	}
}

// Typing {{sku}} and printing it has to work before anyone declares it.
func TestAnUndeclaredSlotTakesTheSuppliedValue(t *testing.T) {
	label := model.Label{
		DPI: model.DefaultDPI, WidthDots: 100, HeightDots: 100,
		Objects: model.Objects{fieldTextObject("{{sku}}")},
	}

	if got := fieldBoundText(label.BindAt(noon, map[string]string{"sku": "AB-1"}), 0); got != "AB-1" {
		t.Errorf("got %q, want the supplied value", got)
	}
}

// fieldLabel builds a label with one text object per parameter, each
// containing only that parameter's slot, so the bound text is the resolved
// value and nothing else.
func fieldLabel(params ...model.ParamDef) model.Label {
	label := model.Label{DPI: model.DefaultDPI, WidthDots: 400, HeightDots: 200}
	for _, p := range params {
		label.Params = append(label.Params, p)
		label.Objects = append(label.Objects, fieldTextObject("{{"+p.Name+"}}"))
	}
	return label
}

func fieldTextObject(content string) model.Object {
	return model.Object{
		ID: content, X: 0, Y: 0, W: 200, H: 40,
		Text: &model.TextProps{Content: content, Font: "sans", SizePt: 10},
	}
}

func fieldBoundText(label model.Label, index int) string {
	return label.Objects[index].Text.Content
}
