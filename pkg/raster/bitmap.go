// Package raster renders a label document to the one-bit-per-dot bitmap that
// the printer's thermal head consumes.
//
// This is the heart of the "raster-first" approach: the same bitmap is both the
// preview shown in the designer and the payload of the TSPL BITMAP command, so
// what the user sees is what the printer prints, by construction rather than by
// two implementations agreeing.
package raster

import (
	"fmt"
	"image"
	"image/color"
)

// Bitmap is a one-bit-per-dot image.
//
// A set bit means ink — a black dot. This is the opposite of TSPL's BITMAP
// command, which uses 0 for a black dot, but it makes the zero value a blank
// label instead of a solid black one. TSPLBits does the inversion at the wire
// boundary, which is the only place the printer's convention matters.
//
// Bits are packed MSB first: x=0 is bit 7 of the first byte in the row.
type Bitmap struct {
	Width  int
	Height int
	// Stride is the number of bytes per row, ceil(Width/8). Bits past Width in
	// the final byte of a row are padding and always clear.
	Stride int
	Bits   []byte
}

// New returns a blank bitmap of the given size in dots.
func New(width, height int) (*Bitmap, error) {
	if width <= 0 || height <= 0 {
		return nil, fmt.Errorf("bitmap size must be positive, got %dx%d", width, height)
	}

	stride := (width + 7) / 8
	return &Bitmap{
		Width:  width,
		Height: height,
		Stride: stride,
		Bits:   make([]byte, stride*height),
	}, nil
}

// Set turns the dot at (x, y) on or off. Coordinates outside the bitmap are
// silently ignored, so drawing operations can run off the edge of the label the
// way the printer clips them.
func (b *Bitmap) Set(x, y int, ink bool) {
	if x < 0 || y < 0 || x >= b.Width || y >= b.Height {
		return
	}

	i := y*b.Stride + x/8
	mask := byte(0x80 >> (x % 8))
	if ink {
		b.Bits[i] |= mask
		return
	}
	b.Bits[i] &^= mask
}

// Get reports whether the dot at (x, y) is ink. Coordinates outside the bitmap
// read as blank.
func (b *Bitmap) Get(x, y int) bool {
	if x < 0 || y < 0 || x >= b.Width || y >= b.Height {
		return false
	}
	return b.Bits[y*b.Stride+x/8]&(0x80>>(x%8)) != 0
}

// InkBounds returns the smallest rectangle containing every set dot.
//
// This is where the object's marks actually are, which is not where its box is.
// A barcode's box begins with a quiet zone the specification requires, a QR
// code's with four clear modules, and a line of text with the leading above its
// ascenders. Aligning boxes therefore does not align what anyone can see: two
// symbols whose boxes share a grid column have their first bar and their first
// module in different places.
//
// A bitmap with no ink at all reports a zero-width rectangle at the origin,
// which callers treat as "no opinion" and fall back to the box.
//
// The scan is a byte at a time on the outer edges and only descends to bits
// once a row or column is known to carry ink, so a mostly blank object costs
// about one pass over its bytes.
func (b *Bitmap) InkBounds() (x, y, w, h int) {
	minX, minY := b.Width, b.Height
	maxX, maxY := -1, -1

	for row := 0; row < b.Height; row++ {
		start := row * b.Stride
		line := b.Bits[start : start+b.Stride]

		first, last := -1, -1
		for i, chunk := range line {
			if chunk == 0 {
				continue
			}
			if first < 0 {
				first = i*8 + leadingZeros(chunk)
			}
			last = i*8 + 7 - trailingZeros(chunk)
		}
		if first < 0 {
			continue
		}

		if row < minY {
			minY = row
		}
		maxY = row
		if first < minX {
			minX = first
		}
		if last > maxX {
			maxX = last
		}
	}

	if maxX < 0 {
		return 0, 0, 0, 0
	}
	return minX, minY, maxX - minX + 1, maxY - minY + 1
}

func leadingZeros(chunk byte) int {
	for i := 0; i < 8; i++ {
		if chunk&(0x80>>i) != 0 {
			return i
		}
	}
	return 8
}

func trailingZeros(chunk byte) int {
	for i := 0; i < 8; i++ {
		if chunk&(1<<i) != 0 {
			return i
		}
	}
	return 8
}

// FillRect sets or clears every dot in a rectangle, clipped to the bitmap.
func (b *Bitmap) FillRect(x, y, w, h int, ink bool) {
	for dy := y; dy < y+h; dy++ {
		for dx := x; dx < x+w; dx++ {
			b.Set(dx, dy, ink)
		}
	}
}

// Invert flips every dot in a rectangle, the way TSPL's REVERSE command does.
func (b *Bitmap) Invert(x, y, w, h int) {
	for dy := y; dy < y+h; dy++ {
		for dx := x; dx < x+w; dx++ {
			b.Set(dx, dy, !b.Get(dx, dy))
		}
	}
}

// Clear blanks the whole bitmap.
func (b *Bitmap) Clear() {
	clear(b.Bits)
}

// Draw composites src onto b with its top-left corner at (x, y). Only ink dots
// are copied, so overlapping objects accumulate rather than erasing each other.
func (b *Bitmap) Draw(src *Bitmap, x, y int) {
	for sy := range src.Height {
		for sx := range src.Width {
			if src.Get(sx, sy) {
				b.Set(x+sx, y+sy, true)
			}
		}
	}
}

// DrawOpaque composites src onto b, replacing the destination rather than
// adding to it. Used by objects that own their whole bounding box, where blank
// areas are part of the design rather than absence of one.
func (b *Bitmap) DrawOpaque(src *Bitmap, x, y int) {
	for sy := range src.Height {
		for sx := range src.Width {
			b.Set(x+sx, y+sy, src.Get(sx, sy))
		}
	}
}

// drawWithin composites src onto b opaquely, but only where footprint is set.
// A rotated opaque object owns the turned rectangle it covers, not the corners
// of the bounding box around it.
func (b *Bitmap) drawWithin(src, footprint *Bitmap, x, y int) {
	for sy := range src.Height {
		for sx := range src.Width {
			if footprint.Get(sx, sy) {
				b.Set(x+sx, y+sy, src.Get(sx, sy))
			}
		}
	}
}

// TSPLBits returns the bitmap in the polarity the TSPL BITMAP command expects,
// where a clear bit is a black dot. Padding bits past the end of each row are
// set, so they print as nothing.
//
// The polarity was verified on an XP-420B by printing a block whose left half
// was 0x00 and right half 0xFF; the left half came out black. See
// plan/research.md.
func (b *Bitmap) TSPLBits() []byte {
	out := make([]byte, len(b.Bits))
	for i, v := range b.Bits {
		out[i] = ^v
	}
	return out
}

// Gray renders the bitmap as an 8-bit grayscale image, with ink as black. Used
// for PNG export and for comparing against golden images in tests.
func (b *Bitmap) Gray() *image.Gray {
	img := image.NewGray(image.Rect(0, 0, b.Width, b.Height))
	for y := range b.Height {
		for x := range b.Width {
			v := byte(0xFF)
			if b.Get(x, y) {
				v = 0x00
			}
			img.SetGray(x, y, color.Gray{Y: v})
		}
	}
	return img
}

// FromGray thresholds a grayscale image into a bitmap. Pixels darker than
// threshold become ink.
//
// There is no antialiasing to preserve: a thermal dot is either burned or not,
// so any grey in the source has to resolve to one or the other here rather than
// producing a preview that promises detail the printer cannot deliver.
func FromGray(img *image.Gray, threshold uint8) (*Bitmap, error) {
	bounds := img.Bounds()

	b, err := New(bounds.Dx(), bounds.Dy())
	if err != nil {
		return nil, err
	}

	for y := range b.Height {
		for x := range b.Width {
			if img.GrayAt(bounds.Min.X+x, bounds.Min.Y+y).Y < threshold {
				b.Set(x, y, true)
			}
		}
	}
	return b, nil
}
