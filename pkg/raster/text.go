package raster

import (
	"fmt"
	"image"
	"image/color"
	"image/draw"
	"strings"

	"golang.org/x/image/font"
	"golang.org/x/image/math/fixed"

	"github.com/borud/labeler/pkg/model"
)

// Thresholds at which an antialiased glyph pixel becomes a printed dot.
//
// The font rasterizer produces coverage, but a thermal dot is burned or it is
// not, so the greys have to resolve one way or the other. Where that line falls
// is the single largest influence on how smooth text looks: a higher threshold
// inks the partly covered dots along a curve, which fills the ragged edge in and
// reads as smoother and more solid. Too high and the counters of small letters
// close up.
const (
	thresholdCrisp  = 0x80
	thresholdNormal = 0x98
	thresholdSmooth = 0xB0
)

// renderSettings are the rasterizer settings for a smoothing choice.
//
// Hinting snaps outlines to the dot grid. That keeps stems an even weight, and
// at very small sizes it is what stops a stem falling between two dots and
// vanishing — but it also flattens curves, which is exactly what the smooth
// setting is trying to avoid.
func renderSettings(smoothing model.TextSmoothing) (font.Hinting, uint8) {
	switch smoothing {
	case model.SmoothingCrisp:
		return font.HintingFull, thresholdCrisp
	case model.SmoothingSmooth:
		return font.HintingNone, thresholdSmooth
	}
	return font.HintingFull, thresholdNormal
}

// minFitSizePt bounds the shrink-to-fit search.
//
// A capital letter at 6 pt is about eleven dots tall at 203 dpi, which is
// already at the edge of what survives a thermal head. Shrinking further to
// make text fit produces something nobody can read, and text that visibly
// overflows its box is more useful than a smudge that looks deliberate.
const minFitSizePt = 6

// TextLayout is the result of fitting a string into a box: the lines to draw,
// the face to draw them with, and the space they occupy.
type TextLayout struct {
	Lines []string
	// Face is the resolved face. The caller owns it and must close it.
	Face font.Face
	// SizePt is the size actually used, which is smaller than requested when
	// shrink-to-fit had to intervene.
	SizePt float64
	// Width and Height are the ink extent in dots.
	Width  int
	Height int
	// LineHeight is the baseline-to-baseline distance in dots.
	LineHeight int
	// Ascent is the distance from the top of the first line to its baseline.
	Ascent int
}

// LayoutText fits text into a box, wrapping and shrinking as the properties
// ask, and returns the resulting layout.
//
// The caller must close the returned Face.
func LayoutText(props model.TextProps, boxW, boxH, dpi int, fonts *FontSet) (*TextLayout, error) {
	if props.SizePt <= 0 {
		return nil, fmt.Errorf("text size must be positive, got %g pt", props.SizePt)
	}

	layout, err := layoutAt(props, boxW, dpi, fonts, props.SizePt)
	if err != nil {
		return nil, err
	}
	if !props.Fit || layout.fitsIn(boxW, boxH) {
		return layout, nil
	}

	// Shrink to fit. Whole points are the granularity a user can perceive and
	// reason about, and a linear walk down from the requested size is easier to
	// follow than a binary search over a monotone-but-not-obviously-so
	// predicate.
	//
	// When nothing fits, the smallest size tried is kept rather than the one
	// asked for. Shrinking as far as is useful and then overflowing a little is
	// closer to what "shrink to fit" was asked to do than not shrinking at all
	// and overflowing a lot.
	var smallest *TextLayout

	for size := props.SizePt - 1; size >= minFitSizePt; size-- {
		candidate, err := layoutAt(props, boxW, dpi, fonts, size)
		if err != nil {
			closeLayout(smallest)
			return nil, err
		}
		if candidate.fitsIn(boxW, boxH) {
			layout.Face.Close()
			closeLayout(smallest)
			return candidate, nil
		}

		closeLayout(smallest)
		smallest = candidate
	}

	if smallest != nil {
		layout.Face.Close()
		return smallest, nil
	}
	return layout, nil
}

func closeLayout(l *TextLayout) {
	if l != nil {
		l.Face.Close()
	}
}

// layoutAt lays the text out at one specific size. Only the box width matters
// here: it bounds wrapping. The height is checked afterwards by fitsIn.
func layoutAt(props model.TextProps, boxW, dpi int, fonts *FontSet, sizePt float64) (*TextLayout, error) {
	hinting, _ := renderSettings(props.Smoothing)

	face, err := fonts.Face(props.Font, props.Bold, props.Italic, sizePt, dpi, hinting)
	if err != nil {
		return nil, err
	}

	lines := splitLines(props.Content)
	if props.Wrap && boxW > 0 {
		lines = wrapLines(lines, face, boxW)
	}

	metrics := face.Metrics()
	lineHeight := metrics.Height.Ceil() + int(props.LineSpacing)
	if lineHeight < 1 {
		lineHeight = 1
	}

	width := 0
	for _, line := range lines {
		if w := font.MeasureString(face, line).Ceil(); w > width {
			width = w
		}
	}

	return &TextLayout{
		Lines:      lines,
		Face:       face,
		SizePt:     sizePt,
		Width:      width,
		Height:     lineHeight * len(lines),
		LineHeight: lineHeight,
		Ascent:     metrics.Ascent.Ceil(),
	}, nil
}

// fitsIn reports whether the layout stays inside a box. A zero or negative
// dimension means unconstrained.
func (l *TextLayout) fitsIn(boxW, boxH int) bool {
	if boxW > 0 && l.Width > boxW {
		return false
	}
	if boxH > 0 && l.Height > boxH {
		return false
	}
	return true
}

// splitLines breaks content on explicit line breaks, normalising CRLF.
func splitLines(content string) []string {
	content = strings.ReplaceAll(content, "\r\n", "\n")
	content = strings.ReplaceAll(content, "\r", "\n")
	return strings.Split(content, "\n")
}

// wrapLines greedily wraps each line to a maximum width in dots.
//
// A word longer than the box is left to overflow rather than being broken
// mid-word: a part number split across two lines is worse than one that runs
// past its box, and the overflow is visible in the preview.
func wrapLines(lines []string, face font.Face, maxWidth int) []string {
	out := make([]string, 0, len(lines))

	for _, line := range lines {
		words := strings.Fields(line)
		if len(words) == 0 {
			out = append(out, "")
			continue
		}

		current := words[0]
		for _, word := range words[1:] {
			candidate := current + " " + word
			if font.MeasureString(face, candidate).Ceil() <= maxWidth {
				current = candidate
				continue
			}
			out = append(out, current)
			current = word
		}
		out = append(out, current)
	}
	return out
}

// DrawText renders text into a new bitmap of the given box size.
//
// Glyphs are rasterized with antialiasing and then thresholded, because that is
// how a font rasterizer decides which dots a stem covers. Asking for no
// antialiasing would place stems by rounding their outlines instead, which at
// this resolution loses more than it gains.
func DrawText(props model.TextProps, boxW, boxH, dpi int, fonts *FontSet) (*Bitmap, error) {
	if boxW <= 0 || boxH <= 0 {
		return nil, fmt.Errorf("text box must be positive, got %dx%d dots", boxW, boxH)
	}

	layout, err := LayoutText(props, boxW, boxH, dpi, fonts)
	if err != nil {
		return nil, err
	}
	defer layout.Face.Close()

	gray := image.NewGray(image.Rect(0, 0, boxW, boxH))
	draw.Draw(gray, gray.Bounds(), image.NewUniform(color.Gray{Y: 0xFF}), image.Point{}, draw.Src)

	drawer := &font.Drawer{
		Dst:  gray,
		Src:  image.NewUniform(color.Gray{Y: 0x00}),
		Face: layout.Face,
	}

	baseline := verticalOffset(props.VAlign, layout, boxH) + layout.Ascent
	for _, line := range layout.Lines {
		drawer.Dot = fixed.P(horizontalOffset(props.Align, font.MeasureString(layout.Face, line).Ceil(), boxW), baseline)
		drawer.DrawString(line)
		baseline += layout.LineHeight
	}

	_, threshold := renderSettings(props.Smoothing)

	b, err := FromGray(gray, threshold)
	if err != nil {
		return nil, err
	}

	if props.Invert {
		b.Invert(0, 0, boxW, boxH)
	}
	return b, nil
}

// horizontalOffset returns the x position of a line of the given width.
func horizontalOffset(align model.Align, lineWidth, boxW int) int {
	switch align {
	case model.AlignCenter:
		return (boxW - lineWidth) / 2
	case model.AlignRight:
		return boxW - lineWidth
	}
	return 0
}

// verticalOffset returns the y position of the top of the text block.
func verticalOffset(valign model.VAlign, layout *TextLayout, boxH int) int {
	switch valign {
	case model.VAlignMiddle:
		return (boxH - layout.Height) / 2
	case model.VAlignBottom:
		return boxH - layout.Height
	}
	return 0
}
