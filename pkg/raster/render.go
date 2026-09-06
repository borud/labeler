package raster

import (
	"fmt"

	"github.com/borud/labeler/pkg/model"
)

// Size is an object's footprint on the label, in dots.
type Size struct {
	W int `json:"w"`
	H int `json:"h"`
}

// TextMetrics is what the renderer settled on for one text object.
type TextMetrics struct {
	// SizePt is the size actually used, which is smaller than the one asked
	// for when shrink-to-fit had to intervene.
	SizePt float64 `json:"sizePt"`
	// LineHeightDots is the baseline-to-baseline distance.
	LineHeightDots int `json:"lineHeightDots"`
	// Lines is how many lines the text wrapped to.
	Lines int `json:"lines"`
}

// Result is a rendered label.
type Result struct {
	Bitmap *Bitmap
	// Sizes gives the footprint the renderer settled on for each object it
	// drew, keyed by object ID.
	//
	// Barcodes and QR codes cannot honour a requested size: their extent is
	// the module count times the module size, and the module count follows
	// from the data. Reporting what was actually used lets the designer reflow
	// its selection handles instead of drawing a box that does not match what
	// printed.
	Sizes map[string]Size
	// Text reports the metrics each text object was laid out with.
	//
	// Shrink-to-fit means the size on the object is a request, not a result, so
	// an editor that wants to show text at the size it will print has no way to
	// work it out for itself.
	Text map[string]TextMetrics
}

// Render draws a label onto a fresh bitmap.
//
// Objects are painted in list order, so a later object appears on top. They
// composite by adding ink rather than replacing a rectangle, which is almost
// always what a label wants: text over a box outline, a logo over a rule. An
// object that owns an opaque background — inverted text — replaces its area
// instead, otherwise the white letters could not cut through what is beneath.
func Render(label model.Label, fonts *FontSet) (*Result, error) {
	if err := label.Validate(); err != nil {
		return nil, err
	}

	canvas, err := New(label.WidthDots, label.HeightDots)
	if err != nil {
		return nil, err
	}

	result := &Result{
		Bitmap: canvas,
		Sizes:  make(map[string]Size, len(label.Objects)),
		Text:   map[string]TextMetrics{},
	}
	for _, o := range label.Objects {
		if o.Hidden {
			continue
		}

		drawn, err := renderObject(o, label.DPI, fonts)
		if err != nil {
			return nil, fmt.Errorf("object %q: %w", o.ID, err)
		}

		if o.Kind == model.KindText {
			metrics, err := textMetrics(o, label.DPI, fonts)
			if err != nil {
				return nil, fmt.Errorf("object %q: %w", o.ID, err)
			}
			result.Text[o.ID] = metrics
		}

		rotated, err := drawn.Rotated(o.Rotation)
		if err != nil {
			return nil, fmt.Errorf("object %q: %w", o.ID, err)
		}

		if isOpaque(o) {
			canvas.DrawOpaque(rotated, o.X, o.Y)
		} else {
			canvas.Draw(rotated, o.X, o.Y)
		}
		result.Sizes[o.ID] = Size{W: rotated.Width, H: rotated.Height}
	}
	return result, nil
}

// textMetrics reports what the layout settled on for a text object.
func textMetrics(o model.Object, dpi int, fonts *FontSet) (TextMetrics, error) {
	layout, err := LayoutText(*o.Text, o.W, o.H, dpi, fonts)
	if err != nil {
		return TextMetrics{}, err
	}
	defer layout.Face.Close()

	return TextMetrics{
		SizePt:         layout.SizePt,
		LineHeightDots: layout.LineHeight,
		Lines:          len(layout.Lines),
	}, nil
}

// renderObject draws one object into a bitmap of its own, unrotated.
//
// Every kind goes through its own bitmap rather than drawing straight onto the
// canvas, so that rotation has one implementation instead of seven. An object's
// declared width and height are therefore always in its own coordinate space.
func renderObject(o model.Object, dpi int, fonts *FontSet) (*Bitmap, error) {
	switch o.Kind {
	case model.KindText:
		return DrawText(*o.Text, o.W, o.H, dpi, fonts)

	case model.KindBarcode:
		return DrawBarcode(*o.Barcode, o.H, dpi, fonts)

	case model.KindQR:
		return DrawQR(*o.QR)

	case model.KindImage:
		return DrawImage(*o.Image, o.W, o.H)

	case model.KindRect:
		return drawRect(o)

	case model.KindEllipse:
		return drawEllipse(o)

	case model.KindLine:
		return drawLine(o)
	}
	panic(fmt.Sprintf("unexpected object kind: %q", o.Kind))
}

func drawRect(o model.Object) (*Bitmap, error) {
	b, err := New(o.W, o.H)
	if err != nil {
		return nil, err
	}

	if o.Rect.Fill {
		b.FillRoundRect(0, 0, o.W, o.H, o.Rect.Radius, true)
		return b, nil
	}
	b.StrokeRoundRect(0, 0, o.W, o.H, o.Rect.Radius, o.Rect.Thickness, true)
	return b, nil
}

func drawEllipse(o model.Object) (*Bitmap, error) {
	b, err := New(o.W, o.H)
	if err != nil {
		return nil, err
	}

	if o.Ellipse.Fill {
		b.FillEllipse(0, 0, o.W, o.H, true)
		return b, nil
	}
	b.StrokeEllipse(0, 0, o.W, o.H, o.Ellipse.Thickness, true)
	return b, nil
}

func drawLine(o model.Object) (*Bitmap, error) {
	b, err := New(o.W, o.H)
	if err != nil {
		return nil, err
	}

	b.LineInBox(0, 0, o.W, o.H, o.Line.Thickness, o.Line.Direction, true)
	return b, nil
}

// isOpaque reports whether an object paints its whole bounding box, including
// the parts it leaves blank.
func isOpaque(o model.Object) bool {
	return o.Kind == model.KindText && o.Text.Invert
}
