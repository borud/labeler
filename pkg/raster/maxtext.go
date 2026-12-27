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

// The size search for text set as large as it will go.
//
// Sizes are searched in quarter points: finer than anyone can see on a label,
// and coarse enough that the search is a dozen face constructions rather than
// hundreds. The floor is where the search gives up and lets the text overflow
// instead; a word that does not fit at 2 pt is not going to be read anyway, and
// showing it clipped says so more plainly than an error would.
const (
	maxTextSteps   = 4
	maxTextFloorPt = 2
)

// MaxText is text set as large as it fits in a box.
type MaxText struct {
	// Bitmap is the box, with the text block centred in it both ways.
	Bitmap *Bitmap
	// SizePt is the size the search settled on. Zero when there was no text.
	SizePt float64
	// Lines are the lines as drawn, after wrapping.
	Lines []string
	// LineBoxes are the inked extent of each line in Lines, in box dots. A
	// line with no ink, such as a blank line between paragraphs, has an empty
	// rectangle at the centre of where it would have been drawn.
	LineBoxes []image.Rectangle
}

// inkBlock is a layout measured by its glyph outlines rather than by the
// font's line metrics.
type inkBlock struct {
	face       font.Face
	sizePt     float64
	lines      []string
	lineHeight int
	// top and bottom are the inked extent relative to the first baseline.
	top, bottom int
	// lineInk is each line's ink extent relative to its origin on its own
	// baseline. Blank lines have an empty rectangle.
	lineInk []image.Rectangle
	width   int
}

// DrawTextMax draws text at the largest size at which it fits a box.
//
// Shrink-to-fit starts from a size someone chose and comes down from it. Here
// nobody chooses: the box is the whole sticker and the text should fill it, so
// the search runs over every size up to one that could not possibly fit.
//
// Fitting is against the inked extent, not the line box. A line box reserves
// room above the capitals for accents and below the baseline for descenders,
// and a single word in capitals would then fill well under three quarters of
// the height it was given. The block is centred by its ink for the same reason.
//
// Only Content, Font, Bold, Italic, Wrap and Smoothing are read from props.
// Leading and trailing blank lines are dropped: they contribute no ink, and
// keeping them would only push the text off centre.
func DrawTextMax(props model.TextProps, boxW, boxH, dpi int, fonts *FontSet) (*MaxText, error) {
	canvas, err := New(boxW, boxH)
	if err != nil {
		return nil, err
	}

	lines := trimBlankLines(splitLines(props.Content))
	if len(lines) == 0 {
		return &MaxText{Bitmap: canvas, Lines: []string{}, LineBoxes: []image.Rectangle{}}, nil
	}

	block, err := largestFit(props, lines, boxW, boxH, dpi, fonts)
	if err != nil {
		return nil, err
	}
	defer block.face.Close()

	boxes, err := block.draw(canvas, props.Smoothing, boxW, boxH)
	if err != nil {
		return nil, err
	}

	return &MaxText{
		Bitmap:    canvas,
		SizePt:    block.sizePt,
		Lines:     block.lines,
		LineBoxes: boxes,
	}, nil
}

// largestFit binary searches for the largest size at which the text fits.
//
// Whether text fits is monotone in its size only approximately — wrapping can
// put a word on a new line at one size and not at a slightly smaller one — but
// closely enough that a binary search lands within a step of the best size,
// which is all a search over a quarter-point grid can promise anyway.
func largestFit(props model.TextProps, lines []string, boxW, boxH, dpi int, fonts *FontSet) (*inkBlock, error) {
	// A capital is about 0.7 em tall, so no single line can fit beyond an em
	// of about one and a half box heights; twice that is a safe ceiling.
	ceiling := float64(boxH) * 72 / float64(dpi) * 2
	lo := maxTextFloorPt * maxTextSteps
	hi := max(lo, int(ceiling*maxTextSteps))

	best, err := measureAt(props, lines, boxW, dpi, fonts, lo)
	if err != nil {
		return nil, err
	}
	if !best.fitsIn(boxW, boxH) {
		return best, nil
	}

	// Invariant: lo fits and hi+1 is not known to.
	for lo < hi {
		mid := (lo + hi + 1) / 2

		candidate, err := measureAt(props, lines, boxW, dpi, fonts, mid)
		if err != nil {
			best.face.Close()
			return nil, err
		}
		if !candidate.fitsIn(boxW, boxH) {
			candidate.face.Close()
			hi = mid - 1
			continue
		}

		best.face.Close()
		best = candidate
		lo = mid
	}
	return best, nil
}

// measureAt lays the text out at one size, given in search steps, and
// measures its ink.
func measureAt(props model.TextProps, lines []string, boxW, dpi int, fonts *FontSet, steps int) (*inkBlock, error) {
	hinting, _ := renderSettings(props.Smoothing)

	face, err := fonts.Face(props.Font, props.Bold, props.Italic, float64(steps)/maxTextSteps, dpi, hinting)
	if err != nil {
		return nil, err
	}

	if props.Wrap {
		lines = wrapLines(lines, face, boxW)
	}

	b := &inkBlock{
		face:       face,
		sizePt:     float64(steps) / maxTextSteps,
		lines:      lines,
		lineHeight: max(1, face.Metrics().Height.Ceil()),
		lineInk:    make([]image.Rectangle, len(lines)),
	}

	inked := false
	for i, line := range lines {
		bounds, _ := font.BoundString(face, line)
		if bounds.Empty() {
			continue
		}

		ink := image.Rect(bounds.Min.X.Floor(), bounds.Min.Y.Floor(), bounds.Max.X.Ceil(), bounds.Max.Y.Ceil())
		b.lineInk[i] = ink
		b.width = max(b.width, ink.Dx())

		baseline := i * b.lineHeight
		top, bottom := baseline+ink.Min.Y, baseline+ink.Max.Y
		if !inked {
			b.top, b.bottom, inked = top, bottom, true
			continue
		}
		b.top = min(b.top, top)
		b.bottom = max(b.bottom, bottom)
	}
	return b, nil
}

// fitsIn reports whether the ink stays inside the box.
func (b *inkBlock) fitsIn(boxW, boxH int) bool {
	return b.width <= boxW && b.bottom-b.top <= boxH
}

// draw renders the block centred in a box, every line centred on its own ink,
// and returns where each line's ink landed.
func (b *inkBlock) draw(canvas *Bitmap, smoothing model.TextSmoothing, boxW, boxH int) ([]image.Rectangle, error) {
	gray := image.NewGray(image.Rect(0, 0, boxW, boxH))
	draw.Draw(gray, gray.Bounds(), image.NewUniform(color.Gray{Y: 0xFF}), image.Point{}, draw.Src)

	drawer := &font.Drawer{
		Dst:  gray,
		Src:  image.NewUniform(color.Gray{Y: 0x00}),
		Face: b.face,
	}

	boxes := make([]image.Rectangle, len(b.lines))
	baseline := (boxH-(b.bottom-b.top))/2 - b.top
	for i, line := range b.lines {
		ink := b.lineInk[i]
		origin := image.Pt((boxW-ink.Dx())/2-ink.Min.X, baseline)
		drawer.Dot = fixed.P(origin.X, origin.Y)
		drawer.DrawString(line)

		boxes[i] = ink.Add(origin)
		if ink.Empty() {
			mid := image.Pt(boxW/2, baseline-b.lineHeight/2)
			boxes[i] = image.Rectangle{Min: mid, Max: mid}
		}
		baseline += b.lineHeight
	}

	_, threshold := renderSettings(smoothing)

	drawn, err := FromGray(gray, threshold)
	if err != nil {
		return nil, fmt.Errorf("threshold text: %w", err)
	}
	canvas.Draw(drawn, 0, 0)
	return boxes, nil
}

// trimBlankLines drops blank lines from both ends.
func trimBlankLines(lines []string) []string {
	start, end := 0, len(lines)
	for start < end && strings.TrimSpace(lines[start]) == "" {
		start++
	}
	for end > start && strings.TrimSpace(lines[end-1]) == "" {
		end--
	}
	return lines[start:end]
}
