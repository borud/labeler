package raster

import (
	"fmt"
	"image"
	"image/color"

	"github.com/boombuler/barcode"
	"github.com/boombuler/barcode/aztec"
	"github.com/boombuler/barcode/codabar"
	"github.com/boombuler/barcode/code128"
	"github.com/boombuler/barcode/code39"
	"github.com/boombuler/barcode/code93"
	"github.com/boombuler/barcode/datamatrix"
	"github.com/boombuler/barcode/ean"
	"github.com/boombuler/barcode/pdf417"
	"github.com/boombuler/barcode/qr"
	"github.com/boombuler/barcode/twooffive"

	"github.com/borud/labeler/pkg/model"
)

// Defaults for symbologies that need a parameter the document model does not
// expose. They are the values the respective specifications recommend for
// general use.
const (
	aztecECCPercent     = 33
	aztecAutoLayers     = 0
	pdf417SecurityLevel = 2
)

// textGapDots separates a barcode from its human-readable line.
const textGapDots = 2

// qrQuietZoneModules is the margin the QR specification requires around a
// symbol.
const qrQuietZoneModules = 4

// quietZoneModules returns the clear margin a symbology needs on each side,
// measured in modules.
//
// This is not decoration and not a style choice: a scanner uses the quiet zone
// to find where the symbol starts, and without it many readers will not attempt
// a decode at all. Rendering it as part of the symbol also means the designer
// cannot place another object inside it and quietly break the barcode.
func quietZoneModules(sym model.Symbology) int {
	switch sym {
	case model.EAN13, model.EAN8, model.UPCA:
		// EAN-13 wants 11 modules on the left and 7 on the right. A single
		// symmetric margin at the larger value is simpler and still correct.
		return 12
	case model.DataMatrix:
		return 1
	case model.PDF417:
		return 2
	case model.Aztec:
		// Aztec is found by its central bullseye and needs no margin.
		return 0
	}
	// Code 128, Code 39, Code 93, ITF and Codabar all specify ten times the
	// narrow element.
	return 10
}

// DrawBarcode renders a barcode at a whole number of dots per module.
//
// The width is an output, not an input: it is the symbol's module count times
// the module size, and the module count depends on the data. Scaling a symbol
// to an arbitrary pixel width is what makes barcodes fail to scan, because the
// bars then round unevenly — some one module wide, some two — and no amount of
// print quality recovers that. The caller places the result and records the
// width it got.
//
// heightDots applies only to linear symbologies. Matrix codes are square-ish by
// construction and take their height from the data too.
func DrawBarcode(props model.BarcodeProps, heightDots, dpi int, fonts *FontSet) (*Bitmap, error) {
	if props.ModuleDots < 1 {
		return nil, fmt.Errorf("barcode module size must be at least 1 dot, got %d", props.ModuleDots)
	}
	if props.Data == "" {
		return nil, fmt.Errorf("barcode has no data")
	}

	code, err := encodeSymbol(props.Symbology, props.Data)
	if err != nil {
		return nil, err
	}

	quiet := quietZoneModules(props.Symbology)
	if props.Symbology.TwoDimensional() {
		return drawModules(code, props.ModuleDots, quiet)
	}
	return drawLinear(code, props, quiet, heightDots, dpi, fonts)
}

// DrawQR renders a QR code at a whole number of dots per module. Both
// dimensions are an output: the module count follows from the payload and the
// error correction level.
func DrawQR(props model.QRProps) (*Bitmap, error) {
	if props.ModuleDots < 1 {
		return nil, fmt.Errorf("qr module size must be at least 1 dot, got %d", props.ModuleDots)
	}
	payload := props.Payload()
	if payload == "" {
		return nil, fmt.Errorf("qr code has no data")
	}

	level, err := qrErrorLevel(props.ECC)
	if err != nil {
		return nil, err
	}

	// Unicode encoding keeps UTF-8 payloads intact. Auto would pick a narrower
	// mode for ASCII-only data, but the difference is a few modules and a
	// silently mangled non-ASCII payload is far more expensive than that.
	code, err := qr.Encode(payload, level, qr.Unicode)
	if err != nil {
		return nil, fmt.Errorf("encode qr: %w", err)
	}
	return drawModules(code, props.ModuleDots, qrQuietZoneModules)
}

// drawLinear renders a linear symbol as full-height bars, with the optional
// human-readable line below them.
func drawLinear(code barcode.Barcode, props model.BarcodeProps, quietModules, heightDots, dpi int, fonts *FontSet) (*Bitmap, error) {
	if heightDots < 1 {
		return nil, fmt.Errorf("barcode height must be at least 1 dot, got %d", heightDots)
	}

	modules := code.Bounds().Dx()
	quiet := quietModules * props.ModuleDots
	width := modules*props.ModuleDots + 2*quiet

	barsHeight := heightDots
	var caption *Bitmap

	if props.ShowText {
		var err error
		if caption, err = drawCaption(props, width, dpi, fonts); err != nil {
			return nil, err
		}

		// Give the bars whatever is left. If the caption would leave nothing to
		// scan, drop it: an unreadable barcode is a worse outcome than a
		// missing caption.
		if remaining := heightDots - caption.Height - textGapDots; remaining >= 1 {
			barsHeight = remaining
		} else {
			caption = nil
		}
	}

	b, err := New(width, heightDots)
	if err != nil {
		return nil, err
	}

	bounds := code.Bounds()
	for m := range modules {
		if !isSet(code, bounds.Min.X+m, bounds.Min.Y) {
			continue
		}
		b.FillRect(quiet+m*props.ModuleDots, 0, props.ModuleDots, barsHeight, true)
	}

	if caption != nil {
		b.Draw(caption, 0, barsHeight+textGapDots)
	}
	return b, nil
}

// drawCaption renders the human-readable line shown under a linear barcode.
func drawCaption(props model.BarcodeProps, width, dpi int, fonts *FontSet) (*Bitmap, error) {
	sizePt := props.SizePt
	if sizePt <= 0 {
		sizePt = 8
	}

	font := props.Font
	if font == "" {
		font = FamilyDefault
	}

	text := model.TextProps{
		Content: props.Data,
		Font:    font,
		SizePt:  sizePt,
		Align:   model.AlignCenter,
		VAlign:  model.VAlignTop,
		// The symbol's width is fixed by its data, and the caption has to live
		// inside it: there is nowhere for a long value to go. Without this a
		// nineteen digit serial is simply drawn past both edges and clipped
		// mid-digit, which looks like a rendering fault and is worse than the
		// same digits set smaller.
		//
		// Wrapping is deliberately off. A human-readable caption is one line
		// under the bars by convention, and a second line would eat the height
		// the bars need.
		Fit: true,
	}

	layout, err := LayoutText(text, width, 0, dpi, fonts)
	if err != nil {
		return nil, err
	}
	// Draw at the size the layout settled on rather than the one asked for,
	// which is the whole point of having asked it to fit.
	text.SizePt = layout.SizePt
	height := layout.Height
	layout.Face.Close()

	return DrawText(text, width, height, dpi, fonts)
}

// drawModules renders a matrix symbol, one square block per module, inside its
// quiet zone.
func drawModules(code barcode.Barcode, moduleDots, quietModules int) (*Bitmap, error) {
	bounds := code.Bounds()
	quiet := quietModules * moduleDots

	b, err := New(bounds.Dx()*moduleDots+2*quiet, bounds.Dy()*moduleDots+2*quiet)
	if err != nil {
		return nil, err
	}

	for y := range bounds.Dy() {
		for x := range bounds.Dx() {
			if !isSet(code, bounds.Min.X+x, bounds.Min.Y+y) {
				continue
			}
			b.FillRect(quiet+x*moduleDots, quiet+y*moduleDots, moduleDots, moduleDots, true)
		}
	}
	return b, nil
}

// isSet reports whether a module is dark.
func isSet(img image.Image, x, y int) bool {
	return color.GrayModel.Convert(img.At(x, y)).(color.Gray).Y < 0x80
}

// encodeSymbol produces the module pattern for a symbology, without scaling.
func encodeSymbol(sym model.Symbology, data string) (barcode.Barcode, error) {
	code, err := encodeBySymbology(sym, data)
	if err != nil {
		return nil, fmt.Errorf("encode %s %q: %w", sym, data, err)
	}
	return code, nil
}

func encodeBySymbology(sym model.Symbology, data string) (barcode.Barcode, error) {
	switch sym {
	case model.Code128:
		return code128.Encode(data)
	case model.Code39:
		return code39.Encode(data, true, true)
	case model.Code93:
		return code93.Encode(data, true, true)
	case model.EAN13, model.EAN8:
		return ean.Encode(data)
	case model.UPCA:
		// A UPC-A is an EAN-13 whose leading digit is zero; the bars are
		// identical, so encoding it that way is exact rather than an
		// approximation.
		return ean.Encode("0" + data)
	case model.ITF:
		return twooffive.Encode(data, true)
	case model.Codabar:
		return codabar.Encode(data)
	case model.DataMatrix:
		return datamatrix.Encode(data)
	case model.PDF417:
		return pdf417.Encode(data, pdf417SecurityLevel)
	case model.Aztec:
		return aztec.Encode([]byte(data), aztecECCPercent, aztecAutoLayers)
	}
	return nil, fmt.Errorf("unsupported symbology %q", sym)
}

// qrErrorLevel maps the model's error correction level onto the encoder's.
func qrErrorLevel(ecc model.ECCLevel) (qr.ErrorCorrectionLevel, error) {
	switch ecc {
	case model.ECCLow:
		return qr.L, nil
	case model.ECCMedium, "":
		return qr.M, nil
	case model.ECCQuartile:
		return qr.Q, nil
	case model.ECCHigh:
		return qr.H, nil
	}
	return 0, fmt.Errorf("unknown qr error correction level %q", ecc)
}
