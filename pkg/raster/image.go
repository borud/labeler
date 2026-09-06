package raster

import (
	"bytes"
	"fmt"
	"image"
	"image/color"
	stddraw "image/draw"

	xdraw "golang.org/x/image/draw"

	"github.com/borud/labeler/pkg/model"
)

// DefaultImageThreshold is the grey level at which a pixel becomes a dot when
// no threshold is given.
const DefaultImageThreshold = 0x80

// ditherPalette is the two-colour palette the diffusion dither targets.
var ditherPalette = color.Palette{color.Black, color.White}

// DrawImage scales a source image into a box and reduces it to dots.
//
// Reduction happens after scaling, never before: dithering and then resampling
// would blend the dither pattern back into grey and produce a muddy, blotchy
// result, which is the usual reason logos look bad on thermal printers.
func DrawImage(props model.ImageProps, boxW, boxH int) (*Bitmap, error) {
	if boxW <= 0 || boxH <= 0 {
		return nil, fmt.Errorf("image box must be positive, got %dx%d dots", boxW, boxH)
	}
	if len(props.Data) == 0 {
		return nil, fmt.Errorf("image has no data")
	}

	src, _, err := image.Decode(bytes.NewReader(props.Data))
	if err != nil {
		return nil, fmt.Errorf("decode image: %w", err)
	}

	scaled := scaleToBox(src, boxW, boxH, props.Fit)

	b, err := reduce(scaled, props.Dither, props.Threshold)
	if err != nil {
		return nil, err
	}

	if props.Invert {
		b.Invert(0, 0, b.Width, b.Height)
	}
	return b, nil
}

// scaleToBox resamples the source into a box-sized RGBA image according to the
// fit mode, on a white ground so that transparent areas do not print.
func scaleToBox(src image.Image, boxW, boxH int, fit model.ImageFit) *image.RGBA {
	dst := image.NewRGBA(image.Rect(0, 0, boxW, boxH))
	stddraw.Draw(dst, dst.Bounds(), image.NewUniform(color.White), image.Point{}, stddraw.Src)

	target := fitRect(src.Bounds(), boxW, boxH, fit)

	// CatmullRom costs more than the alternatives but this runs once per
	// render, and a sharper downscale survives the one-bit reduction much
	// better than a blurry one.
	xdraw.CatmullRom.Scale(dst, target, src, src.Bounds(), xdraw.Over, nil)
	return dst
}

// fitRect returns the destination rectangle for the scaled image.
func fitRect(src image.Rectangle, boxW, boxH int, fit model.ImageFit) image.Rectangle {
	full := image.Rect(0, 0, boxW, boxH)
	if fit == model.FitStretch {
		return full
	}
	if src.Dx() == 0 || src.Dy() == 0 {
		return full
	}

	scaleX := float64(boxW) / float64(src.Dx())
	scaleY := float64(boxH) / float64(src.Dy())

	scale := min(scaleX, scaleY)
	if fit == model.FitCover {
		scale = max(scaleX, scaleY)
	}

	w := int(float64(src.Dx())*scale + 0.5)
	h := int(float64(src.Dy())*scale + 0.5)

	// Centre it. For cover this pushes the overflow off both edges evenly,
	// which is what makes a cropped image look deliberate rather than shifted.
	x := (boxW - w) / 2
	y := (boxH - h) / 2
	return image.Rect(x, y, x+w, y+h)
}

// reduce turns a continuous-tone image into dots.
func reduce(src image.Image, mode model.DitherMode, threshold uint8) (*Bitmap, error) {
	if mode == model.DitherFloydSteinberg {
		return diffuse(src)
	}

	if threshold == 0 {
		threshold = DefaultImageThreshold
	}

	bounds := src.Bounds()
	gray := image.NewGray(bounds)
	stddraw.Draw(gray, bounds, src, bounds.Min, stddraw.Src)
	return FromGray(gray, threshold)
}

// diffuse applies Floyd-Steinberg error diffusion, which is what photographs
// need: a hard threshold turns a face into two flat blobs.
func diffuse(src image.Image) (*Bitmap, error) {
	bounds := src.Bounds()

	paletted := image.NewPaletted(bounds, ditherPalette)
	stddraw.FloydSteinberg.Draw(paletted, bounds, src, bounds.Min)

	b, err := New(bounds.Dx(), bounds.Dy())
	if err != nil {
		return nil, err
	}

	for y := range b.Height {
		for x := range b.Width {
			// Index 0 is black in ditherPalette, and black is ink.
			if paletted.ColorIndexAt(bounds.Min.X+x, bounds.Min.Y+y) == 0 {
				b.Set(x, y, true)
			}
		}
	}
	return b, nil
}
