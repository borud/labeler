package model_test

import (
	"slices"
	"testing"

	"github.com/borud/labeler/pkg/model"
)

func templateLabel() model.Label {
	return model.Label{
		ID:         "tpl",
		DPI:        model.DefaultDPI,
		WidthDots:  400,
		HeightDots: 320,
		IsTemplate: true,
		Params: model.ParamDefs{
			{Name: "sku", Default: "UNKNOWN"},
			{Name: "qty"},
		},
		Objects: model.Objects{
			{
				ID: "title", Kind: model.KindText, W: 100, H: 20,
				Text: &model.TextProps{Content: "Part {{sku}} x{{qty}}"},
			},
			{
				ID: "code", Kind: model.KindBarcode, W: 100, H: 40,
				Barcode: &model.BarcodeProps{Symbology: model.Code128, Data: "{{sku}}", ModuleDots: 2},
			},
			{
				ID: "link", Kind: model.KindQR, W: 40, H: 40,
				QR: &model.QRProps{Data: "https://example.com/{{sku}}", ModuleDots: 3},
			},
		},
	}
}

func TestSlotsFindsEveryReference(t *testing.T) {
	got := templateLabel().Slots()

	if want := []string{"qty", "sku"}; !slices.Equal(got, want) {
		t.Errorf("Slots() = %v, want %v", got, want)
	}
}

func TestSlotsReadsObjectsNotDeclarations(t *testing.T) {
	// The user interface needs to offer a field the moment a slot is typed,
	// and to point out one that nothing supplies. So slots come from the
	// content, not from ParamDefs.
	label := templateLabel()
	label.Params = model.ParamDefs{}

	if got := label.Slots(); len(got) != 2 {
		t.Errorf("Slots() = %v, want both slots even with no declarations", got)
	}
}

func TestBindSubstitutesEveryPayload(t *testing.T) {
	bound := templateLabel().Bind(map[string]string{"sku": "ABC123", "qty": "7"})

	if got := bound.Objects[0].Text.Content; got != "Part ABC123 x7" {
		t.Errorf("text = %q", got)
	}
	if got := bound.Objects[1].Barcode.Data; got != "ABC123" {
		t.Errorf("barcode = %q", got)
	}
	if got := bound.Objects[2].QR.Data; got != "https://example.com/ABC123" {
		t.Errorf("qr = %q", got)
	}
}

func TestBindDoesNotMutateTheTemplate(t *testing.T) {
	// The template has to survive to be bound again with the next set of
	// values, so binding must copy the payloads rather than write through the
	// shared pointers.
	label := templateLabel()
	original := label.Objects[0].Text.Content

	first := label.Bind(map[string]string{"sku": "AAA", "qty": "1"})
	second := label.Bind(map[string]string{"sku": "BBB", "qty": "2"})

	if label.Objects[0].Text.Content != original {
		t.Errorf("template was mutated: %q", label.Objects[0].Text.Content)
	}
	if first.Objects[0].Text.Content == second.Objects[0].Text.Content {
		t.Error("two bindings produced the same text, so they share state")
	}
}

func TestBindFallsBackToDefaults(t *testing.T) {
	bound := templateLabel().Bind(map[string]string{"qty": "3"})

	if got := bound.Objects[0].Text.Content; got != "Part UNKNOWN x3" {
		t.Errorf("text = %q, want the declared default for sku", got)
	}
}

func TestBindLeavesUnsuppliedSlotsEmpty(t *testing.T) {
	// Printing a label with one field blank is more useful than refusing to
	// print at all.
	bound := templateLabel().Bind(nil)

	if got := bound.Objects[0].Text.Content; got != "Part UNKNOWN x" {
		t.Errorf("text = %q", got)
	}
}

func TestBindToleratesWhitespaceInSlots(t *testing.T) {
	label := templateLabel()
	label.Objects[0].Text = &model.TextProps{Content: "{{ sku }}"}

	if got := label.Bind(map[string]string{"sku": "X"}).Objects[0].Text.Content; got != "X" {
		t.Errorf("text = %q, want X", got)
	}
}

func TestBindLeavesOrdinaryBracesAlone(t *testing.T) {
	// A QR payload is often JSON. Braces in it must survive untouched.
	const payload = `{"id": 1, "name": "widget"}`

	label := templateLabel()
	label.Objects[2].QR = &model.QRProps{Data: payload, ModuleDots: 3}

	if got := label.Bind(map[string]string{"sku": "X"}).Objects[2].QR.Data; got != payload {
		t.Errorf("qr = %q, want it unchanged", got)
	}
}

func TestBindLeavesNonTemplateLabelsAlone(t *testing.T) {
	label := model.Label{
		ID: "plain", DPI: model.DefaultDPI, WidthDots: 100, HeightDots: 100,
		Objects: model.Objects{{
			ID: "t", Kind: model.KindText, W: 50, H: 20,
			Text: &model.TextProps{Content: "no slots here"},
		}},
	}

	if got := label.Bind(map[string]string{"sku": "X"}).Objects[0].Text.Content; got != "no slots here" {
		t.Errorf("text = %q, want it unchanged", got)
	}
}

func TestBoundLabelStillValidates(t *testing.T) {
	bound := templateLabel().Bind(map[string]string{"sku": "ABC", "qty": "1"})

	if err := bound.Validate(); err != nil {
		t.Errorf("bound label is invalid: %v", err)
	}
}
