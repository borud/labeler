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
// Liberation is SIL Open Font License 1.1 and DejaVu is the permissive
// Bitstream Vera licence, both of which allow redistribution inside a binary;
// the licence texts travel with them. They are here because they are drawn and
// hinted for print rather than for screens, which at 203 dpi is a visible
// difference — and because DejaVu Sans Condensed fits appreciably more
// characters across a label than anything else in the set.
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

	set := &FontSet{fonts: make(map[variant]*sfnt.Font, len(builtin))}
	for _, b := range builtin {
		f, err := sfnt.Parse(b.ttf)
		if err != nil {
			return nil, fmt.Errorf("parse built-in font %q: %w", b.v.family, err)
		}
		set.fonts[b.v] = f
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

		data, err := embeddedFonts.ReadFile("fonts/" + entry.Name())
		if err != nil {
			return fmt.Errorf("read embedded font %q: %w", entry.Name(), err)
		}
		if err := fs.register(entry.Name(), data); err != nil {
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
	return fs.register(path, data)
}

// register parses a font and files it under the family and style it declares.
//
// The name table is the source of truth rather than the file name, so a family
// dropped into the font directory appears under the name its designer gave it.
func (fs *FontSet) register(name string, data []byte) error {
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
	style := strings.ToLower(subfamily)

	fs.fonts[variant{
		family: strings.ToLower(family),
		bold:   strings.Contains(style, "bold"),
		italic: strings.Contains(style, "italic") || strings.Contains(style, "oblique"),
	}] = f
	return nil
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
