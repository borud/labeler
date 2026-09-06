package raster_test

import (
	"bytes"
	"image"
	"image/color"
	imagepng "image/png"
	"testing"

	"github.com/borud/labeler/pkg/model"
	"github.com/borud/labeler/pkg/raster"
)

func mustNew(t *testing.T, w, h int) *raster.Bitmap {
	t.Helper()
	b, err := raster.New(w, h)
	if err != nil {
		t.Fatalf("New(%d, %d): %v", w, h, err)
	}
	return b
}

func TestNewRejectsBadSize(t *testing.T) {
	for _, tt := range []struct{ w, h int }{{0, 10}, {10, 0}, {-1, 10}} {
		if _, err := raster.New(tt.w, tt.h); err == nil {
			t.Errorf("New(%d, %d) succeeded, want error", tt.w, tt.h)
		}
	}
}

func TestStride(t *testing.T) {
	// Stride is ceil(width/8). The boundaries either side of a byte are where
	// packing bugs live, so check each of them.
	tests := []struct {
		width  int
		stride int
	}{
		{1, 1},
		{7, 1},
		{8, 1},
		{9, 2},
		{16, 2},
		{17, 3},
		{400, 50},
		{812, 102}, // a 4 inch label at 203 dpi: 101.5 bytes, so 102
	}
	for _, tt := range tests {
		b := mustNew(t, tt.width, 1)
		if b.Stride != tt.stride {
			t.Errorf("width %d: stride = %d, want %d", tt.width, b.Stride, tt.stride)
		}
		if len(b.Bits) != tt.stride {
			t.Errorf("width %d: len(Bits) = %d, want %d", tt.width, len(b.Bits), tt.stride)
		}
	}
}

func TestNewIsBlank(t *testing.T) {
	// A set bit means ink, so a fresh bitmap must be all zeroes. If this
	// inverts, every label prints solid black.
	b := mustNew(t, 16, 4)
	for _, v := range b.Bits {
		if v != 0 {
			t.Fatalf("new bitmap is not blank: %#v", b.Bits)
		}
	}
}

func TestSetGetMSBFirst(t *testing.T) {
	b := mustNew(t, 16, 1)

	b.Set(0, 0, true)
	if b.Bits[0] != 0x80 {
		t.Errorf("x=0 set bit %#02x, want 0x80 (MSB first)", b.Bits[0])
	}

	b.Clear()
	b.Set(7, 0, true)
	if b.Bits[0] != 0x01 {
		t.Errorf("x=7 set bit %#02x, want 0x01", b.Bits[0])
	}

	b.Clear()
	b.Set(8, 0, true)
	if b.Bits[0] != 0x00 || b.Bits[1] != 0x80 {
		t.Errorf("x=8 set %#02x %#02x, want 0x00 0x80", b.Bits[0], b.Bits[1])
	}
}

func TestSetClearsAgain(t *testing.T) {
	b := mustNew(t, 8, 1)
	b.Set(3, 0, true)
	if !b.Get(3, 0) {
		t.Fatal("Set(true) did not take")
	}
	b.Set(3, 0, false)
	if b.Get(3, 0) {
		t.Error("Set(false) did not clear")
	}
}

func TestOutOfBoundsIsClipped(t *testing.T) {
	// Drawing off the edge must be a no-op rather than a panic: the printer
	// clips at the label boundary and so do we.
	b := mustNew(t, 8, 8)
	for _, p := range [][2]int{{-1, 0}, {0, -1}, {8, 0}, {0, 8}, {100, 100}} {
		b.Set(p[0], p[1], true)
		if b.Get(p[0], p[1]) {
			t.Errorf("Get(%d, %d) = true, want false", p[0], p[1])
		}
	}
	for _, v := range b.Bits {
		if v != 0 {
			t.Fatal("out of bounds Set corrupted the bitmap")
		}
	}
}

func TestFillRectClipsAtEdges(t *testing.T) {
	b := mustNew(t, 8, 8)
	b.FillRect(-2, -2, 4, 4, true)

	// Only the 2x2 that overlaps the bitmap should be ink.
	for y := range 8 {
		for x := range 8 {
			want := x < 2 && y < 2
			if b.Get(x, y) != want {
				t.Fatalf("Get(%d, %d) = %v, want %v", x, y, b.Get(x, y), want)
			}
		}
	}
}

func TestInvert(t *testing.T) {
	b := mustNew(t, 8, 2)
	b.Set(0, 0, true)
	b.Invert(0, 0, 4, 1)

	if b.Get(0, 0) {
		t.Error("ink dot survived Invert")
	}
	for x := 1; x < 4; x++ {
		if !b.Get(x, 0) {
			t.Errorf("Get(%d, 0) = false, want true after Invert", x)
		}
	}
	if b.Get(4, 0) {
		t.Error("Invert leaked past its rectangle")
	}
	if b.Get(0, 1) {
		t.Error("Invert leaked onto the next row")
	}
}

func TestDrawCompositesInkOnly(t *testing.T) {
	// Overlapping objects must accumulate; a later object's blank areas must
	// not erase what an earlier one drew.
	dst := mustNew(t, 8, 8)
	dst.Set(0, 0, true)

	src := mustNew(t, 4, 4)
	src.Set(1, 1, true)

	dst.Draw(src, 0, 0)

	if !dst.Get(0, 0) {
		t.Error("Draw erased an existing ink dot")
	}
	if !dst.Get(1, 1) {
		t.Error("Draw did not copy the source ink dot")
	}
}

func TestDrawClipsAtDestinationEdge(t *testing.T) {
	dst := mustNew(t, 8, 8)
	src := mustNew(t, 4, 4)
	src.FillRect(0, 0, 4, 4, true)

	dst.Draw(src, 6, 6)

	if !dst.Get(7, 7) {
		t.Error("Draw did not reach the corner")
	}
	// Nothing should have wrapped onto another row.
	for x := range 6 {
		if dst.Get(x, 7) {
			t.Fatalf("Draw wrapped: Get(%d, 7) is ink", x)
		}
	}
}

func TestTSPLBitsInvertPolarity(t *testing.T) {
	// TSPL BITMAP uses 0 for a black dot, the opposite of our in-memory
	// convention. Verified on an XP-420B; see plan/research.md.
	b := mustNew(t, 8, 1)

	if got := b.TSPLBits(); got[0] != 0xFF {
		t.Errorf("blank row = %#02x, want 0xFF (no dots printed)", got[0])
	}

	b.FillRect(0, 0, 8, 1, true)
	if got := b.TSPLBits(); got[0] != 0x00 {
		t.Errorf("solid row = %#02x, want 0x00 (all dots black)", got[0])
	}
}

func TestTSPLBitsDoesNotAliasBits(t *testing.T) {
	b := mustNew(t, 8, 1)
	out := b.TSPLBits()
	b.Set(0, 0, true)

	if out[0] != 0xFF {
		t.Error("TSPLBits returned a view of Bits rather than a copy")
	}
}

func TestGray(t *testing.T) {
	b := mustNew(t, 2, 1)
	b.Set(0, 0, true)

	img := b.Gray()
	if got := img.GrayAt(0, 0).Y; got != 0x00 {
		t.Errorf("ink dot = %#02x, want 0x00 (black)", got)
	}
	if got := img.GrayAt(1, 0).Y; got != 0xFF {
		t.Errorf("blank dot = %#02x, want 0xFF (white)", got)
	}
}

func TestFromGrayThresholds(t *testing.T) {
	img := image.NewGray(image.Rect(0, 0, 4, 1))
	for x, v := range []uint8{0x00, 0x7F, 0x80, 0xFF} {
		img.SetGray(x, 0, color.Gray{Y: v})
	}

	b, err := raster.FromGray(img, 0x80)
	if err != nil {
		t.Fatalf("FromGray: %v", err)
	}

	// Strictly darker than the threshold becomes ink; the threshold itself
	// does not.
	for x, want := range []bool{true, true, false, false} {
		if b.Get(x, 0) != want {
			t.Errorf("Get(%d, 0) = %v, want %v", x, b.Get(x, 0), want)
		}
	}
}

func TestFromGrayHonoursNonZeroOrigin(t *testing.T) {
	// image.Gray from a sub-image has a non-zero Min, which is easy to ignore
	// and produces a silently offset render.
	full := image.NewGray(image.Rect(0, 0, 4, 4))
	full.SetGray(2, 2, color.Gray{Y: 0x00})

	sub := full.SubImage(image.Rect(2, 2, 4, 4)).(*image.Gray)

	b, err := raster.FromGray(sub, 0x80)
	if err != nil {
		t.Fatalf("FromGray: %v", err)
	}
	if b.Width != 2 || b.Height != 2 {
		t.Fatalf("size = %dx%d, want 2x2", b.Width, b.Height)
	}
	if !b.Get(0, 0) {
		t.Error("sub-image origin was not honoured")
	}
}

func TestPNGRejectsBadScale(t *testing.T) {
	b := mustNew(t, 4, 4)
	for _, scale := range []int{0, -1, raster.MaxPNGScale + 1} {
		if err := b.PNG(&bytes.Buffer{}, scale); err == nil {
			t.Errorf("PNG(scale=%d) succeeded, want error", scale)
		}
	}
}

func TestPNGScalesNearestNeighbour(t *testing.T) {
	b := mustNew(t, 2, 2)
	b.Set(0, 0, true)

	var buf bytes.Buffer
	if err := b.PNG(&buf, 3); err != nil {
		t.Fatalf("PNG: %v", err)
	}

	img, err := imagepng.Decode(&buf)
	if err != nil {
		t.Fatalf("decode: %v", err)
	}

	if got := img.Bounds(); got.Dx() != 6 || got.Dy() != 6 {
		t.Fatalf("size = %dx%d, want 6x6", got.Dx(), got.Dy())
	}

	// The single ink dot must become a hard-edged 3x3 block, with no
	// interpolation bleeding into its neighbours.
	for y := range 6 {
		for x := range 6 {
			r, g, bl, _ := img.At(x, y).RGBA()
			isBlack := r == 0 && g == 0 && bl == 0
			want := x < 3 && y < 3
			if isBlack != want {
				t.Fatalf("pixel (%d, %d) black = %v, want %v", x, y, isBlack, want)
			}
		}
	}
}

func TestPNGAtScaleOne(t *testing.T) {
	b := mustNew(t, 3, 3)
	b.Set(1, 1, true)

	var buf bytes.Buffer
	if err := b.PNG(&buf, 1); err != nil {
		t.Fatalf("PNG: %v", err)
	}

	img, err := imagepng.Decode(&buf)
	if err != nil {
		t.Fatalf("decode: %v", err)
	}
	if got := img.Bounds(); got.Dx() != 3 || got.Dy() != 3 {
		t.Fatalf("size = %dx%d, want 3x3", got.Dx(), got.Dy())
	}

	r, _, _, _ := img.At(1, 1).RGBA()
	if r != 0 {
		t.Error("ink dot did not survive scale 1")
	}
}

func TestPNGOfNonByteAlignedWidth(t *testing.T) {
	// A width that is not a multiple of 8 leaves padding bits in the last byte
	// of every row. They must not show up in the preview.
	b := mustNew(t, 5, 2)
	b.FillRect(0, 0, 5, 2, true)

	var buf bytes.Buffer
	if err := b.PNG(&buf, 1); err != nil {
		t.Fatalf("PNG: %v", err)
	}

	img, err := imagepng.Decode(&buf)
	if err != nil {
		t.Fatalf("decode: %v", err)
	}
	if got := img.Bounds().Dx(); got != 5 {
		t.Errorf("width = %d, want 5 (padding bits leaked)", got)
	}
}

// InkBounds is what alignment works on, so it has to be exact: a dot out puts
// every snapped object a dot out with it.
func TestInkBounds(t *testing.T) {
	tests := []struct {
		name       string
		draw       func(*raster.Bitmap)
		x, y, w, h int
	}{
		{
			name: "an empty bitmap has no opinion",
			draw: func(*raster.Bitmap) {},
		},
		{
			name: "a single dot is one by one",
			draw: func(b *raster.Bitmap) { b.Set(5, 7, true) },
			x:    5, y: 7, w: 1, h: 1,
		},
		{
			name: "a rectangle is itself",
			draw: func(b *raster.Bitmap) { b.FillRect(3, 4, 10, 6, true) },
			x:    3, y: 4, w: 10, h: 6,
		},
		{
			// The scan reads a byte at a time, so ink either side of a byte
			// boundary is the case that catches an off-by-one in the bit
			// arithmetic.
			name: "ink either side of a byte boundary",
			draw: func(b *raster.Bitmap) {
				b.Set(7, 0, true)
				b.Set(8, 0, true)
			},
			x: 7, y: 0, w: 2, h: 1,
		},
		{
			name: "two marks far apart span both",
			draw: func(b *raster.Bitmap) {
				b.Set(1, 1, true)
				b.Set(30, 20, true)
			},
			x: 1, y: 1, w: 30, h: 20,
		},
	}

	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			b, err := raster.New(40, 24)
			if err != nil {
				t.Fatalf("New: %v", err)
			}
			tt.draw(b)

			x, y, w, h := b.InkBounds()
			if x != tt.x || y != tt.y || w != tt.w || h != tt.h {
				t.Errorf("InkBounds() = %d,%d %dx%d, want %d,%d %dx%d",
					x, y, w, h, tt.x, tt.y, tt.w, tt.h)
			}
		})
	}
}

// The whole point: a barcode's box starts with a quiet zone, so the box and the
// bars are in different places and only one of them is worth aligning.
func TestBarcodeInkStartsInsideItsBox(t *testing.T) {
	code, err := raster.DrawBarcode(model.BarcodeProps{
		Symbology: model.Code128, Data: "1234", ModuleDots: 2, Font: "sans", SizePt: 8,
	}, 40, model.DefaultDPI, mustFontSet(t))
	if err != nil {
		t.Fatalf("DrawBarcode: %v", err)
	}

	inkX, _, inkW, _ := code.InkBounds()
	if inkX == 0 {
		t.Error("ink starts at the box edge; the quiet zone has gone missing")
	}
	if inkX+inkW > code.Width {
		t.Errorf("ink runs past the box: starts at %d, %d wide, box is %d", inkX, inkW, code.Width)
	}
	if code.Width-(inkX+inkW) != inkX {
		t.Errorf("quiet zones differ: %d before, %d after", inkX, code.Width-(inkX+inkW))
	}
}
