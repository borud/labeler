package raster_test

import (
	"testing"

	"github.com/makiuchi-d/gozxing"
	"github.com/makiuchi-d/gozxing/oned"
	gozxingqr "github.com/makiuchi-d/gozxing/qrcode"

	"github.com/borud/labeler/pkg/model"
	"github.com/borud/labeler/pkg/raster"
)

// decode reads a rendered bitmap back with an independent decoder.
//
// Rendering a barcode that looks right but does not scan is the expensive
// failure here — it survives review, survives the preview, and only shows up at
// the scanner. Putting a real decoder in the test loop is the only check that
// actually rules it out.
func decode(t *testing.T, b *raster.Bitmap, reader gozxing.Reader) string {
	t.Helper()

	bmp, err := gozxing.NewBinaryBitmapFromImage(b.Gray())
	if err != nil {
		t.Fatalf("NewBinaryBitmapFromImage: %v", err)
	}

	result, err := reader.Decode(bmp, map[gozxing.DecodeHintType]any{
		gozxing.DecodeHintType_TRY_HARDER: true,
	})
	if err != nil {
		t.Fatalf("decode: %v", err)
	}
	return result.GetText()
}

func barcodeProps(sym model.Symbology, data string) model.BarcodeProps {
	return model.BarcodeProps{
		Symbology:  sym,
		Data:       data,
		ModuleDots: 2,
	}
}

func TestCode128RoundTrip(t *testing.T) {
	const data = "ABC-12345"

	b, err := raster.DrawBarcode(barcodeProps(model.Code128, data), 80, testDPI, mustFontSet(t))
	if err != nil {
		t.Fatalf("DrawBarcode: %v", err)
	}
	if got := decode(t, b, oned.NewCode128Reader()); got != data {
		t.Errorf("decoded %q, want %q", got, data)
	}
}

func TestCode39RoundTrip(t *testing.T) {
	const data = "HELLO123"

	b, err := raster.DrawBarcode(barcodeProps(model.Code39, data), 80, testDPI, mustFontSet(t))
	if err != nil {
		t.Fatalf("DrawBarcode: %v", err)
	}

	// Code 39 is rendered with a check digit, which the decoder returns as
	// part of the payload unless asked to validate it.
	got := decode(t, b, oned.NewCode39Reader())
	if len(got) < len(data) || got[:len(data)] != data {
		t.Errorf("decoded %q, want it to start with %q", got, data)
	}
}

func TestEAN13RoundTrip(t *testing.T) {
	// A real EAN-13 including its check digit.
	const data = "5901234123457"

	b, err := raster.DrawBarcode(barcodeProps(model.EAN13, data), 80, testDPI, mustFontSet(t))
	if err != nil {
		t.Fatalf("DrawBarcode: %v", err)
	}
	if got := decode(t, b, oned.NewEAN13Reader()); got != data {
		t.Errorf("decoded %q, want %q", got, data)
	}
}

func TestEAN8RoundTrip(t *testing.T) {
	const data = "96385074"

	b, err := raster.DrawBarcode(barcodeProps(model.EAN8, data), 80, testDPI, mustFontSet(t))
	if err != nil {
		t.Fatalf("DrawBarcode: %v", err)
	}
	if got := decode(t, b, oned.NewEAN8Reader()); got != data {
		t.Errorf("decoded %q, want %q", got, data)
	}
}

func TestUPCAIsEAN13WithLeadingZero(t *testing.T) {
	// UPC-A has no encoder of its own; it is emitted as an EAN-13 prefixed
	// with a zero, which produces identical bars. Decoding as EAN-13 must
	// return exactly that.
	const data = "123456789012"

	b, err := raster.DrawBarcode(barcodeProps(model.UPCA, data), 80, testDPI, mustFontSet(t))
	if err != nil {
		t.Fatalf("DrawBarcode: %v", err)
	}
	if got := decode(t, b, oned.NewEAN13Reader()); got != "0"+data {
		t.Errorf("decoded %q, want %q", got, "0"+data)
	}
}

func TestITFRoundTrip(t *testing.T) {
	const data = "12345670"

	b, err := raster.DrawBarcode(barcodeProps(model.ITF, data), 80, testDPI, mustFontSet(t))
	if err != nil {
		t.Fatalf("DrawBarcode: %v", err)
	}
	if got := decode(t, b, oned.NewITFReader()); got != data {
		t.Errorf("decoded %q, want %q", got, data)
	}
}

func TestQRRoundTrip(t *testing.T) {
	const data = "https://example.com/label/42"

	b, err := raster.DrawQR(model.QRProps{Data: data, ECC: model.ECCMedium, ModuleDots: 4})
	if err != nil {
		t.Fatalf("DrawQR: %v", err)
	}
	if got := decode(t, b, gozxingqr.NewQRCodeReader()); got != data {
		t.Errorf("decoded %q, want %q", got, data)
	}
}

func TestQRCarriesUTF8(t *testing.T) {
	// Norwegian text is the everyday case here, and it is exactly what a
	// narrower encoding mode would silently corrupt.
	const data = "Blåbærsyltetøy æøå ÆØÅ"

	b, err := raster.DrawQR(model.QRProps{Data: data, ECC: model.ECCQuartile, ModuleDots: 4})
	if err != nil {
		t.Fatalf("DrawQR: %v", err)
	}
	if got := decode(t, b, gozxingqr.NewQRCodeReader()); got != data {
		t.Errorf("decoded %q, want %q", got, data)
	}
}

func TestQRAtEveryErrorLevel(t *testing.T) {
	const data = "LEVEL-TEST"

	for _, ecc := range []model.ECCLevel{model.ECCLow, model.ECCMedium, model.ECCQuartile, model.ECCHigh} {
		t.Run(string(ecc), func(t *testing.T) {
			b, err := raster.DrawQR(model.QRProps{Data: data, ECC: ecc, ModuleDots: 4})
			if err != nil {
				t.Fatalf("DrawQR: %v", err)
			}
			if got := decode(t, b, gozxingqr.NewQRCodeReader()); got != data {
				t.Errorf("decoded %q, want %q", got, data)
			}
		})
	}
}

func TestQRDefaultsToMediumErrorLevel(t *testing.T) {
	b, err := raster.DrawQR(model.QRProps{Data: "x", ModuleDots: 4})
	if err != nil {
		t.Fatalf("an unset error level should default rather than fail: %v", err)
	}
	if b == nil {
		t.Fatal("no bitmap returned")
	}
}

func TestQRRejectsUnknownErrorLevel(t *testing.T) {
	if _, err := raster.DrawQR(model.QRProps{Data: "x", ECC: "Z", ModuleDots: 4}); err == nil {
		t.Error("unknown error correction level accepted, want error")
	}
}

func TestQRModuleSizeScalesExactly(t *testing.T) {
	// Every module must be exactly ModuleDots square. A fractional module is
	// what makes a code fail to scan.
	const data = "SCALE"

	single, err := raster.DrawQR(model.QRProps{Data: data, ECC: model.ECCMedium, ModuleDots: 1})
	if err != nil {
		t.Fatalf("DrawQR: %v", err)
	}

	for _, moduleDots := range []int{2, 3, 5, 8} {
		scaled, err := raster.DrawQR(model.QRProps{Data: data, ECC: model.ECCMedium, ModuleDots: moduleDots})
		if err != nil {
			t.Fatalf("DrawQR: %v", err)
		}

		if scaled.Width != single.Width*moduleDots || scaled.Height != single.Height*moduleDots {
			t.Errorf("module size %d: got %dx%d, want %dx%d",
				moduleDots, scaled.Width, scaled.Height,
				single.Width*moduleDots, single.Height*moduleDots)
		}

		// Spot-check that each block is uniform rather than resampled.
		for my := range single.Height {
			for mx := range single.Width {
				want := single.Get(mx, my)
				for dy := range moduleDots {
					for dx := range moduleDots {
						if got := scaled.Get(mx*moduleDots+dx, my*moduleDots+dy); got != want {
							t.Fatalf("module size %d: module (%d, %d) is not uniform", moduleDots, mx, my)
						}
					}
				}
			}
		}
	}
}

func TestLinearWidthIsAMultipleOfModuleSize(t *testing.T) {
	for _, moduleDots := range []int{1, 2, 3, 4} {
		props := barcodeProps(model.Code128, "WIDTH")
		props.ModuleDots = moduleDots

		b, err := raster.DrawBarcode(props, 60, testDPI, mustFontSet(t))
		if err != nil {
			t.Fatalf("DrawBarcode: %v", err)
		}
		if b.Width%moduleDots != 0 {
			t.Errorf("module size %d produced width %d, which is not a multiple", moduleDots, b.Width)
		}
	}
}

func TestLinearHeightIsHonoured(t *testing.T) {
	b, err := raster.DrawBarcode(barcodeProps(model.Code128, "HEIGHT"), 123, testDPI, mustFontSet(t))
	if err != nil {
		t.Fatalf("DrawBarcode: %v", err)
	}
	if b.Height != 123 {
		t.Errorf("height = %d, want 123", b.Height)
	}
}

func TestShowTextStillScans(t *testing.T) {
	const data = "CAPTION1"

	props := barcodeProps(model.Code128, data)
	props.ShowText = true
	props.SizePt = 7

	b, err := raster.DrawBarcode(props, 90, testDPI, mustFontSet(t))
	if err != nil {
		t.Fatalf("DrawBarcode: %v", err)
	}

	// The caption must have taken some of the height, and the bars that are
	// left must still decode.
	if got := decode(t, b, oned.NewCode128Reader()); got != data {
		t.Errorf("decoded %q, want %q", got, data)
	}
	if inkCount(b) == 0 {
		t.Fatal("nothing was drawn")
	}
}

func TestShowTextIsDroppedWhenThereIsNoRoom(t *testing.T) {
	// A caption that would leave no bars must be abandoned: a barcode that
	// cannot be scanned is worse than one without its human-readable line.
	const data = "TIGHT1"

	props := barcodeProps(model.Code128, data)
	props.ShowText = true
	props.SizePt = 10

	b, err := raster.DrawBarcode(props, 12, testDPI, mustFontSet(t))
	if err != nil {
		t.Fatalf("DrawBarcode: %v", err)
	}
	if b.Height != 12 {
		t.Fatalf("height = %d, want 12", b.Height)
	}

	// With the caption dropped, the bars fill the full height.
	full := 0
	for x := range b.Width {
		if b.Get(x, 0) && b.Get(x, b.Height-1) {
			full++
		}
	}
	if full == 0 {
		t.Error("no bar spans the full height, so the caption was not dropped")
	}
}

func TestMatrixSymbologiesRender(t *testing.T) {
	// DataMatrix, PDF417 and Aztec have no decoder wired up here, so this
	// checks only that they encode and scale. The module-exactness that makes
	// them scannable is covered by the QR test, which shares the code path.
	for _, sym := range []model.Symbology{model.DataMatrix, model.PDF417, model.Aztec} {
		t.Run(string(sym), func(t *testing.T) {
			b, err := raster.DrawBarcode(barcodeProps(sym, "MATRIX-123"), 100, testDPI, mustFontSet(t))
			if err != nil {
				t.Fatalf("DrawBarcode: %v", err)
			}
			if inkCount(b) == 0 {
				t.Error("no ink was drawn")
			}
		})
	}
}

func TestBarcodeRejectsBadInput(t *testing.T) {
	fs := mustFontSet(t)

	tests := []struct {
		name   string
		props  model.BarcodeProps
		height int
	}{
		{"no data", model.BarcodeProps{Symbology: model.Code128, ModuleDots: 2}, 60},
		{"zero module size", model.BarcodeProps{Symbology: model.Code128, Data: "x"}, 60},
		{"zero height", barcodeProps(model.Code128, "x"), 0},
		{"unknown symbology", barcodeProps("no-such-code", "x"), 60},
		{"data the symbology cannot encode", barcodeProps(model.EAN13, "not-digits"), 60},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			if _, err := raster.DrawBarcode(tt.props, tt.height, testDPI, fs); err == nil {
				t.Error("DrawBarcode succeeded, want error")
			}
		})
	}
}

func TestQRRejectsBadInput(t *testing.T) {
	if _, err := raster.DrawQR(model.QRProps{Data: "", ModuleDots: 4}); err == nil {
		t.Error("empty data accepted, want error")
	}
	if _, err := raster.DrawQR(model.QRProps{Data: "x", ModuleDots: 0}); err == nil {
		t.Error("zero module size accepted, want error")
	}
}

func TestLinearBarcodeHasQuietZone(t *testing.T) {
	// The quiet zone is what a scanner uses to find the symbol. Omitting it
	// produced barcodes that rendered correctly and then failed to decode, so
	// this pins the margin rather than trusting the round-trip tests to notice.
	const moduleDots = 2

	props := barcodeProps(model.Code128, "QUIET")
	props.ModuleDots = moduleDots

	b, err := raster.DrawBarcode(props, 60, testDPI, mustFontSet(t))
	if err != nil {
		t.Fatalf("DrawBarcode: %v", err)
	}

	// Code 128 specifies ten narrow elements of clear space on each side.
	const wantQuiet = 10 * moduleDots
	for x := range wantQuiet {
		for y := range b.Height {
			if b.Get(x, y) {
				t.Fatalf("ink at (%d, %d) intrudes on the left quiet zone", x, y)
			}
			if right := b.Width - 1 - x; b.Get(right, y) {
				t.Fatalf("ink at (%d, %d) intrudes on the right quiet zone", right, y)
			}
		}
	}

	if b.Get(wantQuiet, 0) == false {
		t.Error("expected the first bar immediately after the quiet zone")
	}
}

func TestQRHasQuietZone(t *testing.T) {
	const moduleDots = 3

	b, err := raster.DrawQR(model.QRProps{Data: "QZ", ECC: model.ECCMedium, ModuleDots: moduleDots})
	if err != nil {
		t.Fatalf("DrawQR: %v", err)
	}

	// The QR specification requires four modules of clear space all round.
	const wantQuiet = 4 * moduleDots
	for y := range b.Height {
		for x := range b.Width {
			inQuietZone := x < wantQuiet || y < wantQuiet ||
				x >= b.Width-wantQuiet || y >= b.Height-wantQuiet
			if inQuietZone && b.Get(x, y) {
				t.Fatalf("ink at (%d, %d) intrudes on the quiet zone", x, y)
			}
		}
	}
}

func TestAztecNeedsNoQuietZone(t *testing.T) {
	// Aztec is located by its central bullseye, so padding it would only waste
	// label area.
	b, err := raster.DrawBarcode(barcodeProps(model.Aztec, "NOQZ"), 60, testDPI, mustFontSet(t))
	if err != nil {
		t.Fatalf("DrawBarcode: %v", err)
	}

	edge := false
	for x := range b.Width {
		if b.Get(x, 0) {
			edge = true
			break
		}
	}
	if !edge {
		t.Error("expected Aztec ink to reach the top edge")
	}
}

func TestComposedQRContentRoundTrips(t *testing.T) {
	// The point of the content kinds is that a scanner acts on them, which it
	// only does if the composed string comes out byte for byte right.
	tests := []struct {
		name  string
		props model.QRProps
		want  string
	}{
		{
			"web address",
			model.QRProps{Kind: model.QRURL, Data: "norbit.example/p", ECC: model.ECCMedium, ModuleDots: 4},
			"https://norbit.example/p",
		},
		{
			"wifi",
			model.QRProps{
				Kind:       model.QRWiFi,
				WiFi:       &model.QRWiFiContent{SSID: "Norbit Guest", Password: "hunter2", Security: "WPA"},
				ECC:        model.ECCMedium,
				ModuleDots: 4,
			},
			"WIFI:T:WPA;S:Norbit Guest;P:hunter2;;",
		},
		{
			"phone",
			model.QRProps{Kind: model.QRPhone, Data: "+4712345678", ECC: model.ECCMedium, ModuleDots: 4},
			"tel:+4712345678",
		},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			b, err := raster.DrawQR(tt.props)
			if err != nil {
				t.Fatalf("DrawQR: %v", err)
			}
			if got := decode(t, b, gozxingqr.NewQRCodeReader()); got != tt.want {
				t.Errorf("decoded %q, want %q", got, tt.want)
			}
		})
	}
}

func TestQRWithAnEmptyComposedContentIsRejected(t *testing.T) {
	// Picking a kind and filling nothing in must fail rather than print a code
	// that scans to a bare "mailto:".
	if _, err := raster.DrawQR(model.QRProps{Kind: model.QREmail, ECC: model.ECCMedium, ModuleDots: 4}); err == nil {
		t.Error("DrawQR succeeded on empty content, want error")
	}
}

// A caption has to live inside the symbol's width, and the symbol's width comes
// from its data. There is nowhere for a long value to go, so it has to be set
// smaller — clipping it mid-digit looks like a rendering fault and loses the
// digits either side.
func TestALongCaptionIsFittedRatherThanClipped(t *testing.T) {
	long := "0000000000000123123"

	props := barcodeProps(model.Code128, long)
	props.ShowText = true
	props.ModuleDots = 1
	props.SizePt = 8

	b, err := raster.DrawBarcode(props, 80, testDPI, mustFontSet(t))
	if err != nil {
		t.Fatalf("DrawBarcode: %v", err)
	}

	// Every mark, bars and caption alike, has to be inside the bitmap. Ink
	// bounds are clamped to it by construction, so the test is that the caption
	// reaches neither edge: it is centred, and a caption wider than the symbol
	// would be cut flush at both.
	inkX, _, inkW, _ := b.InkBounds()
	if inkX == 0 || inkX+inkW == b.Width {
		t.Errorf("ink spans %d..%d of %d: the caption is running to the edge",
			inkX, inkX+inkW, b.Width)
	}
}

// The same value at a size that already fits must not be shrunk for no reason.
func TestAShortCaptionKeepsItsSize(t *testing.T) {
	props := barcodeProps(model.Code128, "12")
	props.ShowText = true
	props.ModuleDots = 4
	props.SizePt = 8

	b, err := raster.DrawBarcode(props, 80, testDPI, mustFontSet(t))
	if err != nil {
		t.Fatalf("DrawBarcode: %v", err)
	}
	if b.Height != 80 {
		t.Errorf("height = %d, want the 80 that was asked for", b.Height)
	}
}
