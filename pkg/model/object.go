package model

import (
	"database/sql/driver"
	"encoding/json"
	"fmt"
)

// ObjectKind discriminates the Object union.
type ObjectKind string

// The object kinds a label can contain.
const (
	KindText    ObjectKind = "text"
	KindRect    ObjectKind = "rect"
	KindLine    ObjectKind = "line"
	KindEllipse ObjectKind = "ellipse"
	KindImage   ObjectKind = "image"
	KindBarcode ObjectKind = "barcode"
	KindQR      ObjectKind = "qr"
)

// Object is one item on a label.
//
// It is a tagged union: Kind selects which payload pointer is set, and exactly
// one of them must be non-nil. The bounding box (X, Y, W, H) is the single
// authoritative geometry for every kind — TSPL uses four different conventions
// across BAR, BOX, CIRCLE and ELLIPSE, and reconciling them is the emitter's
// job, not the document's.
//
// For QR codes W and H are an output rather than an input: the module count
// depends on the payload, so the renderer reports the size it resolved.
type Object struct {
	ID       string     `json:"id"`
	Kind     ObjectKind `json:"kind"`
	Name     string     `json:"name,omitempty"`
	X        int        `json:"x"`
	Y        int        `json:"y"`
	W        int        `json:"w"`
	H        int        `json:"h"`
	Rotation Rotation   `json:"rotation"`
	Locked   bool       `json:"locked,omitempty"`
	Hidden   bool       `json:"hidden,omitempty"`

	Text    *TextProps    `json:"text,omitempty"`
	Rect    *RectProps    `json:"rect,omitempty"`
	Line    *LineProps    `json:"line,omitempty"`
	Ellipse *EllipseProps `json:"ellipse,omitempty"`
	Image   *ImageProps   `json:"image,omitempty"`
	Barcode *BarcodeProps `json:"barcode,omitempty"`
	QR      *QRProps      `json:"qr,omitempty"`
}

// Align is horizontal alignment within an object's bounding box.
type Align string

// Horizontal alignments.
const (
	AlignLeft   Align = "left"
	AlignCenter Align = "center"
	AlignRight  Align = "right"
)

// VAlign is vertical alignment within an object's bounding box.
type VAlign string

// Vertical alignments.
const (
	VAlignTop    VAlign = "top"
	VAlignMiddle VAlign = "middle"
	VAlignBottom VAlign = "bottom"
)

// TextProps is the payload of a KindText object.
//
// Font names a family in the renderer's font set; Bold and Italic select the
// variant. Size is in typographic points because that is what designers expect,
// and because it keeps the model independent of the printer's resolution.
type TextProps struct {
	Content     string  `json:"content"`
	Font        string  `json:"font"`
	SizePt      float64 `json:"sizePt"`
	Bold        bool    `json:"bold,omitempty"`
	Italic      bool    `json:"italic,omitempty"`
	Align       Align   `json:"align"`
	VAlign      VAlign  `json:"valign"`
	LineSpacing float64 `json:"lineSpacing,omitempty"`
	Wrap        bool    `json:"wrap,omitempty"`
	// Fit shrinks the text until it fits the bounding box.
	Fit bool `json:"fit,omitempty"`
	// Invert prints white text on a black field, the way TSPL's REVERSE does.
	Invert bool `json:"invert,omitempty"`
}

// RectProps is the payload of a KindRect object.
type RectProps struct {
	Fill bool `json:"fill,omitempty"`
	// Thickness is the outline width in dots. Ignored when Fill is set.
	Thickness int `json:"thickness"`
	// Radius rounds the corners. Zero is a square corner.
	Radius int `json:"radius,omitempty"`
}

// LineDirection selects which diagonal of the bounding box a line occupies.
// Horizontal and vertical lines have a degenerate box where both directions
// give the same result.
type LineDirection string

// Line directions.
const (
	LineTopLeftToBottomRight LineDirection = "tl-br"
	LineBottomLeftToTopRight LineDirection = "bl-tr"
)

// LineProps is the payload of a KindLine object.
type LineProps struct {
	Thickness int           `json:"thickness"`
	Direction LineDirection `json:"direction"`
}

// EllipseProps is the payload of a KindEllipse object.
type EllipseProps struct {
	Fill      bool `json:"fill,omitempty"`
	Thickness int  `json:"thickness"`
}

// DitherMode selects how continuous tone is reduced to the printer's one bit
// per dot. Photographs need diffusion; logos and line art look better with a
// hard threshold.
type DitherMode string

// Dither modes.
const (
	DitherThreshold      DitherMode = "threshold"
	DitherFloydSteinberg DitherMode = "floyd-steinberg"
)

// ImageFit selects how a source image is scaled into its bounding box.
type ImageFit string

// Image fitting modes.
const (
	FitContain ImageFit = "contain"
	FitCover   ImageFit = "cover"
	FitStretch ImageFit = "stretch"
)

// ImageProps is the payload of a KindImage object. The image data is carried
// inline so that a label is self-contained: exporting or copying a label never
// leaves a dangling reference to an asset that lives somewhere else.
type ImageProps struct {
	// Data is the source image, PNG encoded.
	Data      []byte     `json:"data"`
	Fit       ImageFit   `json:"fit"`
	Dither    DitherMode `json:"dither"`
	Threshold uint8      `json:"threshold"`
	Invert    bool       `json:"invert,omitempty"`
}

// Symbology is a 1D or 2D barcode type.
type Symbology string

// The supported symbologies. Raster-first rendering means this set is bounded
// by the barcode library rather than by what the printer implements natively.
const (
	Code128 Symbology = "code128"
	Code39  Symbology = "code39"
	Code93  Symbology = "code93"
	EAN13   Symbology = "ean13"
	EAN8    Symbology = "ean8"
	// UPCA is encoded as an EAN-13 with a leading zero, which produces
	// identical bars. UPC-E has no encoder available and is deliberately
	// absent rather than offered and broken.
	UPCA       Symbology = "upca"
	ITF        Symbology = "itf"
	Codabar    Symbology = "codabar"
	DataMatrix Symbology = "datamatrix"
	PDF417     Symbology = "pdf417"
	Aztec      Symbology = "aztec"
)

// TwoDimensional reports whether the symbology is a matrix code, whose height
// is decided by the data rather than chosen by the user.
func (s Symbology) TwoDimensional() bool {
	switch s {
	case DataMatrix, PDF417, Aztec:
		return true
	}
	return false
}

// BarcodeProps is the payload of a KindBarcode object.
//
// ModuleDots is the width of the narrowest bar. It must be a whole number of
// dots — a bar that lands on a fractional dot boundary rounds unevenly across
// the symbol and produces a barcode that scans badly or not at all.
type BarcodeProps struct {
	Symbology  Symbology `json:"symbology"`
	Data       string    `json:"data"`
	ModuleDots int       `json:"moduleDots"`
	ShowText   bool      `json:"showText,omitempty"`
	Font       string    `json:"font,omitempty"`
	SizePt     float64   `json:"sizePt,omitempty"`
}

// ECCLevel is a QR code error correction level.
type ECCLevel string

// QR error correction levels, in increasing order of redundancy.
const (
	ECCLow      ECCLevel = "L"
	ECCMedium   ECCLevel = "M"
	ECCQuartile ECCLevel = "Q"
	ECCHigh     ECCLevel = "H"
)

// QRProps is the payload of a KindQR object.
//
// The rendered size is ModuleDots times the module count, and the module count
// is decided by the payload and the error correction level. The object's W and
// H are therefore written by the renderer, not chosen by the user.
type QRProps struct {
	Data       string   `json:"data"`
	ECC        ECCLevel `json:"ecc"`
	ModuleDots int      `json:"moduleDots"`
}

// Validate checks that the object is internally consistent: the geometry is
// sane, the rotation is one the printer can render, and exactly one payload is
// present and matches Kind.
func (o Object) Validate() error {
	if o.ID == "" {
		return fmt.Errorf("object has no id")
	}
	if err := o.Rotation.Validate(); err != nil {
		return fmt.Errorf("object %q: %w", o.ID, err)
	}
	if o.W < 0 || o.H < 0 {
		return fmt.Errorf("object %q: negative size %dx%d", o.ID, o.W, o.H)
	}

	present := o.payloadKinds()
	if len(present) != 1 {
		return fmt.Errorf("object %q: expected exactly one payload, got %v", o.ID, present)
	}
	if present[0] != o.Kind {
		return fmt.Errorf("object %q: kind is %q but payload is %q", o.ID, o.Kind, present[0])
	}
	return nil
}

// payloadKinds returns the kinds whose payload pointer is set.
func (o Object) payloadKinds() []ObjectKind {
	kinds := make([]ObjectKind, 0, 1)
	if o.Text != nil {
		kinds = append(kinds, KindText)
	}
	if o.Rect != nil {
		kinds = append(kinds, KindRect)
	}
	if o.Line != nil {
		kinds = append(kinds, KindLine)
	}
	if o.Ellipse != nil {
		kinds = append(kinds, KindEllipse)
	}
	if o.Image != nil {
		kinds = append(kinds, KindImage)
	}
	if o.Barcode != nil {
		kinds = append(kinds, KindBarcode)
	}
	if o.QR != nil {
		kinds = append(kinds, KindQR)
	}
	return kinds
}

// Objects is a label's object list. It persists as a JSON document in a single
// column: labels are small, always read and written whole, and nothing queries
// individual objects.
type Objects []Object

// Value implements driver.Valuer.
func (o Objects) Value() (driver.Value, error) {
	if o == nil {
		o = Objects{}
	}
	b, err := json.Marshal([]Object(o))
	if err != nil {
		return nil, fmt.Errorf("marshal objects: %w", err)
	}
	return string(b), nil
}

// Scan implements sql.Scanner.
func (o *Objects) Scan(src any) error {
	var data []byte
	switch v := src.(type) {
	case []byte:
		data = v
	case string:
		data = []byte(v)
	case nil:
		*o = Objects{}
		return nil
	default:
		return fmt.Errorf("cannot scan %T into Objects", src)
	}

	objects := Objects{}
	if err := json.Unmarshal(data, &objects); err != nil {
		return fmt.Errorf("unmarshal objects: %w", err)
	}
	*o = objects
	return nil
}
