package model

import (
	"fmt"
	"net/url"
)

// Printer is a configured output device.
//
// Transport is a URL naming how to reach it rather than a device handle, so a
// printer can be configured on a machine that is not currently attached to it
// and so tests can point at a discard or file sink.
type Printer struct {
	ID        string `db:"id"         json:"id"`
	Name      string `db:"name"       json:"name"`
	Transport string `db:"transport"  json:"transport"`
	DPI       int    `db:"dpi"        json:"dpi"`
	// Density is the TSPL heat setting, 0-15. Higher is darker.
	Density int `db:"density" json:"density"`
	// Speed is the TSPL print speed in inches per second.
	Speed int `db:"speed" json:"speed"`
	// Direction is the TSPL DIRECTION parameter, 0 or 1. It selects which end
	// of the label leaves the printer first.
	Direction int      `db:"direction"  json:"direction"`
	CreatedAt UnixTime `db:"created_at" json:"createdAt"`
	UpdatedAt UnixTime `db:"updated_at" json:"updatedAt"`
}

// Validate checks that the printer configuration is usable.
func (p Printer) Validate() error {
	if p.ID == "" {
		return fmt.Errorf("printer has no id")
	}

	u, err := url.Parse(p.Transport)
	if err != nil {
		return fmt.Errorf("printer %q: transport %q: %w", p.ID, p.Transport, err)
	}
	if u.Scheme == "" {
		return fmt.Errorf("printer %q: transport %q has no scheme", p.ID, p.Transport)
	}

	if p.DPI <= 0 {
		return fmt.Errorf("printer %q: dpi must be positive, got %d", p.ID, p.DPI)
	}
	if p.Density < 0 || p.Density > 15 {
		return fmt.Errorf("printer %q: density must be 0-15, got %d", p.ID, p.Density)
	}
	if p.Direction != 0 && p.Direction != 1 {
		return fmt.Errorf("printer %q: direction must be 0 or 1, got %d", p.ID, p.Direction)
	}
	return nil
}
