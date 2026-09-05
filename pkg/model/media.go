package model

import "fmt"

// MediaKind is how the printer finds the start of the next label.
type MediaKind string

// The media detection modes TSPL supports.
const (
	// MediaGap is die-cut stock with a translucent gap between labels.
	MediaGap MediaKind = "gap"
	// MediaBLine is stock with a printed black mark on the back.
	MediaBLine MediaKind = "bline"
	// MediaContinuous is unmarked stock cut to length.
	MediaContinuous MediaKind = "continuous"
)

// Valid reports whether k is a known media kind.
func (k MediaKind) Valid() bool {
	switch k {
	case MediaGap, MediaBLine, MediaContinuous:
		return true
	}
	return false
}

// Media is a stock definition: the physical label size and how the printer
// detects label boundaries.
//
// Dimensions are millimetres because that is how label stock is specified and
// bought. Dots are derived at the resolution of whatever printer the media is
// used on, which also keeps a media definition usable on a 300 dpi printer
// later without rewriting it.
type Media struct {
	ID       string  `db:"id"        json:"id"`
	Name     string  `db:"name"      json:"name"`
	WidthMM  float64 `db:"width_mm"  json:"widthMm"`
	HeightMM float64 `db:"height_mm" json:"heightMm"`
	// GapMM is the gap height for MediaGap, or the black mark height for
	// MediaBLine. Unused for MediaContinuous.
	GapMM float64 `db:"gap_mm" json:"gapMm"`
	// OffsetMM shifts the cut or tear position. Usually zero.
	OffsetMM  float64   `db:"offset_mm"  json:"offsetMm"`
	Kind      MediaKind `db:"kind"       json:"kind"`
	CreatedAt UnixTime  `db:"created_at" json:"createdAt"`
	UpdatedAt UnixTime  `db:"updated_at" json:"updatedAt"`
}

// WidthDots returns the label width in dots at the given resolution.
func (m Media) WidthDots(dpi int) int { return MMToDotsAt(m.WidthMM, dpi) }

// HeightDots returns the label height in dots at the given resolution.
func (m Media) HeightDots(dpi int) int { return MMToDotsAt(m.HeightMM, dpi) }

// GapDots returns the gap or black mark height in dots at the given resolution.
func (m Media) GapDots(dpi int) int { return MMToDotsAt(m.GapMM, dpi) }

// OffsetDots returns the tear offset in dots at the given resolution.
func (m Media) OffsetDots(dpi int) int { return MMToDotsAt(m.OffsetMM, dpi) }

// Validate checks that the media describes a printable stock.
func (m Media) Validate() error {
	if m.ID == "" {
		return fmt.Errorf("media has no id")
	}
	if !m.Kind.Valid() {
		return fmt.Errorf("media %q: unknown kind %q", m.ID, m.Kind)
	}
	if m.WidthMM <= 0 || m.HeightMM <= 0 {
		return fmt.Errorf("media %q: size must be positive, got %gx%g mm", m.ID, m.WidthMM, m.HeightMM)
	}
	if m.GapMM < 0 {
		return fmt.Errorf("media %q: negative gap %g mm", m.ID, m.GapMM)
	}
	return nil
}
