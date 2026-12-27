package raster_test

import (
	"testing"

	"github.com/borud/labeler/pkg/model"
	"github.com/borud/labeler/pkg/raster"
)

func maxProps(content string, wrap bool) model.TextProps {
	return model.TextProps{Content: content, Font: "barlow condensed", Bold: true, Wrap: wrap}
}

func mustDrawMax(t *testing.T, fs *raster.FontSet, props model.TextProps, w, h int) *raster.MaxText {
	t.Helper()

	got, err := raster.DrawTextMax(props, w, h, testDPI, fs)
	if err != nil {
		t.Fatalf("DrawTextMax(%q): %v", props.Content, err)
	}
	return got
}

func TestDrawTextMaxFillsTheBox(t *testing.T) {
	// A single short word should be limited by one dimension of the box and
	// fill nearly all of it: that is the whole point of fitting the ink rather
	// than the line box.
	fs := mustFontSet(t)

	tests := []struct {
		name    string
		content string
		w, h    int
	}{
		{"capitals in a wide box", "OK", 384, 304},
		{"lower case in a wide box", "hello", 384, 304},
		{"a word in a tall box", "SPARE", 150, 400},
		{"two lines", "SPARE\nCABLES", 384, 304},
	}
	for _, tc := range tests {
		t.Run(tc.name, func(t *testing.T) {
			got := mustDrawMax(t, fs, maxProps(tc.content, true), tc.w, tc.h)

			if got.SizePt <= 12 {
				t.Errorf("size = %g pt, want it to grow well past a default size", got.SizePt)
			}

			x, y, w, h := got.Bitmap.InkBounds()
			if w > tc.w || h > tc.h || x < 0 || y < 0 {
				t.Fatalf("ink %dx%d at (%d,%d) escapes the %dx%d box", w, h, x, y, tc.w, tc.h)
			}
			if w < tc.w*85/100 && h < tc.h*85/100 {
				t.Errorf("ink is %dx%d in a %dx%d box; neither dimension is filled", w, h, tc.w, tc.h)
			}

			// Centred both ways, to within a couple of dots of rounding.
			if d := x - (tc.w - x - w); d < -3 || d > 3 {
				t.Errorf("ink is not centred horizontally: left %d, right %d", x, tc.w-x-w)
			}
			if d := y - (tc.h - y - h); d < -3 || d > 3 {
				t.Errorf("ink is not centred vertically: top %d, bottom %d", y, tc.h-y-h)
			}
		})
	}
}

func TestDrawTextMaxWrap(t *testing.T) {
	fs := mustFontSet(t)
	const content = "SPARE USB CABLES"

	wrapped := mustDrawMax(t, fs, maxProps(content, true), 384, 304)
	unwrapped := mustDrawMax(t, fs, maxProps(content, false), 384, 304)

	if len(unwrapped.Lines) != 1 {
		t.Errorf("without wrap, lines = %q, want one", unwrapped.Lines)
	}
	if len(wrapped.Lines) < 2 {
		t.Errorf("with wrap, lines = %q, want the words spread over several", wrapped.Lines)
	}
	if wrapped.SizePt <= unwrapped.SizePt {
		t.Errorf("wrapped size %g pt is not larger than one line at %g pt", wrapped.SizePt, unwrapped.SizePt)
	}
}

func TestDrawTextMaxKeepsLineBreaks(t *testing.T) {
	// Enter always means a new line, wrapping or not.
	fs := mustFontSet(t)

	for _, wrap := range []bool{true, false} {
		got := mustDrawMax(t, fs, maxProps("A\nB", wrap), 384, 304)
		if len(got.Lines) != 2 || got.Lines[0] != "A" || got.Lines[1] != "B" {
			t.Errorf("wrap=%v: lines = %q, want [A B]", wrap, got.Lines)
		}
	}
}

func TestDrawTextMaxLongWordSetsTheSize(t *testing.T) {
	// Words are never split, so a word wider than the box at some size means
	// that size is too big, even though wrapping would have let the rest fit.
	fs := mustFontSet(t)

	short := mustDrawMax(t, fs, maxProps("A B C", true), 384, 304)
	long := mustDrawMax(t, fs, maxProps("A B SUPERCALIFRAGILISTIC", true), 384, 304)

	if long.SizePt >= short.SizePt {
		t.Errorf("long word size %g pt, want smaller than %g pt", long.SizePt, short.SizePt)
	}
	for _, line := range long.Lines {
		if line == "SUPERCALIFRAGILISTIC" {
			_, _, w, _ := long.Bitmap.InkBounds()
			if w > 384 {
				t.Errorf("the long word overflows: %d dots wide", w)
			}
			return
		}
	}
	t.Errorf("lines = %q, want the long word on a line of its own", long.Lines)
}

func TestDrawTextMaxSmallerBoxSmallerText(t *testing.T) {
	fs := mustFontSet(t)

	big := mustDrawMax(t, fs, maxProps("HELLO", true), 384, 304)
	small := mustDrawMax(t, fs, maxProps("HELLO", true), 336, 256)

	if small.SizePt >= big.SizePt {
		t.Errorf("smaller box gave %g pt, want less than %g pt", small.SizePt, big.SizePt)
	}
}

func TestDrawTextMaxEmpty(t *testing.T) {
	fs := mustFontSet(t)

	for _, content := range []string{"", "   ", "\n\n", " \t\n "} {
		got := mustDrawMax(t, fs, maxProps(content, true), 100, 80)

		if got.SizePt != 0 {
			t.Errorf("%q: size = %g, want 0", content, got.SizePt)
		}
		if got.Lines == nil || len(got.Lines) != 0 {
			t.Errorf("%q: lines = %#v, want an empty slice", content, got.Lines)
		}
		if n := inkCount(got.Bitmap); n != 0 {
			t.Errorf("%q: %d dots inked, want none", content, n)
		}
		if got.Bitmap.Width != 100 || got.Bitmap.Height != 80 {
			t.Errorf("%q: bitmap is %dx%d, want the box", content, got.Bitmap.Width, got.Bitmap.Height)
		}
	}
}

func TestDrawTextMaxTrimsBlankEdges(t *testing.T) {
	// Blank lines around the text carry no ink and would only push it off
	// centre.
	fs := mustFontSet(t)

	plain := mustDrawMax(t, fs, maxProps("HI", true), 384, 304)
	padded := mustDrawMax(t, fs, maxProps("\n\nHI\n", true), 384, 304)

	if padded.SizePt != plain.SizePt || len(padded.Lines) != 1 {
		t.Errorf("padded text set at %g pt in %q, want %g pt in one line", padded.SizePt, padded.Lines, plain.SizePt)
	}
}

func TestDrawTextMaxUnknownFont(t *testing.T) {
	fs := mustFontSet(t)

	if _, err := raster.DrawTextMax(model.TextProps{Content: "x", Font: "no such font"}, 100, 80, testDPI, fs); err == nil {
		t.Error("unknown font was accepted")
	}
}
