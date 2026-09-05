package raster_test

import (
	"strings"
	"testing"

	"github.com/borud/tspl/pkg/model"
	"github.com/borud/tspl/pkg/raster"
)

const testDPI = model.DefaultDPI

func mustFontSet(t *testing.T) *raster.FontSet {
	t.Helper()

	fs, err := raster.NewFontSet()
	if err != nil {
		t.Fatalf("NewFontSet: %v", err)
	}
	return fs
}

// inkCount returns how many dots are set, a cheap proxy for "did anything get
// drawn" that does not depend on exact glyph shapes.
func inkCount(b *raster.Bitmap) int {
	n := 0
	for y := range b.Height {
		for x := range b.Width {
			if b.Get(x, y) {
				n++
			}
		}
	}
	return n
}

// inkBounds returns the tight bounding box of the ink, and whether any exists.
func inkBounds(b *raster.Bitmap) (x0, y0, x1, y1 int, ok bool) {
	x0, y0 = b.Width, b.Height
	for y := range b.Height {
		for x := range b.Width {
			if !b.Get(x, y) {
				continue
			}
			ok = true
			x0, y0 = min(x0, x), min(y0, y)
			x1, y1 = max(x1, x), max(y1, y)
		}
	}
	return x0, y0, x1, y1, ok
}

func textProps(content string) model.TextProps {
	return model.TextProps{
		Content: content,
		Font:    raster.FamilySans,
		SizePt:  10,
		Align:   model.AlignLeft,
		VAlign:  model.VAlignTop,
	}
}

func TestFontSetHasBuiltins(t *testing.T) {
	families := mustFontSet(t).Families()

	want := map[string]bool{raster.FamilySans: false, raster.FamilyMono: false}
	for _, f := range families {
		if _, ok := want[f]; ok {
			want[f] = true
		}
	}
	for family, found := range want {
		if !found {
			t.Errorf("built-in family %q missing from %v", family, families)
		}
	}
}

func TestFontSetFallsBackToRegular(t *testing.T) {
	// Go Mono has no italic. Asking for it must still produce a usable face
	// rather than failing the whole render.
	face, err := mustFontSet(t).Face(raster.FamilyMono, false, true, 10, testDPI)
	if err != nil {
		t.Fatalf("Face: %v", err)
	}
	face.Close()
}

func TestFontSetRejectsUnknownFamily(t *testing.T) {
	if _, err := mustFontSet(t).Face("no-such-font", false, false, 10, testDPI); err == nil {
		t.Error("unknown family accepted, want error")
	}
}

func TestFontSetRejectsBadSize(t *testing.T) {
	fs := mustFontSet(t)

	if _, err := fs.Face(raster.FamilySans, false, false, 0, testDPI); err == nil {
		t.Error("zero size accepted, want error")
	}
	if _, err := fs.Face(raster.FamilySans, false, false, 10, 0); err == nil {
		t.Error("zero dpi accepted, want error")
	}
}

func TestFontSetEmptyFamilyUsesSans(t *testing.T) {
	face, err := mustFontSet(t).Face("", false, false, 10, testDPI)
	if err != nil {
		t.Fatalf("Face: %v", err)
	}
	face.Close()
}

func TestLoadDirIgnoresMissingDirectory(t *testing.T) {
	// The font directory is optional configuration, so a missing one must not
	// stop the server from starting.
	if err := mustFontSet(t).LoadDir("/no/such/directory"); err != nil {
		t.Errorf("LoadDir on a missing directory: %v", err)
	}
	if err := mustFontSet(t).LoadDir(""); err != nil {
		t.Errorf("LoadDir(\"\"): %v", err)
	}
}

func TestDrawTextProducesInk(t *testing.T) {
	b, err := raster.DrawText(textProps("Hello"), 200, 40, testDPI, mustFontSet(t))
	if err != nil {
		t.Fatalf("DrawText: %v", err)
	}
	if inkCount(b) == 0 {
		t.Fatal("no ink was drawn")
	}
}

func TestDrawTextEmptyStringDrawsNothing(t *testing.T) {
	b, err := raster.DrawText(textProps(""), 100, 40, testDPI, mustFontSet(t))
	if err != nil {
		t.Fatalf("DrawText: %v", err)
	}
	if n := inkCount(b); n != 0 {
		t.Errorf("empty string drew %d dots", n)
	}
}

func TestDrawTextRejectsZeroBox(t *testing.T) {
	fs := mustFontSet(t)

	if _, err := raster.DrawText(textProps("x"), 0, 40, testDPI, fs); err == nil {
		t.Error("zero width box accepted, want error")
	}
	if _, err := raster.DrawText(textProps("x"), 40, 0, testDPI, fs); err == nil {
		t.Error("zero height box accepted, want error")
	}
}

func TestDrawTextRejectsZeroSize(t *testing.T) {
	props := textProps("x")
	props.SizePt = 0

	if _, err := raster.DrawText(props, 100, 40, testDPI, mustFontSet(t)); err == nil {
		t.Error("zero point size accepted, want error")
	}
}

func TestTextAlignment(t *testing.T) {
	const boxW = 300

	fs := mustFontSet(t)
	centres := map[model.Align]int{}

	for _, align := range []model.Align{model.AlignLeft, model.AlignCenter, model.AlignRight} {
		props := textProps("Hi")
		props.Align = align

		b, err := raster.DrawText(props, boxW, 40, testDPI, fs)
		if err != nil {
			t.Fatalf("DrawText(%s): %v", align, err)
		}

		x0, _, x1, _, ok := inkBounds(b)
		if !ok {
			t.Fatalf("align %s drew no ink", align)
		}
		centres[align] = (x0 + x1) / 2
	}

	if !(centres[model.AlignLeft] < centres[model.AlignCenter] && centres[model.AlignCenter] < centres[model.AlignRight]) {
		t.Errorf("alignment did not move the text: left=%d center=%d right=%d",
			centres[model.AlignLeft], centres[model.AlignCenter], centres[model.AlignRight])
	}

	// Centred text should sit near the middle of the box.
	if off := centres[model.AlignCenter] - boxW/2; off < -12 || off > 12 {
		t.Errorf("centred text is %d dots off centre", off)
	}
}

func TestTextVerticalAlignment(t *testing.T) {
	const boxH = 120

	fs := mustFontSet(t)
	centres := map[model.VAlign]int{}

	for _, valign := range []model.VAlign{model.VAlignTop, model.VAlignMiddle, model.VAlignBottom} {
		props := textProps("Hi")
		props.VAlign = valign

		b, err := raster.DrawText(props, 200, boxH, testDPI, fs)
		if err != nil {
			t.Fatalf("DrawText(%s): %v", valign, err)
		}

		_, y0, _, y1, ok := inkBounds(b)
		if !ok {
			t.Fatalf("valign %s drew no ink", valign)
		}
		centres[valign] = (y0 + y1) / 2
	}

	if !(centres[model.VAlignTop] < centres[model.VAlignMiddle] && centres[model.VAlignMiddle] < centres[model.VAlignBottom]) {
		t.Errorf("vertical alignment did not move the text: top=%d middle=%d bottom=%d",
			centres[model.VAlignTop], centres[model.VAlignMiddle], centres[model.VAlignBottom])
	}
}

func TestExplicitLineBreaks(t *testing.T) {
	fs := mustFontSet(t)

	oneLine, err := raster.LayoutText(textProps("one two"), 0, 0, testDPI, fs)
	if err != nil {
		t.Fatalf("LayoutText: %v", err)
	}
	defer oneLine.Face.Close()

	twoLines, err := raster.LayoutText(textProps("one\ntwo"), 0, 0, testDPI, fs)
	if err != nil {
		t.Fatalf("LayoutText: %v", err)
	}
	defer twoLines.Face.Close()

	if len(oneLine.Lines) != 1 || len(twoLines.Lines) != 2 {
		t.Fatalf("line counts = %d and %d, want 1 and 2", len(oneLine.Lines), len(twoLines.Lines))
	}
	if twoLines.Height <= oneLine.Height {
		t.Error("a second line did not increase the height")
	}
}

func TestCRLFIsOneBreak(t *testing.T) {
	layout, err := raster.LayoutText(textProps("a\r\nb"), 0, 0, testDPI, mustFontSet(t))
	if err != nil {
		t.Fatalf("LayoutText: %v", err)
	}
	defer layout.Face.Close()

	if len(layout.Lines) != 2 {
		t.Errorf("CRLF produced %d lines, want 2", len(layout.Lines))
	}
}

func TestWrapSplitsLongText(t *testing.T) {
	props := textProps("the quick brown fox jumps over the lazy dog")
	props.Wrap = true

	layout, err := raster.LayoutText(props, 120, 0, testDPI, mustFontSet(t))
	if err != nil {
		t.Fatalf("LayoutText: %v", err)
	}
	defer layout.Face.Close()

	if len(layout.Lines) < 2 {
		t.Fatalf("wrapping produced %d line(s), want several", len(layout.Lines))
	}
	if layout.Width > 120 {
		t.Errorf("wrapped width %d exceeds the box width 120", layout.Width)
	}

	// Wrapping must not lose or reorder words.
	if got := strings.Join(layout.Lines, " "); got != props.Content {
		t.Errorf("wrapping changed the text:\ngot:  %q\nwant: %q", got, props.Content)
	}
}

func TestWrapDoesNotBreakWordsMidWord(t *testing.T) {
	// A part number that does not fit should overflow visibly rather than be
	// silently split into two unscannable halves.
	props := textProps("SUPERCALIFRAGILISTIC")
	props.Wrap = true

	layout, err := raster.LayoutText(props, 20, 0, testDPI, mustFontSet(t))
	if err != nil {
		t.Fatalf("LayoutText: %v", err)
	}
	defer layout.Face.Close()

	if len(layout.Lines) != 1 || layout.Lines[0] != props.Content {
		t.Errorf("long word was broken: %q", layout.Lines)
	}
}

func TestFitShrinksToBox(t *testing.T) {
	props := textProps("This is a fairly long sentence")
	props.SizePt = 24
	props.Fit = true

	layout, err := raster.LayoutText(props, 150, 40, testDPI, mustFontSet(t))
	if err != nil {
		t.Fatalf("LayoutText: %v", err)
	}
	defer layout.Face.Close()

	if layout.SizePt >= props.SizePt {
		t.Errorf("size stayed at %g pt, want smaller than %g", layout.SizePt, props.SizePt)
	}
	if layout.Width > 150 || layout.Height > 40 {
		t.Errorf("fitted text is %dx%d, want within 150x40", layout.Width, layout.Height)
	}
}

func TestFitLeavesSmallTextAlone(t *testing.T) {
	props := textProps("Hi")
	props.SizePt = 8
	props.Fit = true

	layout, err := raster.LayoutText(props, 400, 100, testDPI, mustFontSet(t))
	if err != nil {
		t.Fatalf("LayoutText: %v", err)
	}
	defer layout.Face.Close()

	if layout.SizePt != 8 {
		t.Errorf("text that already fits was resized to %g pt", layout.SizePt)
	}
}

func TestWithoutFitTextOverflows(t *testing.T) {
	// Overflow must be visible rather than silently corrected, so the designer
	// can see the box is too small.
	props := textProps("This is a fairly long sentence")
	props.SizePt = 24

	layout, err := raster.LayoutText(props, 100, 30, testDPI, mustFontSet(t))
	if err != nil {
		t.Fatalf("LayoutText: %v", err)
	}
	defer layout.Face.Close()

	if layout.SizePt != 24 {
		t.Errorf("size changed to %g pt without Fit set", layout.SizePt)
	}
	if layout.Width <= 100 {
		t.Error("expected the layout to report an overflowing width")
	}
}

func TestInvertSwapsInk(t *testing.T) {
	props := textProps("Hi")

	fs := mustFontSet(t)

	normal, err := raster.DrawText(props, 100, 40, testDPI, fs)
	if err != nil {
		t.Fatalf("DrawText: %v", err)
	}

	props.Invert = true
	inverted, err := raster.DrawText(props, 100, 40, testDPI, fs)
	if err != nil {
		t.Fatalf("DrawText: %v", err)
	}

	if got, want := inkCount(normal)+inkCount(inverted), 100*40; got != want {
		t.Errorf("normal and inverted ink totals %d, want %d", got, want)
	}
}

func TestLargerSizeMakesMoreInk(t *testing.T) {
	fs := mustFontSet(t)

	small := textProps("Hello")
	small.SizePt = 8

	large := textProps("Hello")
	large.SizePt = 20

	smallBitmap, err := raster.DrawText(small, 400, 100, testDPI, fs)
	if err != nil {
		t.Fatalf("DrawText: %v", err)
	}
	largeBitmap, err := raster.DrawText(large, 400, 100, testDPI, fs)
	if err != nil {
		t.Fatalf("DrawText: %v", err)
	}

	if inkCount(largeBitmap) <= inkCount(smallBitmap) {
		t.Error("larger point size did not produce more ink")
	}
}

func TestBoldIsHeavierThanRegular(t *testing.T) {
	fs := mustFontSet(t)

	regular := textProps("Hello")
	bold := textProps("Hello")
	bold.Bold = true

	regularBitmap, err := raster.DrawText(regular, 300, 60, testDPI, fs)
	if err != nil {
		t.Fatalf("DrawText: %v", err)
	}
	boldBitmap, err := raster.DrawText(bold, 300, 60, testDPI, fs)
	if err != nil {
		t.Fatalf("DrawText: %v", err)
	}

	if inkCount(boldBitmap) <= inkCount(regularBitmap) {
		t.Error("bold did not produce more ink than regular")
	}
}

func TestTextIsClippedToItsBox(t *testing.T) {
	props := textProps("wide text that will not fit")
	props.SizePt = 20

	b, err := raster.DrawText(props, 60, 30, testDPI, mustFontSet(t))
	if err != nil {
		t.Fatalf("DrawText: %v", err)
	}

	if b.Width != 60 || b.Height != 30 {
		t.Fatalf("bitmap is %dx%d, want 60x30", b.Width, b.Height)
	}
}
