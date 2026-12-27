package raster_test

import (
	"os"
	"path/filepath"
	"strings"
	"testing"

	"golang.org/x/image/font"
	"golang.org/x/image/font/gofont/goregular"

	"github.com/borud/labeler/pkg/model"
	"github.com/borud/labeler/pkg/raster"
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
	face, err := mustFontSet(t).Face(raster.FamilyMono, false, true, 10, testDPI, font.HintingFull)
	if err != nil {
		t.Fatalf("Face: %v", err)
	}
	face.Close()
}

func TestFontSetRejectsUnknownFamily(t *testing.T) {
	if _, err := mustFontSet(t).Face("no-such-font", false, false, 10, testDPI, font.HintingFull); err == nil {
		t.Error("unknown family accepted, want error")
	}
}

func TestFontSetRejectsBadSize(t *testing.T) {
	fs := mustFontSet(t)

	if _, err := fs.Face(raster.FamilySans, false, false, 0, testDPI, font.HintingFull); err == nil {
		t.Error("zero size accepted, want error")
	}
	if _, err := fs.Face(raster.FamilySans, false, false, 10, 0, font.HintingFull); err == nil {
		t.Error("zero dpi accepted, want error")
	}
}

func TestFontSetEmptyFamilyUsesSans(t *testing.T) {
	face, err := mustFontSet(t).Face("", false, false, 10, testDPI, font.HintingFull)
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
	props.Wrap = true

	layout, err := raster.LayoutText(props, 260, 120, testDPI, mustFontSet(t))
	if err != nil {
		t.Fatalf("LayoutText: %v", err)
	}
	defer layout.Face.Close()

	if layout.SizePt >= props.SizePt {
		t.Errorf("size stayed at %g pt, want smaller than %g", layout.SizePt, props.SizePt)
	}
	if layout.Width > 260 || layout.Height > 120 {
		t.Errorf("fitted text is %dx%d, want within 260x120", layout.Width, layout.Height)
	}
}

func TestFitStopsAtALegibleSize(t *testing.T) {
	// A capital letter at 6 pt is about eleven dots tall at 203 dpi, already at
	// the edge of what a thermal head resolves. Shrinking past that to make
	// something fit produces a smudge that looks deliberate, which is worse
	// than text that visibly overflows.
	props := textProps("This sentence cannot possibly fit in the box it has been given")
	props.SizePt = 24
	props.Fit = true

	layout, err := raster.LayoutText(props, 40, 20, testDPI, mustFontSet(t))
	if err != nil {
		t.Fatalf("LayoutText: %v", err)
	}
	defer layout.Face.Close()

	if layout.SizePt < 6 {
		t.Errorf("shrank to %g pt, below the legible floor", layout.SizePt)
	}
	// And it shrank as far as it usefully could rather than giving up.
	if layout.SizePt >= props.SizePt {
		t.Errorf("size stayed at %g pt; shrink to fit should get as close as it can", layout.SizePt)
	}
	if layout.Width <= 40 {
		t.Error("expected the layout to report an overflow it could not resolve")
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

func TestSmoothingChangesInkCoverage(t *testing.T) {
	// A thermal printer has no grey, so smoothing works by moving the line at
	// which a partly covered dot becomes ink. More ink fills in the ragged edge
	// of a curve, which is what reads as smoother.
	fs := mustFontSet(t)

	ink := map[model.TextSmoothing]int{}
	for _, smoothing := range model.TextSmoothings {
		props := textProps("Sensor Regulering 38°")
		props.SizePt = 9
		props.Smoothing = smoothing

		b, err := raster.DrawText(props, 400, 60, testDPI, fs)
		if err != nil {
			t.Fatalf("DrawText(%s): %v", smoothing, err)
		}
		ink[smoothing] = inkCount(b)
	}

	if !(ink[model.SmoothingCrisp] < ink[model.SmoothingNormal]) {
		t.Errorf("normal is not heavier than crisp: %d vs %d", ink[model.SmoothingNormal], ink[model.SmoothingCrisp])
	}
	if !(ink[model.SmoothingNormal] < ink[model.SmoothingSmooth]) {
		t.Errorf("smooth is not heavier than normal: %d vs %d", ink[model.SmoothingSmooth], ink[model.SmoothingNormal])
	}
}

func TestUnsetSmoothingIsNormal(t *testing.T) {
	// Labels written before smoothing existed must keep rendering the way they
	// did, which is what an unset value means.
	fs := mustFontSet(t)

	unset := textProps("Sensor")
	explicit := textProps("Sensor")
	explicit.Smoothing = model.SmoothingNormal

	a, err := raster.DrawText(unset, 200, 40, testDPI, fs)
	if err != nil {
		t.Fatalf("DrawText: %v", err)
	}
	b, err := raster.DrawText(explicit, 200, 40, testDPI, fs)
	if err != nil {
		t.Fatalf("DrawText: %v", err)
	}

	if inkCount(a) != inkCount(b) {
		t.Errorf("unset differs from normal: %d vs %d dots", inkCount(a), inkCount(b))
	}
}

func TestSmoothingStillFitsItsBox(t *testing.T) {
	// The heavier settings must not spill outside the object.
	for _, smoothing := range model.TextSmoothings {
		props := textProps("Sensor Regulering")
		props.Smoothing = smoothing

		b, err := raster.DrawText(props, 120, 30, testDPI, mustFontSet(t))
		if err != nil {
			t.Fatalf("DrawText(%s): %v", smoothing, err)
		}
		if b.Width != 120 || b.Height != 30 {
			t.Errorf("%s produced %dx%d, want 120x30", smoothing, b.Width, b.Height)
		}
	}
}

func TestAllBuiltinFamiliesRender(t *testing.T) {
	fs := mustFontSet(t)

	families := fs.Families()
	if len(families) < 4 {
		t.Fatalf("only %d families: %v", len(families), families)
	}

	for _, family := range families {
		t.Run(family, func(t *testing.T) {
			for _, style := range []struct{ bold, italic bool }{
				{false, false}, {true, false}, {false, true}, {true, true},
			} {
				props := textProps("Ægir Ø 123")
				props.Font = family
				props.Bold = style.bold
				props.Italic = style.italic

				b, err := raster.DrawText(props, 300, 40, testDPI, fs)
				if err != nil {
					t.Fatalf("DrawText(%s bold=%v italic=%v): %v", family, style.bold, style.italic, err)
				}
				if inkCount(b) == 0 {
					t.Errorf("%s bold=%v italic=%v drew nothing", family, style.bold, style.italic)
				}
			}
		})
	}
}

func TestLoadDirWalksSubdirectories(t *testing.T) {
	// A font family often arrives as a folder of weights, and having to
	// flatten it before the server will see it is a pointless chore.
	dir := t.TempDir()
	nested := filepath.Join(dir, "acme", "weights")
	if err := os.MkdirAll(nested, 0o755); err != nil {
		t.Fatalf("mkdir: %v", err)
	}

	// Reuse a built-in as a stand-in for a user supplied file.
	if err := os.WriteFile(filepath.Join(nested, "regular.ttf"), goregular.TTF, 0o644); err != nil {
		t.Fatalf("write font: %v", err)
	}

	fs := mustFontSet(t)
	before := len(fs.Families())

	if err := fs.LoadDir(dir); err != nil {
		t.Fatalf("LoadDir: %v", err)
	}
	if len(fs.Families()) <= before {
		t.Errorf("families did not grow: %v", fs.Families())
	}
}

func TestFamilyStylesAreGrouped(t *testing.T) {
	// A font whose name table folds the style into the family — "Libre Franklin
	// Italic" with a subfamily of "Regular" — must not become a separate family
	// holding one face that cannot be un-italicised.
	families := mustFontSet(t).Families()

	for _, family := range families {
		for _, suffix := range []string{" italic", " oblique", " bold", " slanted"} {
			if strings.HasSuffix(family, suffix) {
				t.Errorf("family %q carries a style in its name", family)
			}
		}
	}
}

func TestItalicIsDistinctFromRegular(t *testing.T) {
	// If a slanted face were filed as another regular it would silently replace
	// the upright one, and the family would render italic throughout.
	fs := mustFontSet(t)

	for _, family := range []string{"libre franklin", "libre baskerville", "ocr-b"} {
		t.Run(family, func(t *testing.T) {
			upright := textProps("Handgloves")
			upright.Font = family

			slanted := textProps("Handgloves")
			slanted.Font = family
			slanted.Italic = true

			a, err := raster.DrawText(upright, 400, 40, testDPI, fs)
			if err != nil {
				t.Fatalf("DrawText: %v", err)
			}
			b, err := raster.DrawText(slanted, 400, 40, testDPI, fs)
			if err != nil {
				t.Fatalf("DrawText: %v", err)
			}

			if inkCount(a) == inkCount(b) {
				t.Errorf("italic renders identically to regular (%d dots)", inkCount(a))
			}
		})
	}
}

func TestCaladeaHasBoldItalic(t *testing.T) {
	// Caladea Bold Italic names itself "Italic" in the legacy subfamily and
	// only says "Bold Italic" in the typographic one. Read naively it is filed
	// as the italic, and a bold italic request falls back to upright bold.
	fs := mustFontSet(t)

	bold := textProps("Handgloves")
	bold.Font = "caladea"
	bold.Bold = true

	boldItalic := bold
	boldItalic.Italic = true

	a, err := raster.DrawText(bold, 400, 40, testDPI, fs)
	if err != nil {
		t.Fatalf("DrawText: %v", err)
	}
	b, err := raster.DrawText(boldItalic, 400, 40, testDPI, fs)
	if err != nil {
		t.Fatalf("DrawText: %v", err)
	}

	if inkCount(a) == inkCount(b) {
		t.Errorf("bold italic renders identically to bold (%d dots)", inkCount(a))
	}
}

func TestOCRFamiliesAreWhole(t *testing.T) {
	// The printer has OCR-A and OCR-B in firmware, so a label needing a machine
	// readable line should be designable against the same shapes. OCR-A ships as
	// three separate families and OCR-B names its slanted face "OCR B L".
	families := mustFontSet(t).Families()

	for _, want := range []string{"ocr-a", "ocr-b"} {
		found := false
		for _, family := range families {
			if family == want {
				found = true
			}
		}
		if !found {
			t.Errorf("%s missing from %v", want, families)
		}
	}

	for _, unwanted := range []string{"ocra", "ocrabold", "ocraitalic", "ocr b", "ocr b l"} {
		for _, family := range families {
			if family == unwanted {
				t.Errorf("raw name %q leaked into the family list", unwanted)
			}
		}
	}
}

func TestCondensedFacesAreNarrower(t *testing.T) {
	// The reason condensed faces are bundled at all: a label is short and narrow,
	// and these have to actually fit more across it.
	fs := mustFontSet(t)

	width := func(family string) int {
		props := textProps("Sensor Regulering 38")
		props.Font = family

		layout, err := raster.LayoutText(props, 0, 0, testDPI, fs)
		if err != nil {
			t.Fatalf("LayoutText(%s): %v", family, err)
		}
		defer layout.Face.Close()
		return layout.Width
	}

	wide := width("liberation sans")
	for _, condensed := range []string{"dejavu sans condensed", "archivo narrow", "barlow condensed", "roboto condensed"} {
		if got := width(condensed); got >= wide {
			t.Errorf("%s is %d dots wide, not narrower than %d", condensed, got, wide)
		}
	}
}
