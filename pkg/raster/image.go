package raster

import (
	"bytes"
	"fmt"
	"image"
	"image/color"
	stddraw "image/draw"

	// The formats an image object can be uploaded in. image.Decode only knows
	// the ones whose packages are linked in, and the editor offers all four.

	// GIF uploads.
	_ "image/gif"
	// JPEG uploads.
	_ "image/jpeg"

	"image/png"

	xdraw "golang.org/x/image/draw"
	// WebP uploads.
	_ "golang.org/x/image/webp"

	"github.com/borud/labeler/pkg/model"
)

// MaxSourceSide is the longest side, in pixels, an image is kept at once it has
// been added to a label.
//
// The print head is 864 dots across and most labels are well under half that,
// so nothing larger can show on paper. A phone photograph is 4032 pixels on its
// long side; decoding and resampling that on every edit took 2.6 seconds a
// render on a Raspberry Pi 4 and sent megabytes to the server each time. 1200
// leaves room to scale an image up to the full head width and a little over.
const MaxSourceSide = 1200

// DefaultImageThreshold is the grey level at which a pixel becomes a dot when
// no threshold is given.
const DefaultImageThreshold = 0x80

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

	b, err := reduce(adjustTone(scaled, props), props)
	if err != nil {
		return nil, err
	}

	if props.Invert {
		b.Invert(0, 0, b.Width, b.Height)
	}
	return b, nil
}

// PrepareImage turns an uploaded image into what a label keeps: greyscale, on
// white where it was transparent, no larger than MaxSourceSide on its longest
// side, and PNG encoded.
//
// Greyscale because the printer has no colour and a grey PNG is a third the
// size of a colour one; white because a transparent area should print as
// paper, not as whatever colour the transparent pixels happen to carry.
func PrepareImage(data []byte) ([]byte, error) {
	src, _, err := image.Decode(bytes.NewReader(data))
	if err != nil {
		return nil, fmt.Errorf("decode image: %w", err)
	}

	w, h := src.Bounds().Dx(), src.Bounds().Dy()
	if w <= 0 || h <= 0 {
		return nil, fmt.Errorf("image has no pixels")
	}

	scale := min(1, float64(MaxSourceSide)/float64(max(w, h)))
	dw, dh := max(1, int(float64(w)*scale+0.5)), max(1, int(float64(h)*scale+0.5))

	flat := image.NewRGBA(image.Rect(0, 0, dw, dh))
	stddraw.Draw(flat, flat.Bounds(), image.NewUniform(color.White), image.Point{}, stddraw.Src)
	xdraw.CatmullRom.Scale(flat, flat.Bounds(), src, src.Bounds(), xdraw.Over, nil)

	gray := image.NewGray(flat.Bounds())
	stddraw.Draw(gray, gray.Bounds(), flat, image.Point{}, stddraw.Src)

	var out bytes.Buffer
	if err := png.Encode(&out, gray); err != nil {
		return nil, fmt.Errorf("encode image: %w", err)
	}
	return out.Bytes(), nil
}

// Prepared reports whether data is already what PrepareImage produces, as far
// as can be told without decoding it: a PNG within MaxSourceSide. It reads the
// header only, so checking every image on every save costs next to nothing.
func Prepared(data []byte) bool {
	cfg, format, err := image.DecodeConfig(bytes.NewReader(data))
	if err != nil {
		return false
	}
	return format == "png" && max(cfg.Width, cfg.Height) <= MaxSourceSide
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
