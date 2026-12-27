package raster

import (
	"embed"
	"fmt"
	iofs "io/fs"
	"os"
	"path/filepath"
	"sort"
	"strings"

	"golang.org/x/image/font"
	"golang.org/x/image/font/gofont/gobold"
	"golang.org/x/image/font/gofont/gobolditalic"
	"golang.org/x/image/font/gofont/goitalic"
	"golang.org/x/image/font/gofont/gomedium"
	"golang.org/x/image/font/gofont/gomediumitalic"
	"golang.org/x/image/font/gofont/gomono"
	"golang.org/x/image/font/gofont/gomonobold"
	"golang.org/x/image/font/gofont/gomonobolditalic"
	"golang.org/x/image/font/gofont/gomonoitalic"
	"golang.org/x/image/font/gofont/goregular"
	"golang.org/x/image/font/gofont/gosmallcaps"
	"golang.org/x/image/font/gofont/gosmallcapsitalic"
	"golang.org/x/image/font/opentype"
	"golang.org/x/image/font/sfnt"
)

// Font families that ship as Go source.
//
// The Go fonts are BSD licensed and compiled in as source, so these need no
// font file at all. The medium weight and small caps earn their place on a
// label specifically: a heavier stem survives 203 dpi at small sizes far better
// than a regular one, and small caps fit more characters into a fixed width
// than upper case does without dropping to a size nobody can read.
// The names are unchanged from before the TrueType families were bundled, so
// labels that already reference them keep rendering.
const (
	FamilySans       = "sans"
	FamilySansMedium = "sans medium"
	FamilySmallCaps  = "small caps"
	FamilyMono       = "mono"
)

// FamilyDefault is what a new text object starts with.
//
// Liberation Sans rather than one of the Go fonts: it is drawn and hinted for
// print, and at 203 dpi that shows.
const FamilyDefault = "liberation sans"

// embeddedFonts holds the bundled TrueType families.
//
// Every one is SIL Open Font License 1.1, Apache 2.0, the permissive Bitstream
// Vera licence, or public domain, and every licence text is embedded alongside
// the fonts it covers.
//
// They are drawn and hinted for print rather than for screens, which at 203 dpi
// is a visible difference. The condensed faces matter most: a label is short and
// narrow, and a condensed face fits appreciably more characters across it. OCR-A
// and OCR-B are here because the printer has both in firmware, so a label that
// needs a machine-readable line can now be designed against the same shapes.
//
//go:embed fonts/*.ttf
var embeddedFonts embed.FS

// variant identifies one face within a family.
type variant struct {
	family string
	bold   bool
	italic bool
}

// FontSet resolves a family name and style to a font, and opens faces at a
// requested size.
//
// It caches parsed fonts but deliberately does not cache faces. A face carries
// a glyph buffer that is not safe for concurrent use, and the API renders
// several labels at once, so a shared face would be a data race. Parsing is the
// expensive part and that is what the cache holds; opening a face on top of an
// already parsed font is cheap.
type FontSet struct {
	fonts map[variant]*sfnt.Font
	// sources reads a face back as bytes, so the same font the renderer uses
	// can be served to a browser. The bytes are re-read rather than retained,
	// because a font is served once per browser cache and holding a second copy
	// of thirty megabytes to save that is a poor trade.
	sources map[variant]func() ([]byte, error)
	// titles holds each family's name as its designer capitalised it, keyed
	// by the lowercased name that labels store.
	titles map[string]string
}

// Face names one available face.
type Face struct {
	Family string `json:"family"`
	Bold   bool   `json:"bold"`
	Italic bool   `json:"italic"`
}

// Style returns the face's style as a URL path segment.
func (f Face) Style() string {
	switch {
	case f.Bold && f.Italic:
		return "bolditalic"
	case f.Bold:
		return "bold"
	case f.Italic:
		return "italic"
	}
	return "regular"
}

// Faces returns every available face, sorted by family and then by style.
func (fs *FontSet) Faces() []Face {
	faces := make([]Face, 0, len(fs.fonts))
	for v := range fs.fonts {
		faces = append(faces, Face{Family: v.family, Bold: v.bold, Italic: v.italic})
	}

	sort.Slice(faces, func(i, j int) bool {
		if faces[i].Family != faces[j].Family {
			return faces[i].Family < faces[j].Family
		}
		return faces[i].Style() < faces[j].Style()
	})
	return faces
}

// Bytes returns the font file for a face.
//
// This is what lets the designer set an edit box in the same font the renderer
// will use. The two will still not look identical — the browser antialiases and
// the printer cannot — but they share metrics, so a line breaks in the same
// place and text that fits the box on screen fits it on the label.
func (fs *FontSet) Bytes(family string, bold, italic bool) ([]byte, error) {
	read, ok := fs.sources[variant{family: strings.ToLower(family), bold: bold, italic: italic}]
	if !ok {
		return nil, fmt.Errorf("no such face: %q bold=%v italic=%v", family, bold, italic)
	}
	return read()
}

// NewFontSet returns a font set holding only the built-in families.
func NewFontSet() (*FontSet, error) {
	builtin := []struct {
		v   variant
		ttf []byte
	}{
		{variant{FamilySans, false, false}, goregular.TTF},
		{variant{FamilySans, true, false}, gobold.TTF},
		{variant{FamilySans, false, true}, goitalic.TTF},
		{variant{FamilySans, true, true}, gobolditalic.TTF},

		{variant{FamilySansMedium, false, false}, gomedium.TTF},
		{variant{FamilySansMedium, false, true}, gomediumitalic.TTF},
		// Medium has no bold of its own; the lookup falls back to Go Bold,
		// which is the next weight up and reads as the bold of this family.
		{variant{FamilySansMedium, true, false}, gobold.TTF},
		{variant{FamilySansMedium, true, true}, gobolditalic.TTF},

		{variant{FamilySmallCaps, false, false}, gosmallcaps.TTF},
		{variant{FamilySmallCaps, false, true}, gosmallcapsitalic.TTF},

		{variant{FamilyMono, false, false}, gomono.TTF},
		{variant{FamilyMono, true, false}, gomonobold.TTF},
		{variant{FamilyMono, false, true}, gomonoitalic.TTF},
		{variant{FamilyMono, true, true}, gomonobolditalic.TTF},
	}

	set := &FontSet{
		fonts:   make(map[variant]*sfnt.Font, len(builtin)),
		sources: make(map[variant]func() ([]byte, error), len(builtin)),
		titles:  map[string]string{},
	}
	for _, b := range builtin {
		f, err := sfnt.Parse(b.ttf)
		if err != nil {
			return nil, fmt.Errorf("parse built-in font %q: %w", b.v.family, err)
		}
		set.fonts[b.v] = f
		set.sources[b.v] = staticSource(b.ttf)
	}

	if err := set.loadEmbedded(); err != nil {
		return nil, err
	}
	return set, nil
}

// loadEmbedded registers the bundled TrueType families.
func (fs *FontSet) loadEmbedded() error {
	entries, err := embeddedFonts.ReadDir("fonts")
	if err != nil {
		return fmt.Errorf("read embedded fonts: %w", err)
	}

	for _, entry := range entries {
		if !strings.HasSuffix(entry.Name(), ".ttf") {
			continue
		}

		name := "fonts/" + entry.Name()

		data, err := embeddedFonts.ReadFile(name)
		if err != nil {
			return fmt.Errorf("read embedded font %q: %w", entry.Name(), err)
		}
		if err := fs.register(entry.Name(), data, embeddedSource(name)); err != nil {
			return err
		}
	}
	return nil
}

// LoadDir adds every TrueType and OpenType font in a directory, taking the
// family name and style from the font's own name table rather than from the
// file name. A missing directory is not an error: the font directory is
// optional configuration.
func (fs *FontSet) LoadDir(dir string) error {
	if dir == "" {
		return nil
	}

	if _, err := os.Stat(dir); os.IsNotExist(err) {
		return nil
	}

	// Walking rather than listing, so a font family that arrives as a folder of
	// weights can simply be dropped in whole.
	return filepath.WalkDir(dir, func(path string, entry iofs.DirEntry, err error) error {
		if err != nil {
			return fmt.Errorf("read font dir %q: %w", dir, err)
		}
		if entry.IsDir() {
			return nil
		}
		switch strings.ToLower(filepath.Ext(entry.Name())) {
		case ".ttf", ".otf":
			return fs.loadFile(path)
		}
		return nil
	})
}

// loadFile parses one font file from disk.
func (fs *FontSet) loadFile(path string) error {
	data, err := os.ReadFile(path)
	if err != nil {
		return fmt.Errorf("read font %q: %w", path, err)
	}
	return fs.register(path, data, fileSource(path))
}

// The three ways a face's bytes can be recovered.

func staticSource(data []byte) func() ([]byte, error) {
	return func() ([]byte, error) { return data, nil }
}

func embeddedSource(name string) func() ([]byte, error) {
	return func() ([]byte, error) { return embeddedFonts.ReadFile(name) }
}

func fileSource(path string) func() ([]byte, error) {
	return func() ([]byte, error) { return os.ReadFile(path) }
}

// register parses a font and files it under the family and style it declares.
//
// The name table is the source of truth rather than the file name, so a family
// dropped into the font directory appears under the name its designer gave it.
func (fs *FontSet) register(name string, data []byte, source func() ([]byte, error)) error {
	f, err := sfnt.Parse(data)
	if err != nil {
		return fmt.Errorf("parse font %q: %w", name, err)
	}

	var buf sfnt.Buffer

	family, err := f.Name(&buf, sfnt.NameIDFamily)
	if err != nil {
		return fmt.Errorf("font %q has no family name: %w", name, err)
	}

	// A missing subfamily is normal for some fonts; treat it as regular rather
	// than rejecting an otherwise usable file.
	subfamily, err := f.Name(&buf, sfnt.NameIDSubfamily)
	if err != nil {
		subfamily = "Regular"
	}

	// Some fonts get the legacy subfamily wrong — Caladea Bold Italic calls
	// itself "Italic" there — and say it correctly only in the typographic
	// one. That is only safe to trust when the typographic family is the same
	// as the legacy family; otherwise the style lives in the family name and
	// classify recovers it from there.
	if typoFamily, err := f.Name(&buf, sfnt.NameIDTypographicFamily); err == nil && typoFamily == family {
		if typoSubfamily, err := f.Name(&buf, sfnt.NameIDTypographicSubfamily); err == nil {
			subfamily = typoSubfamily
		}
	}

	v := classify(family, subfamily)
	fs.fonts[v] = f
	fs.sources[v] = source

	// classify only lowercases and trims a style suffix, so the declared name
	// cut to the same length is the family in its designer's capitalisation.
	declared := strings.TrimSpace(family)
	if len(declared) >= len(v.family) && strings.EqualFold(declared[:len(v.family)], v.family) {
		fs.titles[v.family] = declared[:len(v.family)]
	}
	return nil
}

// A family is filed by name, bold and italic and nothing else. A face whose
// weight falls between those — Medium, SemiBold, Black — lands on whichever of
// the two it is nearest and quietly replaces what was there. That is why the
// bundled families ship regular and bold only. A font directory holding a nine
// weight family will keep two of them; adding a weight axis is the fix if that
// ever matters.

// splitFamilies are faces whose family name carries the style and cannot be
// recovered from it by rule.
//
// OCR-A ships as three families — OCRA, OCRABold, OCRAItalic — and OCR-B names
// its slanted face "OCR B L". Without this the font list would offer five
// entries that cannot be bolded or italicised instead of two that can.
var splitFamilies = map[string]variant{
	"ocra":       {"ocr-a", false, false},
	"ocrabold":   {"ocr-a", true, false},
	"ocraitalic": {"ocr-a", false, true},
	"ocr b":      {"ocr-b", false, false},
	"ocr b l":    {"ocr-b", false, true},
}

// styleSuffixes are the words a family name ends with when the style has been
// folded into it, longest first so "bold italic" wins over "italic".
var styleSuffixes = []struct {
	suffix string
	bold   bool
	italic bool
}{
	{" bold italic", true, true},
	{" bold oblique", true, true},
	{" italic", false, true},
	{" oblique", false, true},
	{" slanted", false, true},
	{" bold", true, false},
}

// plainStyles are the subfamily names that mean "no style applied".
var plainStyles = map[string]bool{"regular": true, "medium": true, "book": true, "": true}

// classify decides which family and style a font belongs to.
//
// Most fonts say so plainly: family "Libre Franklin", subfamily "Bold Italic".
// Some fold the style into the family instead — "Libre Franklin Italic" with a
// subfamily of "Regular" — and taken at face value that produces a second
// family holding one face, which the interface then offers as a separate
// choice that cannot be un-italicised.
func classify(declaredFamily, declaredSubfamily string) variant {
	family := strings.ToLower(strings.TrimSpace(declaredFamily))
	style := strings.ToLower(strings.TrimSpace(declaredSubfamily))

	if split, ok := splitFamilies[family]; ok {
		return split
	}

	v := variant{
		family: family,
		bold:   strings.Contains(style, "bold"),
		italic: isSlanted(style),
	}

	// Only when the subfamily claims no style of its own; otherwise a family
	// genuinely named for a style would lose part of its name.
	if plainStyles[style] {
		for _, suffix := range styleSuffixes {
			if trimmed, found := strings.CutSuffix(v.family, suffix.suffix); found {
				return variant{family: trimmed, bold: suffix.bold, italic: suffix.italic}
			}
		}
	}
	return v
}

// isSlanted reports whether a subfamily name describes an angled face.
//
// Three words for the same thing, and a font that uses the third would
// otherwise be filed as a second regular and quietly replace the first.
func isSlanted(style string) bool {
	for _, word := range []string{"italic", "oblique", "slanted"} {
		if strings.Contains(style, word) {
			return true
		}
	}
	return false
}

// Families returns the available family names, sorted.
func (fs *FontSet) Families() []string {
	seen := map[string]struct{}{}
	for v := range fs.fonts {
		seen[v.family] = struct{}{}
	}

	families := make([]string, 0, len(seen))
	for f := range seen {
		families = append(families, f)
	}
	sort.Strings(families)
	return families
}

// builtinTitles names the families that have no name table to take a title
// from, or whose declared name is split across several families.
var builtinTitles = map[string]string{
	FamilySans:       "Go Sans",
	FamilySansMedium: "Go Sans Medium",
	FamilySmallCaps:  "Go Small Caps",
	FamilyMono:       "Go Mono",
	"ocr-a":          "OCR-A",
	"ocr-b":          "OCR-B",
}

// substitutes names the commercial font each metric-compatible family stands
// in for. Each one has the same advance widths as the font it replaces, so a
// label laid out for Arial wraps identically in Arimo or Liberation Sans.
var substitutes = map[string]string{
	"arimo":            "Arial",
	"liberation sans":  "Arial",
	"tinos":            "Times New Roman",
	"liberation serif": "Times New Roman",
	"cousine":          "Courier New",
	"liberation mono":  "Courier New",
	"carlito":          "Calibri",
	"caladea":          "Cambria",
}

// stickerFamilies are the families recommended for large sticker text.
//
// Each has a real bold and stays legible large on a 203 dpi head: no
// hairlines, open apertures. Condensed faces lead because a sticker is a
// short strip and they fit more characters across it.
var stickerFamilies = map[string]bool{
	"barlow condensed":        true,
	"roboto condensed":        true,
	"ibm plex sans condensed": true,
	"fira sans condensed":     true,
	"archivo narrow":          true,
	"oswald":                  true,
	"dejavu sans condensed":   true,
	"atkinson hyperlegible":   true,
	"liberation sans":         true,
	"overpass":                true,
}

// FontName pairs the family a label stores with the name shown for it.
type FontName struct {
	Family string `json:"family"`
	Name   string `json:"name"`
	// Sticker marks a family recommended for large sticker text.
	Sticker bool `json:"sticker"`
}

// DisplayName returns the name to show for a family. A metric-compatible
// substitute is listed under the font it copies, with its own name in
// parentheses, because that is the name people look for.
func (fs *FontSet) DisplayName(family string) string {
	title, ok := builtinTitles[family]
	if !ok {
		title, ok = fs.titles[family]
	}
	if !ok {
		title = family
	}

	original, ok := substitutes[family]
	if !ok {
		return title
	}
	return fmt.Sprintf("%s (%s)", original, title)
}

// Names returns every family with its display name, sorted by display name so
// the substitutes sit under the fonts they copy.
func (fs *FontSet) Names() []FontName {
	families := fs.Families()

	names := make([]FontName, 0, len(families))
	for _, family := range families {
		names = append(names, FontName{
			Family:  family,
			Name:    fs.DisplayName(family),
			Sticker: stickerFamilies[family],
		})
	}

	sort.Slice(names, func(i, j int) bool {
		return strings.ToLower(names[i].Name) < strings.ToLower(names[j].Name)
	})
	return names
}

// Face opens a face for the given family and style at a size in points.
//
// When the exact style is missing it falls back to the regular weight of the
// same family rather than failing: a label that asked for bold italic should
// still print, just without the emphasis.
func (fs *FontSet) Face(family string, bold, italic bool, sizePt float64, dpi int, hinting font.Hinting) (font.Face, error) {
	if sizePt <= 0 {
		return nil, fmt.Errorf("font size must be positive, got %g pt", sizePt)
	}
	if dpi <= 0 {
		return nil, fmt.Errorf("dpi must be positive, got %d", dpi)
	}

	f, err := fs.lookup(family, bold, italic)
	if err != nil {
		return nil, err
	}

	face, err := opentype.NewFace(f, &opentype.FaceOptions{
		Size:    sizePt,
		DPI:     float64(dpi),
		Hinting: hinting,
	})
	if err != nil {
		return nil, fmt.Errorf("open face %q at %g pt: %w", family, sizePt, err)
	}
	return face, nil
}

// lookup finds the closest available font for a family and style.
func (fs *FontSet) lookup(family string, bold, italic bool) (*sfnt.Font, error) {
	if family == "" {
		family = FamilySans
	}
	family = strings.ToLower(family)

	candidates := []variant{
		{family, bold, italic},
		{family, bold, false},
		{family, false, italic},
		{family, false, false},
	}
	for _, c := range candidates {
		if f, ok := fs.fonts[c]; ok {
			return f, nil
		}
	}
	return nil, fmt.Errorf("unknown font family %q", family)
}
