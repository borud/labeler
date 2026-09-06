package model_test

import (
	"strings"
	"testing"

	"github.com/borud/labeler/pkg/model"
)

func TestQRPayloadByKind(t *testing.T) {
	tests := []struct {
		name  string
		props model.QRProps
		want  string
	}{
		{
			"plain text",
			model.QRProps{Kind: model.QRText, Data: "hello world"},
			"hello world",
		},
		{
			// A code that scans to "example.com" leaves the phone showing
			// text; with a scheme it offers to open the page.
			"bare host gains a scheme",
			model.QRProps{Kind: model.QRURL, Data: "example.com/a"},
			"https://example.com/a",
		},
		{
			"an existing scheme is left alone",
			model.QRProps{Kind: model.QRURL, Data: "http://example.com"},
			"http://example.com",
		},
		{
			"phone",
			model.QRProps{Kind: model.QRPhone, Data: "+4712345678"},
			"tel:+4712345678",
		},
		{
			"phone already prefixed",
			model.QRProps{Kind: model.QRPhone, Data: "tel:+4712345678"},
			"tel:+4712345678",
		},
		{
			"email address only",
			model.QRProps{Kind: model.QREmail, Email: &model.QREmailContent{To: "a@example.com"}},
			"mailto:a@example.com",
		},
		{
			"sms without a body",
			model.QRProps{Kind: model.QRSMS, SMS: &model.QRSMSContent{Number: "+4712345678"}},
			"SMSTO:+4712345678",
		},
		{
			"sms with a body",
			model.QRProps{Kind: model.QRSMS, SMS: &model.QRSMSContent{Number: "+47123", Body: "hei"}},
			"SMSTO:+47123:hei",
		},
		{
			"wifi",
			model.QRProps{Kind: model.QRWiFi, WiFi: &model.QRWiFiContent{SSID: "norbit", Password: "secret", Security: "WPA"}},
			"WIFI:T:WPA;S:norbit;P:secret;;",
		},
		{
			// An empty password means an open network, whatever the security
			// field says, or the phone prompts for a password that does not
			// exist.
			"wifi with no password is open",
			model.QRProps{Kind: model.QRWiFi, WiFi: &model.QRWiFiContent{SSID: "guest", Security: "WPA"}},
			"WIFI:T:nopass;S:guest;;",
		},
		{
			"wifi hidden",
			model.QRProps{Kind: model.QRWiFi, WiFi: &model.QRWiFiContent{SSID: "s", Password: "p", Hidden: true}},
			"WIFI:T:WPA;S:s;P:p;H:true;;",
		},
		{
			"location",
			model.QRProps{Kind: model.QRGeo, Geo: &model.QRGeoContent{Latitude: "63.43", Longitude: "10.39"}},
			"geo:63.43,10.39",
		},
		{
			// An unset kind is a label written before the other kinds existed
			// and must encode exactly what it always did.
			"unset kind is plain text",
			model.QRProps{Data: "legacy"},
			"legacy",
		},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			if got := tt.props.Payload(); got != tt.want {
				t.Errorf("Payload() = %q, want %q", got, tt.want)
			}
		})
	}
}

func TestWiFiPayloadEscapesDelimiters(t *testing.T) {
	// A semicolon in the SSID would otherwise end the field and silently
	// truncate everything after it.
	props := model.QRProps{
		Kind: model.QRWiFi,
		WiFi: &model.QRWiFiContent{SSID: "a;b", Password: `p:c\d`, Security: "WPA"},
	}

	got := props.Payload()
	if !strings.Contains(got, `S:a\;b;`) {
		t.Errorf("SSID delimiter not escaped: %q", got)
	}
	if !strings.Contains(got, `P:p\:c\\d;`) {
		t.Errorf("password delimiters not escaped: %q", got)
	}
}

func TestCardPayload(t *testing.T) {
	props := model.QRProps{
		Kind: model.QRCard,
		Card: &model.QRCardContent{Name: "Ada Lovelace", Organisation: "Norbit", Email: "ada@example.com"},
	}

	got := props.Payload()
	for _, want := range []string{"BEGIN:VCARD", "VERSION:3.0", "FN:Ada Lovelace", "ORG:Norbit", "EMAIL:ada@example.com", "END:VCARD"} {
		if !strings.Contains(got, want) {
			t.Errorf("vcard missing %q:\n%s", want, got)
		}
	}
	// Fields that were left blank must not appear as empty lines.
	if strings.Contains(got, "TITLE:") || strings.Contains(got, "TEL:") {
		t.Errorf("vcard includes empty fields:\n%s", got)
	}
}

func TestQRPayloadIsEmptyWhenContentIsMissing(t *testing.T) {
	// Selecting a kind and filling nothing in must not produce a code that
	// scans to a bare "mailto:" or an empty Wi-Fi record.
	for _, kind := range []model.QRContentKind{model.QREmail, model.QRSMS, model.QRWiFi, model.QRGeo, model.QRCard} {
		t.Run(string(kind), func(t *testing.T) {
			if got := (model.QRProps{Kind: kind}).Payload(); got != "" {
				t.Errorf("Payload() = %q, want empty", got)
			}
		})
	}
}

func TestQRContentKindsAllHaveLabels(t *testing.T) {
	for _, kind := range model.QRContentKinds {
		if kind.Label() == "" {
			t.Errorf("kind %q has no label", kind)
		}
	}
}

func TestTemplateSlotsReachQRContentFields(t *testing.T) {
	// A Wi-Fi password or a contact's name is exactly the sort of thing a
	// template exists to fill in, so binding has to reach inside the content.
	label := model.Label{
		ID: "l", DPI: model.DefaultDPI, WidthDots: 100, HeightDots: 100,
		Objects: model.Objects{{
			ID: "q", Kind: model.KindQR, W: 40, H: 40,
			QR: &model.QRProps{
				Kind: model.QRWiFi,
				WiFi: &model.QRWiFiContent{SSID: "{{ssid}}", Password: "{{pass}}"},
			},
		}},
	}

	if got := label.Slots(); len(got) != 2 || got[0] != "pass" || got[1] != "ssid" {
		t.Fatalf("Slots() = %v, want [pass ssid]", got)
	}

	bound := label.Bind(map[string]string{"ssid": "norbit", "pass": "hunter2"})
	if got := bound.Objects[0].QR.Payload(); !strings.Contains(got, "S:norbit;") || !strings.Contains(got, "P:hunter2;") {
		t.Errorf("payload = %q", got)
	}

	// And the template itself must survive being bound.
	if label.Objects[0].QR.WiFi.SSID != "{{ssid}}" {
		t.Error("binding mutated the template")
	}
}
