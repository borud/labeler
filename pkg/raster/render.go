package raster

import (
	"fmt"
	"image"

	"github.com/borud/labeler/pkg/model"
)

// Size is an object's footprint on the label, in dots.
type Size struct {
	W int `json:"w"`
	H int `json:"h"`
	// Ink is where the object's marks are within its box, in dots relative to
	// the box's own top-left corner. A barcode's box opens with a quiet zone
	// and a text box with the leading above its ascenders, so aligning boxes
	// does not align anything anyone can see. Snapping and alignment work on
	// this rectangle instead.
	InkX int `json:"inkX"`
	InkY int `json:"inkY"`
	InkW int `json:"inkW"`
	InkH int `json:"inkH"`
	// Content is the symbol's own extent before any box was placed around it.
	// A barcode's module count comes from its data, and recovering that count
	// means dividing by the module size — which only works on the symbol, not
	// on a frame that happens to be wider. Equal to W and H for everything that
	// has no size of its own.
	ContentW int `json:"contentW"`
	ContentH int `json:"contentH"`
	// ModuleDots is the module size a barcode or QR code was actually drawn
	// at, which is smaller than the one asked for when the symbol had to be
	// shrunk to stay inside its box. Zero for everything else.
	ModuleDots int `json:"moduleDots,omitempty"`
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

		drawn, symbol, err := renderObject(o, label.DPI, fonts)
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

		rotated, footprint, err := drawn.rotated(o.Rotation)
		if err != nil {
			return nil, fmt.Errorf("object %q: %w", o.ID, err)
		}

		switch {
		case !isOpaque(o):
			canvas.Draw(rotated, o.X, o.Y)
		case footprint != nil:
			canvas.drawWithin(rotated, footprint, o.X, o.Y)
		default:
			canvas.DrawOpaque(rotated, o.X, o.Y)
		}

		contentW, contentH := symbol.Content.X, symbol.Content.Y
		switch {
		case !o.Rotation.Right():
			// A symbol turned off the grid has no upright extent of its own
			// left to report; the box it now occupies is the nearest thing.
			contentW, contentH = rotated.Width, rotated.Height
		case o.Rotation.Swaps():
			contentW, contentH = contentH, contentW
		}

		inkX, inkY, inkW, inkH := rotated.InkBounds()
		result.Sizes[o.ID] = Size{
			W: rotated.Width, H: rotated.Height,
			InkX: inkX, InkY: inkY, InkW: inkW, InkH: inkH,
			ContentW: contentW, ContentH: contentH,
			ModuleDots: symbol.ModuleDots,
		}
	}
	return result, nil
}

// drawBarcodeToFit draws a barcode small enough to stay inside its box.
//
// The box is a budget rather than a decoration. A barcode's width comes from
// its data, and the data on the designer's screen is a sample: the field it
// stands for will be a different length at print time, and a longer one makes a
// wider symbol. Declaring the space the code has to fit within is the only way
// to lay out a label whose contents are not known yet.
//
// So when the symbol will not fit, the module size comes down until it does.
// This is the same bargain shrink-to-fit makes for text, and it fails the same
// way: below one dot per module there is nothing left to give, and the symbol
// then overflows visibly rather than being silently cropped. What was actually
// used is reported back, so the designer can see that a sample which fit at
// three dots is printing at one.
func drawBarcodeToFit(props model.BarcodeProps, boxW, boxH, dpi int, fonts *FontSet) (*Bitmap, int, error) {
	code, err := DrawBarcode(props, boxH, dpi, fonts)
	if err != nil || boxW <= 0 || code.Width <= boxW {
		return code, props.ModuleDots, err
	}

	fitted := shrinkToFit(props.ModuleDots, code.Width, boxW)
	if fitted == props.ModuleDots {
		return code, fitted, nil
	}

	props.ModuleDots = fitted
	smaller, err := DrawBarcode(props, boxH, dpi, fonts)
	return smaller, fitted, err
}

// drawQRToFit is the same bargain in two dimensions.
func drawQRToFit(props model.QRProps, boxW, boxH int) (*Bitmap, int, error) {
	code, err := DrawQR(props)
	if err != nil || boxW <= 0 || boxH <= 0 || (code.Width <= boxW && code.Height <= boxH) {
		return code, props.ModuleDots, err
	}

	fitted := min(
		shrinkToFit(props.ModuleDots, code.Width, boxW),
		shrinkToFit(props.ModuleDots, code.Height, boxH),
	)
	if fitted == props.ModuleDots {
		return code, fitted, nil
	}

	props.ModuleDots = fitted
	smaller, err := DrawQR(props)
	return smaller, fitted, err
}

// shrinkToFit returns the largest module size that keeps a symbol inside a
// limit.
//
// Every dimension of a symbol is a whole number of modules — the quiet zone
// included, which is why it scales with them — so its extent is exactly
// proportional to the module size and the answer needs no search.
func shrinkToFit(moduleDots, extent, limit int) int {
	if moduleDots < 1 || extent <= 0 {
		return 1
	}
	modules := extent / moduleDots
	if modules < 1 {
		return 1
	}
	return max(1, min(moduleDots, limit/modules))
}

// framed centres a symbol inside a larger box.
//
// A barcode and a QR code have a size of their own: the module count comes from
// the data and the module size from the design, and no box can talk them out of
// it. That is why dragging a corner changes the module size rather than
// stretching the symbol. A barcode's height is the exception and is drawn to
// the box already, so only its width is framed here.
//
// The box is the space the code has been given, and by this point the code has
// already been shrunk to fit it where that was possible. What is left is to
// occupy the space that was reserved, so that the area a label was laid out
// around stays that size whatever the data turns out to be.
//
// The symbol is centred in it. A code that grows and shrinks with its content
// then does so evenly about a fixed point, rather than reaching further right
// on some labels than on others.
//
// A box smaller than the symbol still cannot be granted — shrinking has a floor
// — so the frame gives way rather than cropping. The size actually used is
// reported back, and the designer is told.
func framed(symbol *Bitmap, boxW, boxH int) (*Bitmap, error) {
	if boxW <= symbol.Width && boxH <= symbol.Height {
		return symbol, nil
	}

	width := max(boxW, symbol.Width)
	height := max(boxH, symbol.Height)

	frame, err := New(width, height)
	if err != nil {
		return nil, err
	}
	frame.Draw(symbol, (width-symbol.Width)/2, (height-symbol.Height)/2)
	return frame, nil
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
//
// The second return describes the symbol inside the bitmap: its own extent
// before any box was put around it, and the module size it was drawn at. Both
// differ from what was asked for only when a code had to be shrunk to fit, and
// both are reported so the designer can be told.
func renderObject(o model.Object, dpi int, fonts *FontSet) (*Bitmap, symbol, error) {
	switch o.Kind {
	case model.KindBarcode:
		code, moduleDots, err := drawBarcodeToFit(*o.Barcode, o.W, o.H, dpi, fonts)
		if err != nil {
			return nil, symbol{}, err
		}
		// Only the width is framed. A barcode's height is already the box's to
		// set, because the bars are drawn to it.
		framed, err := framed(code, o.W, code.Height)
		return framed, symbol{Content: image.Pt(code.Width, code.Height), ModuleDots: moduleDots}, err

	case model.KindQR:
		code, moduleDots, err := drawQRToFit(*o.QR, o.W, o.H)
		if err != nil {
			return nil, symbol{}, err
		}
		framed, err := framed(code, o.W, o.H)
		return framed, symbol{Content: image.Pt(code.Width, code.Height), ModuleDots: moduleDots}, err
	}

	drawn, err := drawPlain(o, dpi, fonts)
	if err != nil {
		return nil, symbol{}, err
	}
	return drawn, symbol{Content: image.Pt(drawn.Width, drawn.Height)}, nil
}

// symbol is what a code turned out to be, as opposed to what was requested.
type symbol struct {
	Content    image.Point
	ModuleDots int
}

// drawPlain handles every kind whose extent is simply its box.
func drawPlain(o model.Object, dpi int, fonts *FontSet) (*Bitmap, error) {
	switch o.Kind {
	case model.KindText:
		return DrawText(*o.Text, o.W, o.H, dpi, fonts)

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
