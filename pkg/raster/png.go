package raster

import (
	"fmt"
	"image"
	"image/color"
	"image/png"
	"io"
)

// monochrome is the two-entry palette every preview uses. A paletted PNG at one
// bit per pixel is a tenth the size of the equivalent grayscale image, which
// matters when the designer refetches the preview on every edit.
var monochrome = color.Palette{color.White, color.Black}

// MaxPNGScale bounds the preview magnification. A 4 inch label at 203 dpi is
// already 812 dots wide, so anything beyond this is a denial of service rather
// than a legible preview.
const MaxPNGScale = 16

// PNG writes the bitmap as a paletted PNG, magnified by an integer scale.
//
// Magnification is nearest-neighbour on purpose. The preview has to show what
// the thermal head will actually lay down, so a dot must stay a hard-edged
// square: smoothing it would promise the user a fidelity the printer cannot
// deliver, which is the whole failure mode raster-first exists to avoid.
func (b *Bitmap) PNG(w io.Writer, scale int) error {
	if scale < 1 || scale > MaxPNGScale {
		return fmt.Errorf("png scale must be 1-%d, got %d", MaxPNGScale, scale)
	}

	img := image.NewPaletted(image.Rect(0, 0, b.Width*scale, b.Height*scale), monochrome)
	for y := range b.Height {
		row := img.Pix[y*scale*img.Stride:]
		for x := range b.Width {
			if !b.Get(x, y) {
				continue
			}
			for i := range scale {
				row[x*scale+i] = 1
			}
		}

		// The remaining rows of this dot are identical, so copy rather than
		// re-running the inner loop.
		src := row[:img.Stride]
		for i := 1; i < scale; i++ {
			copy(img.Pix[(y*scale+i)*img.Stride:], src)
		}
	}

	if err := png.Encode(w, img); err != nil {
		return fmt.Errorf("encode png: %w", err)
	}
	return nil
}
