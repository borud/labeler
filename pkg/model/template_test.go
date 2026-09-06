package model_test

import (
	"slices"
	"strings"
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

// Every field a slot can be written into must actually be substituted.
//
// The two lists are maintained by hand and in different functions: one says
// where to look for slots, the other says where to replace them. A field added
// to the first and forgotten in the second offers the user a variable that
// silently never resolves, and the only symptom is a label that prints
// "{{sku}}". This walks every QR field, puts a distinct slot in it, and insists
// none of them survive binding.
func TestEveryQRFieldThatAcceptsASlotAlsoBindsIt(t *testing.T) {
	fields := map[string]func(*model.QRProps, string){
		"data": func(q *model.QRProps, v string) { q.Kind, q.Data = model.QRURL, v },
		"email.to": func(q *model.QRProps, v string) {
			q.Kind, q.Email = model.QREmail, &model.QREmailContent{To: v}
		},
		"email.subject": func(q *model.QRProps, v string) {
			q.Kind, q.Email = model.QREmail, &model.QREmailContent{To: "a@b.c", Subject: v}
		},
		"email.body": func(q *model.QRProps, v string) {
			q.Kind, q.Email = model.QREmail, &model.QREmailContent{To: "a@b.c", Body: v}
		},
		"sms.number": func(q *model.QRProps, v string) {
			q.Kind, q.SMS = model.QRSMS, &model.QRSMSContent{Number: v}
		},
		"sms.body": func(q *model.QRProps, v string) {
			q.Kind, q.SMS = model.QRSMS, &model.QRSMSContent{Number: "1", Body: v}
		},
		"wifi.ssid": func(q *model.QRProps, v string) {
			q.Kind, q.WiFi = model.QRWiFi, &model.QRWiFiContent{SSID: v}
		},
		"wifi.password": func(q *model.QRProps, v string) {
			q.Kind, q.WiFi = model.QRWiFi, &model.QRWiFiContent{SSID: "net", Password: v}
		},
		"geo.latitude": func(q *model.QRProps, v string) {
			q.Kind, q.Geo = model.QRGeo, &model.QRGeoContent{Latitude: v, Longitude: "10"}
		},
		"geo.longitude": func(q *model.QRProps, v string) {
			q.Kind, q.Geo = model.QRGeo, &model.QRGeoContent{Latitude: "63", Longitude: v}
		},
		"card.name": func(q *model.QRProps, v string) {
			q.Kind, q.Card = model.QRCard, &model.QRCardContent{Name: v}
		},
		"card.organisation": func(q *model.QRProps, v string) {
			q.Kind, q.Card = model.QRCard, &model.QRCardContent{Organisation: v}
		},
		"card.title": func(q *model.QRProps, v string) {
			q.Kind, q.Card = model.QRCard, &model.QRCardContent{Title: v}
		},
		"card.phone": func(q *model.QRProps, v string) {
			q.Kind, q.Card = model.QRCard, &model.QRCardContent{Phone: v}
		},
		"card.email": func(q *model.QRProps, v string) {
			q.Kind, q.Card = model.QRCard, &model.QRCardContent{Email: v}
		},
		"card.url": func(q *model.QRProps, v string) {
			q.Kind, q.Card = model.QRCard, &model.QRCardContent{URL: v}
		},
	}

	for name, set := range fields {
		t.Run(name, func(t *testing.T) {
			props := model.QRProps{ECC: model.ECCMedium, ModuleDots: 3}
			set(&props, "{{filled}}")

			label := model.Label{
				ID: "l", Name: "t", MediaID: "m",
				DPI: model.DefaultDPI, WidthDots: 200, HeightDots: 200,
				Objects: model.Objects{{ID: "q", Kind: model.KindQR, W: 100, H: 100, QR: &props}},
			}

			// The field has to be one the slot scanner looks at, or the user
			// never gets offered it in the first place.
			if slots := label.Slots(); len(slots) != 1 || slots[0] != "filled" {
				t.Fatalf("Slots() = %v, want the slot in %s to be found", slots, name)
			}

			bound := label.Bind(map[string]string{"filled": "REPLACED"})
			payload := bound.Objects[0].QR.Payload()

			if strings.Contains(payload, "{{") {
				t.Errorf("%s: slot survived binding; payload is %q", name, payload)
			}
			if !strings.Contains(payload, "REPLACED") {
				t.Errorf("%s: value did not reach the payload; got %q", name, payload)
			}
		})
	}
}

// The same invariant for the other two kinds that carry slots.
func TestTextAndBarcodeBindTheirSlots(t *testing.T) {
	label := model.Label{
		ID: "l", Name: "t", MediaID: "m",
		DPI: model.DefaultDPI, WidthDots: 400, HeightDots: 200,
		Objects: model.Objects{
			{ID: "t", Kind: model.KindText, W: 200, H: 40,
				Text: &model.TextProps{Content: "{{filled}}", Font: "sans", SizePt: 10}},
			{ID: "b", Kind: model.KindBarcode, W: 200, H: 40,
				Barcode: &model.BarcodeProps{Symbology: model.Code128, Data: "{{filled}}", ModuleDots: 2}},
		},
	}

	bound := label.Bind(map[string]string{"filled": "REPLACED"})

	if got := bound.Objects[0].Text.Content; got != "REPLACED" {
		t.Errorf("text = %q", got)
	}
	if got := bound.Objects[1].Barcode.Data; got != "REPLACED" {
		t.Errorf("barcode = %q", got)
	}
}
