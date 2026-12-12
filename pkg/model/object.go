package model

import (
	"database/sql/driver"
	"encoding/json"
	"fmt"
	"net/url"
	"strings"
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

// TextSmoothing trades edge smoothness against stem crispness.
//
// A thermal printer has no grey: a dot is burned or it is not, so text cannot
// be antialiased and there is a floor on how smooth it can be. What can be
// changed is how much of a partly covered dot counts as ink, and whether glyph
// outlines are snapped to the dot grid.
//
// More ink fills in the ragged edge of a curve and makes small text read as
// smoother and more solid. Snapping keeps stems an even weight but flattens
// curves. The two are set together because choosing them separately means
// understanding a rasterizer.
type TextSmoothing string

// The smoothing settings.
const (
	// SmoothingCrisp snaps to the dot grid and inks only well-covered dots.
	// The sharpest option, and the one that keeps very small text legible.
	SmoothingCrisp TextSmoothing = "crisp"
	// SmoothingNormal snaps to the grid with a little more ink.
	SmoothingNormal TextSmoothing = "normal"
	// SmoothingSmooth leaves outlines unsnapped and inks generously, which
	// rounds curves at the cost of slightly uneven stems.
	SmoothingSmooth TextSmoothing = "smooth"
)

// TextSmoothings lists the settings in the order a user interface offers them.
var TextSmoothings = []TextSmoothing{SmoothingCrisp, SmoothingNormal, SmoothingSmooth}

// Label returns a human readable name.
func (s TextSmoothing) Label() string {
	switch s {
	case SmoothingCrisp:
		return "Crisp"
	case SmoothingSmooth:
		return "Smooth"
	}
	return "Normal"
}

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
	// Smoothing trades edge smoothness against stem crispness. An unset value
	// is Normal, so labels written before this existed keep rendering the way
	// they did.
	Smoothing TextSmoothing `json:"smoothing,omitempty"`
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
// per dot. Photographs need diffusion or a halftone; logos and line art look
// better with a hard threshold.
type DitherMode string

// Dither modes.
const (
	// DitherThreshold is a hard cut at Threshold: line art and logos.
	DitherThreshold DitherMode = "threshold"

	// Error diffusion: each dot's rounding error is pushed onto the dots not
	// yet decided. They differ in how far and how much of it is spread.
	DitherFloydSteinberg DitherMode = "floyd-steinberg"
	// DitherAtkinson spreads only three quarters of the error, which keeps
	// highlights clean and suits a thermal head, whose dots bleed darker.
	DitherAtkinson DitherMode = "atkinson"
	// DitherStucki spreads the error over twelve neighbours: smoother tone and
	// fewer worm patterns than Floyd-Steinberg.
	DitherStucki DitherMode = "stucki"

	// Ordered dithering against a Bayer matrix: a regular crosshatch that keeps
	// flat areas even.
	DitherBayer4 DitherMode = "bayer4"
	DitherBayer8 DitherMode = "bayer8"

	// DitherHalftone is round dots on a 45 degree screen, Cell dots apart, the
	// way print does it. Clustered dots survive a head that bleeds far better
	// than scattered single ones.
	DitherHalftone DitherMode = "halftone"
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

	// Tone, applied before reduction. Zero leaves the image as it is, so a
	// label saved before these existed renders exactly as it did.
	//
	// Brightness and Contrast run from -100 to 100. Gamma above 1 lightens the
	// mid-tones, which is usually what a dithered photo needs: thermal dots
	// spread as they print, and paper comes out darker than the screen.
	Brightness int     `json:"brightness,omitempty"`
	Contrast   int     `json:"contrast,omitempty"`
	Gamma      float64 `json:"gamma,omitempty"`

	// Cell is the halftone screen's pitch in dots. Zero means DefaultCell.
	Cell int `json:"cell,omitempty"`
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

// QRContentKind is what a QR code is meant to carry.
//
// A QR code encodes a string, and the difference between "a web address" and
// "some text" is entirely a convention about how that string is written. A
// scanner offers to open a link, dial a number or join a network based on that
// convention alone, so getting the format right is the difference between a
// code that does something and one that shows a wall of text.
type QRContentKind string

// The content conventions a QR code can carry.
const (
	QRText  QRContentKind = "text"
	QRURL   QRContentKind = "url"
	QRPhone QRContentKind = "phone"
	QREmail QRContentKind = "email"
	QRSMS   QRContentKind = "sms"
	QRWiFi  QRContentKind = "wifi"
	QRGeo   QRContentKind = "geo"
	QRCard  QRContentKind = "vcard"
)

// QRContentKinds lists every supported content kind, in the order a user
// interface should offer them.
var QRContentKinds = []QRContentKind{QRText, QRURL, QRPhone, QREmail, QRSMS, QRWiFi, QRGeo, QRCard}

// Label returns a human readable name for the kind.
func (k QRContentKind) Label() string {
	switch k {
	case QRURL:
		return "Web address"
	case QRPhone:
		return "Phone number"
	case QREmail:
		return "Email"
	case QRSMS:
		return "Text message"
	case QRWiFi:
		return "Wi-Fi network"
	case QRGeo:
		return "Location"
	case QRCard:
		return "Contact card"
	}
	return "Plain text"
}

// QREmailContent addresses an email.
type QREmailContent struct {
	To      string `json:"to"`
	Subject string `json:"subject,omitempty"`
	Body    string `json:"body,omitempty"`
}

// QRSMSContent addresses a text message.
type QRSMSContent struct {
	Number string `json:"number"`
	Body   string `json:"body,omitempty"`
}

// QRWiFiContent joins a wireless network.
type QRWiFiContent struct {
	SSID     string `json:"ssid"`
	Password string `json:"password,omitempty"`
	// Security is WPA, WEP or nopass.
	Security string `json:"security,omitempty"`
	Hidden   bool   `json:"hidden,omitempty"`
}

// QRGeoContent is a point on the earth.
type QRGeoContent struct {
	Latitude  string `json:"latitude"`
	Longitude string `json:"longitude"`
}

// QRCardContent is a contact card.
type QRCardContent struct {
	Name         string `json:"name"`
	Organisation string `json:"organisation,omitempty"`
	Title        string `json:"title,omitempty"`
	Phone        string `json:"phone,omitempty"`
	Email        string `json:"email,omitempty"`
	URL          string `json:"url,omitempty"`
}

// QRProps is the payload of a KindQR object.
//
// The content is stored as the user entered it rather than as the encoded
// string, so a Wi-Fi code can still be opened a year later and have its
// password changed. Payload does the encoding at render time.
//
// The rendered size is ModuleDots times the module count, and the module count
// is decided by the payload and the error correction level. The object's W and
// H are therefore written by the renderer, not chosen by the user.
type QRProps struct {
	Kind QRContentKind `json:"kind,omitempty"`
	// Data is the value for the kinds that are a single field: plain text, a
	// web address, a phone number.
	Data       string   `json:"data"`
	ECC        ECCLevel `json:"ecc"`
	ModuleDots int      `json:"moduleDots"`

	Email *QREmailContent `json:"email,omitempty"`
	SMS   *QRSMSContent   `json:"sms,omitempty"`
	WiFi  *QRWiFiContent  `json:"wifi,omitempty"`
	Geo   *QRGeoContent   `json:"geo,omitempty"`
	Card  *QRCardContent  `json:"card,omitempty"`
}

// Payload returns the string to encode.
//
// An unset kind means plain text, so a label written before the other kinds
// existed still encodes exactly what it did before.
func (q QRProps) Payload() string {
	switch q.Kind {
	case QRURL:
		return withScheme(q.Data)

	case QRPhone:
		return prefixed("tel:", q.Data)

	case QREmail:
		return q.emailPayload()

	case QRSMS:
		return q.smsPayload()

	case QRWiFi:
		return q.wifiPayload()

	case QRGeo:
		return q.geoPayload()

	case QRCard:
		return q.cardPayload()
	}
	return q.Data
}

func (q QRProps) emailPayload() string {
	if q.Email == nil {
		return ""
	}

	query := url.Values{}
	if q.Email.Subject != "" {
		query.Set("subject", q.Email.Subject)
	}
	if q.Email.Body != "" {
		query.Set("body", q.Email.Body)
	}

	payload := "mailto:" + q.Email.To
	if len(query) > 0 {
		payload += "?" + query.Encode()
	}
	return payload
}

func (q QRProps) smsPayload() string {
	if q.SMS == nil {
		return ""
	}
	// SMSTO is the form Android and iOS both act on; the older "sms:" form is
	// read inconsistently when a body is present.
	if q.SMS.Body == "" {
		return "SMSTO:" + q.SMS.Number
	}
	return "SMSTO:" + q.SMS.Number + ":" + q.SMS.Body
}

func (q QRProps) wifiPayload() string {
	if q.WiFi == nil {
		return ""
	}

	security := q.WiFi.Security
	if security == "" {
		security = "WPA"
	}
	if q.WiFi.Password == "" {
		security = "nopass"
	}

	payload := "WIFI:T:" + security + ";S:" + escapeWiFi(q.WiFi.SSID) + ";"
	if q.WiFi.Password != "" {
		payload += "P:" + escapeWiFi(q.WiFi.Password) + ";"
	}
	if q.WiFi.Hidden {
		payload += "H:true;"
	}
	return payload + ";"
}

func (q QRProps) geoPayload() string {
	if q.Geo == nil {
		return ""
	}
	return "geo:" + q.Geo.Latitude + "," + q.Geo.Longitude
}

func (q QRProps) cardPayload() string {
	if q.Card == nil {
		return ""
	}

	var b strings.Builder
	b.WriteString("BEGIN:VCARD\r\nVERSION:3.0\r\n")
	b.WriteString("N:" + q.Card.Name + "\r\n")
	b.WriteString("FN:" + q.Card.Name + "\r\n")
	writeCardField(&b, "ORG:", q.Card.Organisation)
	writeCardField(&b, "TITLE:", q.Card.Title)
	writeCardField(&b, "TEL:", q.Card.Phone)
	writeCardField(&b, "EMAIL:", q.Card.Email)
	writeCardField(&b, "URL:", q.Card.URL)
	b.WriteString("END:VCARD")
	return b.String()
}

func writeCardField(b *strings.Builder, tag, value string) {
	if value == "" {
		return
	}
	b.WriteString(tag + value + "\r\n")
}

// withScheme makes a bare host into a usable link. A code that scans to
// "example.com" leaves the phone showing text; one that scans to
// "https://example.com" offers to open it.
func withScheme(s string) string {
	if s == "" || strings.Contains(s, ":") {
		return s
	}
	return "https://" + s
}

// prefixed adds a scheme unless the value already carries one.
func prefixed(scheme, s string) string {
	if s == "" || strings.HasPrefix(s, scheme) {
		return s
	}
	return scheme + s
}

// escapeWiFi escapes the characters that terminate fields in the Wi-Fi format.
// An SSID containing a semicolon would otherwise truncate the code silently.
func escapeWiFi(s string) string {
	return wifiEscaper.Replace(s)
}

var wifiEscaper = strings.NewReplacer(`\`, `\\`, `;`, `\;`, `,`, `\,`, `:`, `\:`, `"`, `\"`)

// Validate checks that the object is internally consistent: the geometry is
// sane, the rotation is within a turn, and exactly one payload is present and
// matches Kind.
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
