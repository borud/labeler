package raster_test

import (
	"bytes"
	"image"
	"image/color"
	"image/png"
	"os"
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

// TestDrawImageDecodesUploadFormats renders a black sample in every format the
// editor accepts. The samples are files rather than encoded here, because
// importing an encoder into this test would register its decoder too and hide a
// renderer that cannot read the format.
func TestDrawImageDecodesUploadFormats(t *testing.T) {
	for _, name := range []string{"black.png", "black.jpg", "black.gif", "black.webp"} {
		t.Run(name, func(t *testing.T) {
			data, err := os.ReadFile("testdata/" + name)
			if err != nil {
				t.Fatalf("read sample: %v", err)
			}

			props := model.ImageProps{Data: data, Fit: model.FitStretch}
			b, err := raster.DrawImage(props, 16, 16)
			if err != nil {
				t.Fatalf("DrawImage: %v", err)
			}
			if n, want := inkCount(b), 16*16; n != want {
				t.Errorf("black %s produced %d ink dots, want %d", name, n, want)
			}
		})
	}
}

// photoPNG returns a colour PNG with a transparent left half, large enough to
// need shrinking.
func photoPNG(t *testing.T, w, h int) []byte {
	t.Helper()

	img := image.NewNRGBA(image.Rect(0, 0, w, h))
	for y := range h {
		for x := range w {
			if x < w/2 {
				continue // transparent
			}
			img.SetNRGBA(x, y, color.NRGBA{R: 200, G: 30, B: 30, A: 255})
		}
	}

	var buf bytes.Buffer
	if err := png.Encode(&buf, img); err != nil {
		t.Fatalf("encode photo: %v", err)
	}
	return buf.Bytes()
}

func TestPrepareImageShrinksToTheLongestSide(t *testing.T) {
	prepared, err := raster.PrepareImage(photoPNG(t, 3000, 1500))
	if err != nil {
		t.Fatalf("PrepareImage: %v", err)
	}

	img, err := png.Decode(bytes.NewReader(prepared))
	if err != nil {
		t.Fatalf("decode prepared: %v", err)
	}
	if got := img.Bounds().Size(); got.X != raster.MaxSourceSide || got.Y != raster.MaxSourceSide/2 {
		t.Errorf("prepared size = %v, want %dx%d", got, raster.MaxSourceSide, raster.MaxSourceSide/2)
	}
	if _, ok := img.(*image.Gray); !ok {
		t.Errorf("prepared image is %T, want greyscale", img)
	}

	// The transparent half must come out as paper, not as black.
	if y := color.GrayModel.Convert(img.At(10, 10)).(color.Gray).Y; y < 250 {
		t.Errorf("transparent area is grey level %d, want white", y)
	}
	if !raster.Prepared(prepared) {
		t.Error("Prepared does not recognise its own output")
	}
}

func TestPrepareImageKeepsASmallImagesSize(t *testing.T) {
	data, err := os.ReadFile("testdata/black.jpg")
	if err != nil {
		t.Fatalf("read sample: %v", err)
	}

	prepared, err := raster.PrepareImage(data)
	if err != nil {
		t.Fatalf("PrepareImage: %v", err)
	}

	img, err := png.Decode(bytes.NewReader(prepared))
	if err != nil {
		t.Fatalf("decode prepared: %v", err)
	}
	if got := img.Bounds().Size(); got.X != 8 || got.Y != 8 {
		t.Errorf("prepared size = %v, want 8x8", got)
	}
}

func TestPreparedRejectsWhatStillNeedsWork(t *testing.T) {
	jpeg, err := os.ReadFile("testdata/black.jpg")
	if err != nil {
		t.Fatalf("read sample: %v", err)
	}
	if raster.Prepared(jpeg) {
		t.Error("a JPEG counts as prepared")
	}
	if raster.Prepared(photoPNG(t, 2000, 100)) {
		t.Error("an oversized PNG counts as prepared")
	}
}

var everyReduction = []model.DitherMode{
	model.DitherThreshold, model.DitherFloydSteinberg, model.DitherAtkinson,
	model.DitherStucki, model.DitherBayer4, model.DitherBayer8, model.DitherHalftone,
}

func coverage(t *testing.T, props model.ImageProps) float64 {
	t.Helper()

	b, err := raster.DrawImage(props, 96, 96)
	if err != nil {
		t.Fatalf("DrawImage(%s): %v", props.Dither, err)
	}
	return float64(inkCount(b)) / float64(96*96)
}

func TestEveryReductionKeepsMidGreyAtAboutHalf(t *testing.T) {
	grey := solidPNG(t, 8, 8, 0x80)

	for _, mode := range everyReduction {
		if mode == model.DitherThreshold {
			continue // a threshold has no half: it is all or nothing
		}
		t.Run(string(mode), func(t *testing.T) {
			c := coverage(t, model.ImageProps{Data: grey, Fit: model.FitStretch, Dither: mode})
			if c < 0.35 || c > 0.65 {
				t.Errorf("mid grey came out at %.0f%% ink, want about half", c*100)
			}
		})
	}
}

func TestEveryReductionInksDarkerGreyMore(t *testing.T) {
	light := solidPNG(t, 8, 8, 0xC0)
	dark := solidPNG(t, 8, 8, 0x40)

	for _, mode := range everyReduction {
		t.Run(string(mode), func(t *testing.T) {
			l := coverage(t, model.ImageProps{Data: light, Fit: model.FitStretch, Dither: mode})
			d := coverage(t, model.ImageProps{Data: dark, Fit: model.FitStretch, Dither: mode})
			if d <= l {
				t.Errorf("dark grey %.0f%% ink, light grey %.0f%%: darker must mean more ink", d*100, l*100)
			}
		})
	}
}

func TestToneAdjustmentsMoveCoverage(t *testing.T) {
	grey := solidPNG(t, 8, 8, 0x80)
	base := model.ImageProps{Data: grey, Fit: model.FitStretch, Dither: model.DitherFloydSteinberg}
	plain := coverage(t, base)

	tests := []struct {
		name    string
		patch   func(*model.ImageProps)
		lighter bool
	}{
		{"brightness up", func(p *model.ImageProps) { p.Brightness = 50 }, true},
		{"brightness down", func(p *model.ImageProps) { p.Brightness = -50 }, false},
		{"gamma up", func(p *model.ImageProps) { p.Gamma = 2 }, true},
		{"gamma down", func(p *model.ImageProps) { p.Gamma = 0.5 }, false},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			props := base
			tt.patch(&props)
			c := coverage(t, props)
			if tt.lighter && c >= plain {
				t.Errorf("%.0f%% ink, want less than the unadjusted %.0f%%", c*100, plain*100)
			}
			if !tt.lighter && c <= plain {
				t.Errorf("%.0f%% ink, want more than the unadjusted %.0f%%", c*100, plain*100)
			}
		})
	}
}

func TestFullContrastTurnsGreyIntoAThreshold(t *testing.T) {
	// Contrast at its maximum doubles the distance from mid grey, so a light
	// grey becomes white and prints nothing, even when diffused.
	props := model.ImageProps{
		Data: solidPNG(t, 8, 8, 0xE0), Fit: model.FitStretch,
		Dither: model.DitherFloydSteinberg, Contrast: 100,
	}
	if c := coverage(t, props); c != 0 {
		t.Errorf("light grey at full contrast came out at %.0f%% ink, want none", c*100)
	}
}

func TestAnUnknownReductionIsAnError(t *testing.T) {
	props := model.ImageProps{Data: solidPNG(t, 8, 8, 0x80), Fit: model.FitStretch, Dither: "sepia"}
	if _, err := raster.DrawImage(props, 16, 16); err == nil {
		t.Error("an unknown dither mode rendered without complaint")
	}
}
