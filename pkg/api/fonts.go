package api

import (
	"bytes"
	"fmt"
	"net/http"
	"net/url"
	"strconv"
	"strings"
)

// fontCacheControl is long because a face never changes within a build. The
// stylesheet names each file, so a new build that ships different fonts changes
// the URLs rather than serving stale bytes under the old ones.
const fontCacheControl = "public, max-age=31536000, immutable"

// listFonts reports the font families available for text objects, so the
// designer offers exactly what the renderer can actually use.
func (s *Server) listFonts(w http.ResponseWriter, _ *http.Request) {
	writeJSON(w, http.StatusOK, s.fonts.Families())
}

// fontStylesheet generates @font-face rules for every available face.
//
// This is what lets the designer set text in the same font the renderer will
// use. The two will never look identical — the browser antialiases and the
// printer has one bit per dot — but they share metrics, so a line wraps in the
// same place and text that fits on screen fits on the label.
//
// Declaring every face costs nothing: a browser fetches a font only when
// something on the page is actually set in it.
func (s *Server) fontStylesheet(w http.ResponseWriter, _ *http.Request) {
	var css bytes.Buffer

	css.WriteString("/* Generated from the fonts compiled into this binary. */\n")
	for _, face := range s.fonts.Faces() {
		fmt.Fprintf(&css, `
@font-face {
  font-family: %q;
  src: url("/api/fonts/%s/%s.ttf") format("truetype");
  font-weight: %s;
  font-style: %s;
  font-display: block;
}
`,
			face.Family,
			url.PathEscape(face.Family),
			face.Style(),
			weight(face.Bold),
			style(face.Italic),
		)
	}

	w.Header().Set("Content-Type", "text/css; charset=utf-8")
	w.Header().Set("Cache-Control", fontCacheControl)
	w.Header().Set("Content-Length", strconv.Itoa(css.Len()))
	w.Write(css.Bytes())
}

// fontFile serves one face.
func (s *Server) fontFile(w http.ResponseWriter, r *http.Request) {
	// Family names contain spaces. The stylesheet escapes them and the router
	// decodes path values, so this arrives as the name the font declared.
	family := r.PathValue("family")

	bold, italic, err := parseStyle(strings.TrimSuffix(r.PathValue("style"), ".ttf"))
	if err != nil {
		writeError(w, s.log, http.StatusBadRequest, err)
		return
	}

	data, err := s.fonts.Bytes(family, bold, italic)
	if err != nil {
		writeError(w, s.log, http.StatusNotFound, err)
		return
	}

	w.Header().Set("Content-Type", "font/ttf")
	w.Header().Set("Cache-Control", fontCacheControl)
	w.Header().Set("Content-Length", strconv.Itoa(len(data)))
	w.Write(data)
}

func parseStyle(style string) (bold, italic bool, err error) {
	switch style {
	case "regular":
		return false, false, nil
	case "bold":
		return true, false, nil
	case "italic":
		return false, true, nil
	case "bolditalic":
		return true, true, nil
	}
	return false, false, fmt.Errorf("unknown font style %q", style)
}

func weight(bold bool) string {
	if bold {
		return "700"
	}
	return "400"
}

func style(italic bool) string {
	if italic {
		return "italic"
	}
	return "normal"
}
