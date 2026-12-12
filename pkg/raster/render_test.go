package raster_test

import (
	"bytes"
	"image"
	"image/color"
	"image/png"
	"testing"

	"github.com/borud/labeler/pkg/model"
	"github.com/borud/labeler/pkg/raster"
)

// testLabel returns an empty 200x100 dot label.
func testLabel(objects ...model.Object) model.Label {
	return model.Label{
		ID:         "lbl",
		Name:       "test",
		DPI:        testDPI,
		WidthDots:  200,
		HeightDots: 100,
		Objects:    objects,
	}
}

func rectObject(id string, x, y, w, h int) model.Object {
	return model.Object{
		ID:   id,
		Kind: model.KindRect,
		X:    x, Y: y, W: w, H: h,
		Rect: &model.RectProps{Fill: true},
	}
}

func mustRender(t *testing.T, label model.Label) *raster.Result {
	t.Helper()

	result, err := raster.Render(label, mustFontSet(t))
	if err != nil {
		t.Fatalf("Render: %v", err)
	}
	return result
}

func TestRenderEmptyLabelIsBlank(t *testing.T) {
	result := mustRender(t, testLabel())

	if result.Bitmap.Width != 200 || result.Bitmap.Height != 100 {
		t.Fatalf("canvas is %dx%d, want 200x100", result.Bitmap.Width, result.Bitmap.Height)
	}
	if n := inkCount(result.Bitmap); n != 0 {
		t.Errorf("empty label drew %d dots", n)
	}
}

func TestRenderRejectsInvalidLabel(t *testing.T) {
	label := testLabel()
	label.WidthDots = 0

	if _, err := raster.Render(label, mustFontSet(t)); err == nil {
		t.Error("Render accepted an invalid label, want error")
	}
}

func TestRenderPositionsObjects(t *testing.T) {
	result := mustRender(t, testLabel(rectObject("r", 10, 20, 30, 40)))
	b := result.Bitmap

	if !b.Get(10, 20) || !b.Get(39, 59) {
		t.Error("rectangle is not where it was placed")
	}
	if b.Get(9, 20) || b.Get(10, 19) || b.Get(40, 20) || b.Get(10, 60) {
		t.Error("rectangle leaked outside its bounding box")
	}
}

func TestRenderSkipsHiddenObjects(t *testing.T) {
	hidden := rectObject("r", 10, 10, 30, 30)
	hidden.Hidden = true

	result := mustRender(t, testLabel(hidden))

	if n := inkCount(result.Bitmap); n != 0 {
		t.Errorf("a hidden object drew %d dots", n)
	}
	if _, ok := result.Sizes["r"]; ok {
		t.Error("a hidden object reported a size")
	}
}

func TestRenderPaintsInListOrder(t *testing.T) {
	// Objects composite by adding ink, so an overlap must keep both.
	result := mustRender(t, testLabel(
		rectObject("a", 0, 0, 20, 20),
		rectObject("b", 10, 10, 20, 20),
	))
	b := result.Bitmap

	if !b.Get(5, 5) || !b.Get(25, 25) || !b.Get(15, 15) {
		t.Error("overlapping objects did not both survive")
	}
}

func TestInvertedTextReplacesItsBox(t *testing.T) {
	// Inverted text owns its whole box: the white letters have to cut through
	// whatever is underneath, not merge with it.
	background := rectObject("bg", 0, 0, 200, 100)

	inverted := model.Object{
		ID:   "txt",
		Kind: model.KindText,
		X:    20, Y: 20, W: 100, H: 40,
		Text: &model.TextProps{
			Content: "Hi",
			Font:    raster.FamilySans,
			SizePt:  14,
			Align:   model.AlignCenter,
			VAlign:  model.VAlignMiddle,
			Invert:  true,
		},
	}

	result := mustRender(t, testLabel(background, inverted))
	b := result.Bitmap

	// Somewhere inside the text box there must now be blank dots, which is
	// only possible if the object replaced rather than added.
	blank := 0
	for y := 20; y < 60; y++ {
		for x := 20; x < 120; x++ {
			if !b.Get(x, y) {
				blank++
			}
		}
	}
	if blank == 0 {
		t.Error("inverted text did not cut through the background")
	}

	// Outside the box the background must be untouched.
	if !b.Get(5, 5) || !b.Get(190, 90) {
		t.Error("inverted text erased outside its own box")
	}
}

func TestRenderClipsAtLabelEdges(t *testing.T) {
	// The printer clips at the label size rather than the head width, so an
	// object that runs off the edge must be truncated, not wrapped.
	result := mustRender(t, testLabel(rectObject("r", 180, 90, 100, 100)))
	b := result.Bitmap

	if !b.Get(199, 99) {
		t.Error("the visible corner of the object is missing")
	}
	for x := range b.Width {
		if b.Get(x, 0) {
			t.Fatalf("object wrapped onto row 0 at x=%d", x)
		}
	}
}

func TestRenderRotatesObjects(t *testing.T) {
	object := rectObject("r", 0, 0, 40, 10)
	object.Rotation = model.Rotate90

	result := mustRender(t, testLabel(object))

	// A 40x10 object rotated a quarter turn occupies 10x40 on the label.
	if got := result.Sizes["r"]; got.W != 10 || got.H != 40 {
		t.Errorf("rotated footprint = %dx%d, want 10x40", got.W, got.H)
	}
	if !result.Bitmap.Get(5, 35) {
		t.Error("rotated object is not where it should be")
	}
}

func TestRenderReportsResolvedBarcodeSize(t *testing.T) {
	// A barcode cannot honour a requested width; the caller needs to know what
	// it actually got so the selection handles match what printed.
	object := model.Object{
		ID:   "bc",
		Kind: model.KindBarcode,
		X:    0, Y: 0, W: 1, H: 50,
		Barcode: &model.BarcodeProps{
			Symbology:  model.Code128,
			Data:       "WIDTH-TEST",
			ModuleDots: 2,
		},
	}

	label := testLabel(object)
	label.WidthDots = 800

	result := mustRender(t, label)

	got := result.Sizes["bc"]
	if got.W <= 1 {
		t.Errorf("resolved width = %d, want the barcode's natural width", got.W)
	}
	if got.H != 50 {
		t.Errorf("resolved height = %d, want the requested 50", got.H)
	}
}

func TestRenderReportsResolvedQRSize(t *testing.T) {
	object := model.Object{
		ID:   "qr",
		Kind: model.KindQR,
		X:    0, Y: 0, W: 1, H: 1,
		QR: &model.QRProps{Data: "SIZE", ECC: model.ECCMedium, ModuleDots: 3},
	}

	label := testLabel(object)
	label.WidthDots = 400
	label.HeightDots = 400

	result := mustRender(t, label)

	got := result.Sizes["qr"]
	if got.W <= 1 || got.W != got.H {
		t.Errorf("resolved size = %dx%d, want a square larger than the request", got.W, got.H)
	}
}

func TestRenderEveryObjectKind(t *testing.T) {
	// One label using all seven kinds, to catch a dispatch that forgot one.
	label := model.Label{
		ID: "all", DPI: testDPI, WidthDots: 400, HeightDots: 400,
		Objects: model.Objects{
			{
				ID: "text", Kind: model.KindText, X: 0, Y: 0, W: 200, H: 30,
				Text: &model.TextProps{Content: "Label", Font: raster.FamilySans, SizePt: 12},
			},
			{
				ID: "rect", Kind: model.KindRect, X: 0, Y: 40, W: 100, H: 40,
				Rect: &model.RectProps{Thickness: 2, Radius: 4},
			},
			{
				ID: "line", Kind: model.KindLine, X: 0, Y: 90, W: 200, H: 3,
				Line: &model.LineProps{Thickness: 3, Direction: model.LineTopLeftToBottomRight},
			},
			{
				ID: "ellipse", Kind: model.KindEllipse, X: 120, Y: 40, W: 60, H: 40,
				Ellipse: &model.EllipseProps{Thickness: 2},
			},
			{
				ID: "image", Kind: model.KindImage, X: 220, Y: 0, W: 60, H: 60,
				Image: &model.ImageProps{Data: testPNG(t, 8, 8), Fit: model.FitContain},
			},
			{
				ID: "barcode", Kind: model.KindBarcode, X: 0, Y: 110, W: 1, H: 60,
				Barcode: &model.BarcodeProps{Symbology: model.Code128, Data: "ALLKINDS", ModuleDots: 2},
			},
			{
				ID: "qr", Kind: model.KindQR, X: 0, Y: 190, W: 1, H: 1,
				QR: &model.QRProps{Data: "ALLKINDS", ECC: model.ECCMedium, ModuleDots: 3},
			},
		},
	}

	result := mustRender(t, label)

	if len(result.Sizes) != len(label.Objects) {
		t.Errorf("reported %d sizes, want %d", len(result.Sizes), len(label.Objects))
	}
	if inkCount(result.Bitmap) == 0 {
		t.Error("nothing was drawn")
	}
}

func TestRenderReportsWhichObjectFailed(t *testing.T) {
	object := model.Object{
		ID:   "broken-barcode",
		Kind: model.KindBarcode,
		X:    0, Y: 0, W: 10, H: 50,
		Barcode: &model.BarcodeProps{Symbology: model.EAN13, Data: "not digits", ModuleDots: 2},
	}

	_, err := raster.Render(testLabel(object), mustFontSet(t))
	if err == nil {
		t.Fatal("Render succeeded, want error")
	}
	if !bytes.Contains([]byte(err.Error()), []byte("broken-barcode")) {
		t.Errorf("error does not name the object: %v", err)
	}
}

// testPNG returns a PNG of a small checkerboard.
func testPNG(t *testing.T, w, h int) []byte {
	t.Helper()

	img := image.NewGray(image.Rect(0, 0, w, h))
	for y := range h {
		for x := range w {
			v := uint8(0xFF)
			if (x+y)%2 == 0 {
				v = 0x00
			}
			img.SetGray(x, y, color.Gray{Y: v})
		}
	}

	var buf bytes.Buffer
	if err := png.Encode(&buf, img); err != nil {
		t.Fatalf("encode test png: %v", err)
	}
	return buf.Bytes()
}

// A barcode's own size comes from its data, but the box around it is the
// designer's to choose. It is honoured when it is larger and clamped up when it
// is smaller, and either way what was used is reported back.
func TestABarcodeBoxCanBeLargerThanTheSymbol(t *testing.T) {
	code := model.Object{
		ID: "c", Kind: model.KindBarcode, X: 0, Y: 0, W: 10, H: 40,
		Barcode: &model.BarcodeProps{
			Symbology: model.Code128, Data: "1234", ModuleDots: 2, Font: "sans", SizePt: 8,
		},
	}

	natural := renderOne(t, code)

	framed := code
	framed.W = natural.W + 60
	bigger := renderOne(t, framed)

	if bigger.W != natural.W+60 {
		t.Errorf("width = %d, want the %d that was asked for", bigger.W, natural.W+60)
	}

	// The bars are unchanged and centred in the new box: same ink, moved by
	// half the difference.
	if bigger.InkW != natural.InkW {
		t.Errorf("the symbol changed width: %d, was %d", bigger.InkW, natural.InkW)
	}
	if bigger.InkX != natural.InkX+30 {
		t.Errorf("ink starts at %d, want it centred at %d", bigger.InkX, natural.InkX+30)
	}
}

// A barcode's height is the box's to set: the bars are drawn to it. Only the
// width comes from the data.
func TestABarcodeIsDrawnToItsBoxHeight(t *testing.T) {
	code := model.Object{
		ID: "c", Kind: model.KindBarcode, X: 0, Y: 0, W: 10, H: 40,
		Barcode: &model.BarcodeProps{
			Symbology: model.Code128, Data: "1234", ModuleDots: 2, Font: "sans", SizePt: 8,
		},
	}

	taller := code
	taller.H = 90

	if got := renderOne(t, taller); got.H != 90 {
		t.Errorf("height = %d, want the box's 90", got.H)
	}
}

// A box too small for the symbol is a request that cannot be granted, not an
// error: the symbol keeps its size and the report says so.
func TestABoxSmallerThanTheSymbolIsClampedUp(t *testing.T) {
	code := model.Object{
		ID: "c", Kind: model.KindBarcode, X: 0, Y: 0, W: 4, H: 40,
		Barcode: &model.BarcodeProps{
			Symbology: model.Code128, Data: "1234", ModuleDots: 2, Font: "sans", SizePt: 8,
		},
	}

	got := renderOne(t, code)
	if got.W <= 4 {
		t.Errorf("width = %d, want the symbol's own width", got.W)
	}
}

func renderOne(t *testing.T, o model.Object) raster.Size {
	t.Helper()

	label := model.Label{
		ID: "l", Name: "probe", MediaID: "m",
		DPI: model.DefaultDPI, WidthDots: 600, HeightDots: 200,
		Objects: model.Objects{o},
	}
	result, err := raster.Render(label, mustFontSet(t))
	if err != nil {
		t.Fatalf("Render: %v", err)
	}
	return result.Sizes[o.ID]
}

func TestRenderRotatesByAnyAngle(t *testing.T) {
	object := rectObject("r", 0, 0, 40, 20)
	object.Rotation = 30

	result := mustRender(t, testLabel(object))

	// The footprint is the bounding box of the turned rectangle:
	// 40·cos30 + 20·sin30 by 40·sin30 + 20·cos30.
	if got := result.Sizes["r"]; got.W != 45 || got.H != 38 {
		t.Errorf("rotated footprint = %dx%d, want 45x38", got.W, got.H)
	}

	// Turning moves dots but must not gain or lose area to speak of.
	if n := inkCount(result.Bitmap); n < 40*20*95/100 || n > 40*20*105/100 {
		t.Errorf("rotated fill has %d dots, want about %d", n, 40*20)
	}

	// The corners of the bounding box are outside the turned rectangle.
	if result.Bitmap.Get(0, 0) {
		t.Error("the corner of the bounding box was inked")
	}
}

func TestRotatedInvertedTextLeavesItsCornersAlone(t *testing.T) {
	// Inverted text replaces what is under it, but only under the turned
	// rectangle it covers, not the whole bounding box around it.
	background := rectObject("bg", 0, 0, 200, 120)

	inverted := model.Object{
		ID:   "txt",
		Kind: model.KindText,
		X:    20, Y: 10, W: 100, H: 40,
		Rotation: 45,
		Text: &model.TextProps{
			Content: "Hi",
			Font:    raster.FamilySans,
			SizePt:  14,
			Invert:  true,
		},
	}

	result := mustRender(t, testLabel(background, inverted))

	// The top-left corner of the text's bounding box is outside the turned
	// rectangle, so the background there must survive.
	if !result.Bitmap.Get(21, 11) {
		t.Error("rotated inverted text erased the corner of its bounding box")
	}
}
