package model_test

import (
	"encoding/json"
	"testing"
	"time"

	"github.com/borud/labeler/pkg/model"
)

func TestUnixTimeRoundTrip(t *testing.T) {
	// A time with sub-millisecond precision must survive Value/Scan with the
	// millisecond part intact and the nanosecond part discarded.
	orig := model.UnixTime(time.Date(2026, 9, 5, 12, 34, 56, 789_123_456, time.UTC))

	v, err := orig.Value()
	if err != nil {
		t.Fatalf("Value: %v", err)
	}

	ms, ok := v.(int64)
	if !ok {
		t.Fatalf("Value returned %T, want int64", v)
	}
	if want := int64(1788611696789); ms != want {
		t.Errorf("Value = %d, want %d", ms, want)
	}

	var got model.UnixTime
	if err := got.Scan(ms); err != nil {
		t.Fatalf("Scan: %v", err)
	}
	if !got.Time().Equal(orig.Time().Truncate(time.Millisecond)) {
		t.Errorf("round trip: got %v, want %v", got.Time(), orig.Time().Truncate(time.Millisecond))
	}
}

func TestUnixTimeScanNil(t *testing.T) {
	var got model.UnixTime
	if err := got.Scan(nil); err != nil {
		t.Fatalf("Scan(nil): %v", err)
	}
	if !got.Time().IsZero() {
		t.Errorf("Scan(nil) = %v, want zero time", got.Time())
	}
}

func TestUnixTimeScanRejectsWrongType(t *testing.T) {
	var got model.UnixTime
	if err := got.Scan("not a timestamp"); err == nil {
		t.Error("Scan(string) succeeded, want error")
	}
}

func TestNowIsMillisecondTruncated(t *testing.T) {
	if ns := model.Now().Time().Nanosecond() % int(time.Millisecond); ns != 0 {
		t.Errorf("Now has sub-millisecond precision: %d ns remainder", ns)
	}
}

func TestRotationValid(t *testing.T) {
	for _, r := range []model.Rotation{0, 1, 45, 90, 180, 271, 359} {
		if !r.Valid() {
			t.Errorf("Rotation(%d).Valid() = false, want true", r)
		}
	}
	for _, r := range []model.Rotation{-90, -1, 360, 450} {
		if r.Valid() {
			t.Errorf("Rotation(%d).Valid() = true, want false", r)
		}
	}
}

func TestRotationSwaps(t *testing.T) {
	if !model.Rotate90.Swaps() || !model.Rotate270.Swaps() {
		t.Error("90 and 270 must swap width and height")
	}
	if model.Rotate0.Swaps() || model.Rotate180.Swaps() {
		t.Error("0 and 180 must not swap width and height")
	}
}

func TestUnitConversion(t *testing.T) {
	tests := []struct {
		mm   float64
		dots int
	}{
		{0, 0},
		{1, 8},
		{50, 400}, // the measured 50 mm label is exactly 400 dots
		{40, 320}, // and 40 mm is exactly 320
		{2.9, 23}, // truncates toward zero, matching the firmware
	}
	for _, tt := range tests {
		if got := model.MMToDotsAt(tt.mm, model.DefaultDPI); got != tt.dots {
			t.Errorf("MMToDotsAt(%v, 203) = %d, want %d", tt.mm, got, tt.dots)
		}
	}

	// 12 pt at 203 dpi is 33 dots. This is the conversion TSPL font "0" uses.
	if got := model.PointsToDotsAt(12, model.DefaultDPI); got != 33 {
		t.Errorf("PointsToDotsAt(12, 203) = %d, want 33", got)
	}
}

func TestDotsPerMMUsesFirmwareNumbers(t *testing.T) {
	// The firmware uses 8 dots/mm at 203 dpi, not the arithmetic 203/25.4 =
	// 7.992. A 50 mm label measures exactly 400 dots, which 7.992 would miss.
	if got := model.DotsPerMMAt(203); got != 8 {
		t.Errorf("DotsPerMMAt(203) = %v, want 8", got)
	}
	if got := model.DotsPerMMAt(300); got != 11.8 {
		t.Errorf("DotsPerMMAt(300) = %v, want 11.8", got)
	}
	// Anything else falls back to the arithmetic conversion.
	if got := model.DotsPerMMAt(600); got != 600/25.4 {
		t.Errorf("DotsPerMMAt(600) = %v, want %v", got, 600/25.4)
	}
}

func TestMMDotsRoundTrip(t *testing.T) {
	// Only sizes that land on a whole dot survive the trip unchanged. At 8
	// dots/mm that is any multiple of 0.125 mm.
	for _, mm := range []float64{10, 25.5, 50, 101.625} {
		dots := model.MMToDotsAt(mm, model.DefaultDPI)
		if got := model.DotsToMMAt(dots, model.DefaultDPI); got != mm {
			t.Errorf("%g mm -> %d dots -> %g mm", mm, dots, got)
		}
	}
}

func TestMMToDotsTruncates(t *testing.T) {
	// A size between two dots loses the remainder rather than rounding up. The
	// printer firmware does the same, and matching it keeps the preview honest:
	// 101.6 mm (4 inches) is 812.8 dots and prints as 812.
	if got := model.MMToDotsAt(101.6, model.DefaultDPI); got != 812 {
		t.Errorf("MMToDotsAt(101.6, 203) = %d, want 812", got)
	}
}

// textObject returns a minimal valid text object.
func textObject() model.Object {
	return model.Object{
		ID:       "obj-1",
		Kind:     model.KindText,
		X:        10,
		Y:        10,
		W:        100,
		H:        30,
		Rotation: model.Rotate0,
		Text: &model.TextProps{
			Content: "hello",
			Font:    "sans",
			SizePt:  12,
			Align:   model.AlignLeft,
			VAlign:  model.VAlignTop,
		},
	}
}

func TestObjectValidate(t *testing.T) {
	if err := textObject().Validate(); err != nil {
		t.Fatalf("valid object rejected: %v", err)
	}
}

func TestObjectValidateRejects(t *testing.T) {
	noPayload := textObject()
	noPayload.Text = nil

	twoPayloads := textObject()
	twoPayloads.Rect = &model.RectProps{Thickness: 2}

	mismatched := textObject()
	mismatched.Kind = model.KindRect

	noID := textObject()
	noID.ID = ""

	badRotation := textObject()
	badRotation.Rotation = 360

	negativeSize := textObject()
	negativeSize.W = -1

	tests := []struct {
		name string
		obj  model.Object
	}{
		{"no payload", noPayload},
		{"two payloads", twoPayloads},
		{"kind does not match payload", mismatched},
		{"no id", noID},
		{"unsupported rotation", badRotation},
		{"negative size", negativeSize},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			if err := tt.obj.Validate(); err == nil {
				t.Error("Validate succeeded, want error")
			}
		})
	}
}

func TestObjectsSQLRoundTrip(t *testing.T) {
	orig := model.Objects{
		textObject(),
		{
			ID:       "obj-2",
			Kind:     model.KindQR,
			X:        20,
			Y:        20,
			Rotation: model.Rotate90,
			QR: &model.QRProps{
				Data:       "https://example.com",
				ECC:        model.ECCMedium,
				ModuleDots: 4,
			},
		},
	}

	v, err := orig.Value()
	if err != nil {
		t.Fatalf("Value: %v", err)
	}

	var got model.Objects
	if err := got.Scan(v); err != nil {
		t.Fatalf("Scan: %v", err)
	}

	if len(got) != len(orig) {
		t.Fatalf("got %d objects, want %d", len(got), len(orig))
	}
	if got[0].Text == nil || got[0].Text.Content != "hello" {
		t.Errorf("text payload lost: %+v", got[0])
	}
	if got[1].QR == nil || got[1].QR.Data != "https://example.com" {
		t.Errorf("qr payload lost: %+v", got[1])
	}
	if got[1].Rotation != model.Rotate90 {
		t.Errorf("rotation = %d, want 90", got[1].Rotation)
	}
}

func TestObjectsScanNilYieldsEmptyNotNil(t *testing.T) {
	// A nil slice marshals to JSON null, which surprises API consumers that
	// expect an array. Empty must stay empty through both directions.
	var got model.Objects
	if err := got.Scan(nil); err != nil {
		t.Fatalf("Scan(nil): %v", err)
	}
	if got == nil {
		t.Fatal("Scan(nil) produced a nil slice")
	}

	b, err := json.Marshal(got)
	if err != nil {
		t.Fatalf("Marshal: %v", err)
	}
	if string(b) != "[]" {
		t.Errorf("empty Objects marshals to %s, want []", b)
	}
}

func TestObjectsValueOfNilIsEmptyArray(t *testing.T) {
	var nilObjects model.Objects
	v, err := nilObjects.Value()
	if err != nil {
		t.Fatalf("Value: %v", err)
	}
	if v != "[]" {
		t.Errorf("nil Objects.Value() = %v, want []", v)
	}
}

func TestLabelValidate(t *testing.T) {
	label := model.Label{
		ID:         "lbl-1",
		Name:       "test",
		DPI:        model.DefaultDPI,
		WidthDots:  400,
		HeightDots: 320,
		Objects:    model.Objects{textObject()},
	}
	if err := label.Validate(); err != nil {
		t.Fatalf("valid label rejected: %v", err)
	}
}

func TestLabelValidateRejectsDuplicateObjectIDs(t *testing.T) {
	label := model.Label{
		ID:         "lbl-1",
		DPI:        model.DefaultDPI,
		WidthDots:  400,
		HeightDots: 320,
		Objects:    model.Objects{textObject(), textObject()},
	}
	if err := label.Validate(); err == nil {
		t.Error("duplicate object ids accepted, want error")
	}
}

func TestLabelValidateRejectsZeroSize(t *testing.T) {
	label := model.Label{ID: "lbl-1", DPI: model.DefaultDPI, WidthDots: 0, HeightDots: 320}
	if err := label.Validate(); err == nil {
		t.Error("zero width accepted, want error")
	}
}

func TestParamDefsSQLRoundTrip(t *testing.T) {
	orig := model.ParamDefs{
		{Name: "sku", Label: "SKU", Default: "0000"},
		{Name: "qty"},
	}

	v, err := orig.Value()
	if err != nil {
		t.Fatalf("Value: %v", err)
	}

	var got model.ParamDefs
	if err := got.Scan(v); err != nil {
		t.Fatalf("Scan: %v", err)
	}
	if len(got) != 2 || got[0].Name != "sku" || got[1].Name != "qty" {
		t.Errorf("round trip lost data: %+v", got)
	}
}

func testMedia() model.Media {
	return model.Media{
		ID:       "media-1",
		Name:     "50x40 gap",
		WidthMM:  50,
		HeightMM: 40,
		GapMM:    3,
		Kind:     model.MediaGap,
	}
}

func TestMediaValidate(t *testing.T) {
	m := testMedia()
	if err := m.Validate(); err != nil {
		t.Fatalf("valid media rejected: %v", err)
	}

	tests := []struct {
		name  string
		patch func(*model.Media)
	}{
		{"unknown kind", func(m *model.Media) { m.Kind = "sprocket" }},
		{"zero width", func(m *model.Media) { m.WidthMM = 0 }},
		{"negative gap", func(m *model.Media) { m.GapMM = -1 }},
		{"no id", func(m *model.Media) { m.ID = "" }},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			bad := m
			tt.patch(&bad)
			if err := bad.Validate(); err == nil {
				t.Error("Validate succeeded, want error")
			}
		})
	}
}

func TestMediaDots(t *testing.T) {
	m := testMedia()
	if got := m.WidthDots(model.DefaultDPI); got != 400 {
		t.Errorf("WidthDots = %d, want 400", got)
	}
	if got := m.HeightDots(model.DefaultDPI); got != 320 {
		t.Errorf("HeightDots = %d, want 320", got)
	}
	if got := m.GapDots(model.DefaultDPI); got != 24 {
		t.Errorf("GapDots = %d, want 24", got)
	}
}

func TestNewLabelForSizesToMedia(t *testing.T) {
	l := model.NewLabelFor("lbl-1", "test", testMedia(), model.DefaultDPI)

	if err := l.Validate(); err != nil {
		t.Fatalf("new label invalid: %v", err)
	}
	if l.WidthDots != 400 || l.HeightDots != 320 {
		t.Errorf("size = %dx%d dots, want 400x320", l.WidthDots, l.HeightDots)
	}
	if l.WidthMM() != 50 || l.HeightMM() != 40 {
		t.Errorf("size = %gx%g mm, want 50x40", l.WidthMM(), l.HeightMM())
	}
	if l.Objects == nil || l.Params == nil {
		t.Error("new label has nil slices; they must serialize as [] not null")
	}
}

func TestPrinterValidate(t *testing.T) {
	p := model.Printer{
		ID:        "prn-1",
		Name:      "XP-420B",
		Transport: "file:///dev/usb/lp0",
		DPI:       model.DefaultDPI,
		Density:   8,
		Speed:     4,
	}
	if err := p.Validate(); err != nil {
		t.Fatalf("valid printer rejected: %v", err)
	}

	// What discovery reports for a printer found through a Linux device.
	devicePath := p
	devicePath.Transport = "/dev/usb/lp1"
	if err := devicePath.Validate(); err != nil {
		t.Errorf("device path rejected: %v", err)
	}

	tests := []struct {
		name  string
		patch func(*model.Printer)
	}{
		{"no transport scheme", func(p *model.Printer) { p.Transport = "printer.local" }},
		{"density out of range", func(p *model.Printer) { p.Density = 16 }},
		{"zero dpi", func(p *model.Printer) { p.DPI = 0 }},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			bad := p
			tt.patch(&bad)
			if err := bad.Validate(); err == nil {
				t.Error("Validate succeeded, want error")
			}
		})
	}
}

func TestPrinterOffsetIsBounded(t *testing.T) {
	p := model.Printer{ID: "p", Transport: "null://", DPI: 203, OffsetXMM: -2.5}
	if err := p.Validate(); err != nil {
		t.Errorf("a few millimetres should be accepted: %v", err)
	}

	p.OffsetXMM = 25
	if err := p.Validate(); err == nil {
		t.Error("an offset of 25 mm was accepted")
	}
}
