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

// gradientPNG returns a PNG with a smooth left-to-right ramp, which is the case
// that distinguishes a hard threshold from error diffusion.
func gradientPNG(t *testing.T, w, h int) []byte {
	t.Helper()

	img := image.NewGray(image.Rect(0, 0, w, h))
	for y := range h {
		for x := range w {
			img.SetGray(x, y, color.Gray{Y: uint8(x * 255 / max(w-1, 1))})
		}
	}

	var buf bytes.Buffer
	if err := png.Encode(&buf, img); err != nil {
		t.Fatalf("encode gradient: %v", err)
	}
	return buf.Bytes()
}

// solidPNG returns a PNG filled with one grey level.
func solidPNG(t *testing.T, w, h int, level uint8) []byte {
	t.Helper()

	img := image.NewGray(image.Rect(0, 0, w, h))
	for y := range h {
		for x := range w {
			img.SetGray(x, y, color.Gray{Y: level})
		}
	}

	var buf bytes.Buffer
	if err := png.Encode(&buf, img); err != nil {
		t.Fatalf("encode solid: %v", err)
	}
	return buf.Bytes()
}

func TestDrawImageFillsItsBox(t *testing.T) {
	props := model.ImageProps{Data: solidPNG(t, 8, 8, 0x00), Fit: model.FitStretch}

	b, err := raster.DrawImage(props, 40, 20)
	if err != nil {
		t.Fatalf("DrawImage: %v", err)
	}
	if b.Width != 40 || b.Height != 20 {
		t.Fatalf("bitmap is %dx%d, want 40x20", b.Width, b.Height)
	}
	if n, want := inkCount(b), 40*20; n != want {
		t.Errorf("black image produced %d ink dots, want %d", n, want)
	}
}

func TestDrawImageWhiteProducesNoInk(t *testing.T) {
	props := model.ImageProps{Data: solidPNG(t, 8, 8, 0xFF), Fit: model.FitStretch}

	b, err := raster.DrawImage(props, 20, 20)
	if err != nil {
		t.Fatalf("DrawImage: %v", err)
	}
	if n := inkCount(b); n != 0 {
		t.Errorf("white image produced %d ink dots", n)
	}
}

func TestImageFitContainLeavesMargins(t *testing.T) {
	// A square source in a wide box must be letterboxed, not stretched.
	props := model.ImageProps{Data: solidPNG(t, 10, 10, 0x00), Fit: model.FitContain}

	b, err := raster.DrawImage(props, 80, 20)
	if err != nil {
		t.Fatalf("DrawImage: %v", err)
	}

	x0, _, x1, _, ok := inkBounds(b)
	if !ok {
		t.Fatal("nothing was drawn")
	}
	if x0 == 0 || x1 == b.Width-1 {
		t.Errorf("contain filled the full width (ink spans %d..%d of %d)", x0, x1, b.Width)
	}

	// And it should be centred.
	if leftMargin, rightMargin := x0, b.Width-1-x1; abs(leftMargin-rightMargin) > 1 {
		t.Errorf("margins are %d and %d, want them balanced", leftMargin, rightMargin)
	}
}

func TestImageFitCoverFillsTheBox(t *testing.T) {
	props := model.ImageProps{Data: solidPNG(t, 10, 10, 0x00), Fit: model.FitCover}

	b, err := raster.DrawImage(props, 80, 20)
	if err != nil {
		t.Fatalf("DrawImage: %v", err)
	}
	if n, want := inkCount(b), 80*20; n != want {
		t.Errorf("cover produced %d ink dots, want the full %d", n, want)
	}
}

func TestImageFitStretchFillsTheBox(t *testing.T) {
	props := model.ImageProps{Data: solidPNG(t, 10, 10, 0x00), Fit: model.FitStretch}

	b, err := raster.DrawImage(props, 80, 20)
	if err != nil {
		t.Fatalf("DrawImage: %v", err)
	}
	if n, want := inkCount(b), 80*20; n != want {
		t.Errorf("stretch produced %d ink dots, want the full %d", n, want)
	}
}

func TestThresholdSplitsAGradientInHalf(t *testing.T) {
	props := model.ImageProps{
		Data:   gradientPNG(t, 64, 8),
		Fit:    model.FitStretch,
		Dither: model.DitherThreshold,
	}

	b, err := raster.DrawImage(props, 64, 8)
	if err != nil {
		t.Fatalf("DrawImage: %v", err)
	}

	// A hard threshold gives two flat blocks: dark on the left, blank on the
	// right, with every row identical.
	for y := 1; y < b.Height; y++ {
		for x := range b.Width {
			if b.Get(x, y) != b.Get(x, 0) {
				t.Fatalf("threshold produced varying rows at (%d, %d)", x, y)
			}
		}
	}
	if !b.Get(0, 0) || b.Get(b.Width-1, 0) {
		t.Error("the gradient did not split dark-to-light")
	}
}

func TestDitherVariesWithinARow(t *testing.T) {
	// Error diffusion is what photographs need: a hard threshold turns a face
	// into two flat blobs. The signature is that rows stop being identical.
	props := model.ImageProps{
		Data:   gradientPNG(t, 64, 8),
		Fit:    model.FitStretch,
		Dither: model.DitherFloydSteinberg,
	}

	b, err := raster.DrawImage(props, 64, 8)
	if err != nil {
		t.Fatalf("DrawImage: %v", err)
	}

	differs := false
	for y := 1; y < b.Height && !differs; y++ {
		for x := range b.Width {
			if b.Get(x, y) != b.Get(x, 0) {
				differs = true
				break
			}
		}
	}
	if !differs {
		t.Error("diffusion produced identical rows, so it did not diffuse")
	}
}

func TestDitherPreservesMidGrey(t *testing.T) {
	// Half grey should come out roughly half covered. A polarity mistake shows
	// up here as all or nothing.
	props := model.ImageProps{
		Data:   solidPNG(t, 32, 32, 0x80),
		Fit:    model.FitStretch,
		Dither: model.DitherFloydSteinberg,
	}

	b, err := raster.DrawImage(props, 32, 32)
	if err != nil {
		t.Fatalf("DrawImage: %v", err)
	}

	coverage := float64(inkCount(b)) / float64(b.Width*b.Height)
	if coverage < 0.3 || coverage > 0.7 {
		t.Errorf("mid grey dithered to %.0f%% coverage, want roughly half", coverage*100)
	}
}

func TestImageThresholdIsHonoured(t *testing.T) {
	// A light grey is ink only if the threshold is above it.
	data := solidPNG(t, 8, 8, 0xC0)

	dark, err := raster.DrawImage(model.ImageProps{Data: data, Fit: model.FitStretch, Threshold: 0xE0}, 16, 16)
	if err != nil {
		t.Fatalf("DrawImage: %v", err)
	}
	light, err := raster.DrawImage(model.ImageProps{Data: data, Fit: model.FitStretch, Threshold: 0x40}, 16, 16)
	if err != nil {
		t.Fatalf("DrawImage: %v", err)
	}

	if inkCount(dark) == 0 {
		t.Error("a high threshold should have made the grey print")
	}
	if inkCount(light) != 0 {
		t.Error("a low threshold should have left the grey blank")
	}
}

func TestImageInvert(t *testing.T) {
	props := model.ImageProps{Data: solidPNG(t, 8, 8, 0xFF), Fit: model.FitStretch, Invert: true}

	b, err := raster.DrawImage(props, 16, 16)
	if err != nil {
		t.Fatalf("DrawImage: %v", err)
	}
	if n, want := inkCount(b), 16*16; n != want {
		t.Errorf("inverted white produced %d ink dots, want %d", n, want)
	}
}

func TestDrawImageRejectsBadInput(t *testing.T) {
	tests := []struct {
		name  string
		props model.ImageProps
		w, h  int
	}{
		{"no data", model.ImageProps{}, 20, 20},
		{"not an image", model.ImageProps{Data: []byte("nonsense")}, 20, 20},
		{"zero width", model.ImageProps{Data: solidPNG(t, 4, 4, 0)}, 0, 20},
		{"zero height", model.ImageProps{Data: solidPNG(t, 4, 4, 0)}, 20, 0},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			if _, err := raster.DrawImage(tt.props, tt.w, tt.h); err == nil {
				t.Error("DrawImage succeeded, want error")
			}
		})
	}
}

func abs(n int) int {
	if n < 0 {
		return -n
	}
	return n
}
