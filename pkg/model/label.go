package model

import (
	"database/sql/driver"
	"encoding/json"
	"fmt"
)

// Label is a label design: a fixed-size canvas holding an ordered list of
// objects. Later objects paint over earlier ones.
//
// The canvas is measured in dots rather than millimetres because object
// coordinates live on the printer's dot grid, and DPI is stored alongside so a
// label is self-describing: it can report its own physical size for the user
// interface, and it knows how to turn a point size into dots.
//
// The size is copied from the media rather than read through MediaID on every
// render. A label that outlives its media, or whose media is resized, still
// renders exactly as it was designed.
type Label struct {
	ID         string    `db:"id"          json:"id"`
	Name       string    `db:"name"        json:"name"`
	MediaID    string    `db:"media_id"    json:"mediaId"`
	DPI        int       `db:"dpi"         json:"dpi"`
	WidthDots  int       `db:"width_dots"  json:"widthDots"`
	HeightDots int       `db:"height_dots" json:"heightDots"`
	Objects    Objects   `db:"objects"     json:"objects"`
	IsTemplate bool      `db:"is_template" json:"isTemplate"`
	Params     ParamDefs `db:"params"      json:"params"`
	CreatedAt  UnixTime  `db:"created_at"  json:"createdAt"`
	UpdatedAt  UnixTime  `db:"updated_at"  json:"updatedAt"`
}

// NewLabelFor returns an empty label sized to fit media at the given
// resolution.
func NewLabelFor(id, name string, m Media, dpi int) Label {
	now := Now()
	return Label{
		ID:         id,
		Name:       name,
		MediaID:    m.ID,
		DPI:        dpi,
		WidthDots:  m.WidthDots(dpi),
		HeightDots: m.HeightDots(dpi),
		Objects:    Objects{},
		Params:     ParamDefs{},
		CreatedAt:  now,
		UpdatedAt:  now,
	}
}

// WidthMM returns the label width in millimetres, for display.
func (l Label) WidthMM() float64 { return DotsToMMAt(l.WidthDots, l.DPI) }

// HeightMM returns the label height in millimetres, for display.
func (l Label) HeightMM() float64 { return DotsToMMAt(l.HeightDots, l.DPI) }

// ParamDef declares a named slot that a template binds at print time.
//
// Slots are referenced from object content as {{name}}, which keeps
// substitution uniform across text, barcode and QR payloads without needing a
// separate binding table.
type ParamDef struct {
	Name    string `json:"name"`
	Label   string `json:"label,omitempty"`
	Default string `json:"default,omitempty"`
}

// ParamDefs is a label's parameter declarations, persisted as JSON alongside
// the objects for the same reasons.
type ParamDefs []ParamDef

// Value implements driver.Valuer.
func (p ParamDefs) Value() (driver.Value, error) {
	if p == nil {
		p = ParamDefs{}
	}
	b, err := json.Marshal([]ParamDef(p))
	if err != nil {
		return nil, fmt.Errorf("marshal params: %w", err)
	}
	return string(b), nil
}

// Scan implements sql.Scanner.
func (p *ParamDefs) Scan(src any) error {
	var data []byte
	switch v := src.(type) {
	case []byte:
		data = v
	case string:
		data = []byte(v)
	case nil:
		*p = ParamDefs{}
		return nil
	default:
		return fmt.Errorf("cannot scan %T into ParamDefs", src)
	}

	params := ParamDefs{}
	if err := json.Unmarshal(data, &params); err != nil {
		return fmt.Errorf("unmarshal params: %w", err)
	}
	*p = params
	return nil
}

// Validate checks the label canvas and every object it contains.
func (l Label) Validate() error {
	if l.ID == "" {
		return fmt.Errorf("label has no id")
	}
	if l.DPI <= 0 {
		return fmt.Errorf("label %q: dpi must be positive, got %d", l.ID, l.DPI)
	}
	if l.WidthDots <= 0 || l.HeightDots <= 0 {
		return fmt.Errorf("label %q: size must be positive, got %dx%d dots", l.ID, l.WidthDots, l.HeightDots)
	}

	seen := make(map[string]struct{}, len(l.Objects))
	for _, o := range l.Objects {
		if err := o.Validate(); err != nil {
			return fmt.Errorf("label %q: %w", l.ID, err)
		}
		if _, dup := seen[o.ID]; dup {
			return fmt.Errorf("label %q: duplicate object id %q", l.ID, o.ID)
		}
		seen[o.ID] = struct{}{}
	}
	return nil
}
