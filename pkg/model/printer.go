package model

import (
	"fmt"
	"net/url"
	"strings"
)

// Printer is a configured output device.
//
// Transport is a URL naming how to reach it rather than a device handle, so a
// printer can be configured on a machine that is not currently attached to it
// and so tests can point at a discard or file sink. An absolute device path
// such as /dev/usb/lp0 is also accepted: it is what discovery reports for a
// printer found through a Linux character device, and the driver takes it as
// shorthand for dev:///dev/usb/lp0.
type Printer struct {
	ID        string `db:"id"         json:"id"`
	Name      string `db:"name"       json:"name"`
	Transport string `db:"transport"  json:"transport"`
	DPI       int    `db:"dpi"        json:"dpi"`
	// Density is the TSPL heat setting, 0-15. Higher is darker.
	Density int `db:"density" json:"density"`
	// Speed is the TSPL print speed in inches per second.
	Speed int `db:"speed" json:"speed"`
	// Rotate180 turns the artwork on the media, which also swaps which edge of
	// the label leaves the printer first. Which one is wanted depends on how
	// the printer is set up and on how labels are read coming off it.
	Rotate180 bool `db:"rotate_180" json:"rotate180"`
	// OffsetXMM moves the print across the label, in millimetres; positive is
	// to the right as the label comes out. It corrects for where this printer
	// puts the stock under its head, which can leave centred artwork off centre
	// on paper.
	OffsetXMM float64 `db:"offset_x_mm" json:"offsetXMm"`
	// MediaID is the stock currently loaded in the printer. Empty means nobody
	// has said, which is different from saying it is loaded with nothing: the
	// application warns on a mismatch and stays quiet when it does not know.
	MediaID   string   `db:"media_id" json:"mediaId"`
	CreatedAt UnixTime `db:"created_at" json:"createdAt"`
	UpdatedAt UnixTime `db:"updated_at" json:"updatedAt"`
}

// maxOffsetMM bounds the print offset. Misalignment from the guides is a few
// millimetres; anything near this is a typo, and would push most of a label off
// the paper.
const maxOffsetMM = 10.0

// Validate checks that the printer configuration is usable.
func (p Printer) Validate() error {
	if p.ID == "" {
		return fmt.Errorf("printer has no id")
	}

	if err := validTransport(p.Transport); err != nil {
		return fmt.Errorf("printer %q: %w", p.ID, err)
	}

	if p.DPI <= 0 {
		return fmt.Errorf("printer %q: dpi must be positive, got %d", p.ID, p.DPI)
	}
	if p.Density < 0 || p.Density > 15 {
		return fmt.Errorf("printer %q: density must be 0-15, got %d", p.ID, p.Density)
	}
	if p.OffsetXMM < -maxOffsetMM || p.OffsetXMM > maxOffsetMM {
		return fmt.Errorf("printer %q: offset must be within %g mm, got %g", p.ID, maxOffsetMM, p.OffsetXMM)
	}
	return nil
}

// validTransport accepts a URL with a scheme, or an absolute device path.
func validTransport(transport string) error {
	if strings.HasPrefix(transport, "/") {
		return nil
	}

	u, err := url.Parse(transport)
	if err != nil {
		return fmt.Errorf("transport %q: %w", transport, err)
	}
	if u.Scheme == "" {
		return fmt.Errorf("transport %q is neither a URL nor a device path", transport)
	}
	return nil
}
