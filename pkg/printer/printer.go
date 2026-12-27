// Package printer carries a finished label to a physical device.
//
// Everything below the wire is github.com/borud/xprinter, the driver library
// for this hardware. This package is the seam: it converts between this
// application's types and the library's, serialises access per printer, and
// keeps the rest of the code from depending on the driver directly.
//
// The division of labour is the one the library documents for an application
// that lays labels out itself: pkg/raster produces the artwork, the library
// gets it onto paper. Nothing here emits TSPL — the library knows the printer's
// geometry and its traps, and a second emitter would not.
package printer

import (
	"context"
	"fmt"
	"image"
	"log/slog"
	"strings"
	"sync"

	libmodel "github.com/borud/xprinter/pkg/model"
	"github.com/borud/xprinter/pkg/tspl"
	"github.com/borud/xprinter/pkg/xprinter"

	"github.com/borud/labeler/pkg/model"
)

// Device is a printer that discovery found.
type Device struct {
	// ID identifies the physical printer and survives re-plugging. Store this,
	// never Target, which is only where the printer happens to be right now.
	ID string `json:"id"`
	// Stable reports whether ID names this individual unit. It is false when
	// the printer gives no serial number, in which case ID tells models apart
	// but not units, and two identical printers collide.
	Stable    bool   `json:"stable"`
	Target    string `json:"target"`
	Transport string `json:"transport"`
	Name      string `json:"name"`
	Model     string `json:"model"`
	Serial    string `json:"serial,omitempty"`
	// HeadWidthDots is how much of the media the head can actually mark, which
	// is less than the widest stock the printer will feed. Content past it
	// disappears without the firmware complaining.
	HeadWidthDots int `json:"headWidthDots"`
	DotsPerMM     int `json:"dotsPerMm"`
	// Recognised is false when the geometry above is a family default rather
	// than a profile matched to this model.
	Recognised bool `json:"recognised"`
}

// Discover enumerates the label printers attached to this machine.
//
// The driver reports every USB printer, an office laser included. Only the ones
// this application can print on are returned — see labelPrinter — so the
// settings page and the print screen never offer a printer that would receive
// TSPL it cannot read.
//
// It reads descriptors only and holds nothing open, so it is safe to call while
// something else is printing. No printers is a normal state, not a failure.
func Discover(ctx context.Context) ([]Device, error) {
	found, err := xprinter.Discover(ctx)
	if err != nil {
		return nil, fmt.Errorf("discover printers: %w", err)
	}

	devices := make([]Device, 0, len(found))
	for _, d := range found {
		if !labelPrinter(d) {
			continue
		}
		devices = append(devices, deviceFrom(d))
	}
	return devices, nil
}

// tsplVendors are USB vendors whose printers speak TSPL.
var tsplVendors = map[uint16]string{
	0x2d37: "Xprinter",
	0x1203: "TSC",
}

// labelPrinter reports whether d is a printer this application can print on,
// which is one that speaks TSPL.
//
// Any one of three things is enough: a model the driver has a profile for, a
// vendor that makes TSPL printers, or TSPL among the languages the device
// advertises. No single one would do. The XP-420B advertises "CEZD", which
// does not mention TSPL; a printer found through /dev/usb/lp reports no vendor
// ID; and a clone from another maker has no profile. A laser printer or a DYMO
// has none of the three.
func labelPrinter(d xprinter.Device) bool {
	if d.Recognised {
		return true
	}
	if _, ok := tsplVendors[d.VendorID]; ok {
		return true
	}
	for _, command := range d.Commands {
		if strings.HasPrefix(strings.ToUpper(strings.TrimSpace(command)), "TSPL") {
			return true
		}
	}
	return false
}

func deviceFrom(d xprinter.Device) Device {
	name := d.Model
	if d.Manufacturer != "" && d.Model != "" {
		name = d.Manufacturer + " " + d.Model
	}
	if name == "" {
		name = d.Target
	}

	return Device{
		ID:            d.ID,
		Stable:        d.Stable,
		Target:        d.Target,
		Transport:     d.Transport,
		Name:          name,
		Model:         d.Model,
		Serial:        d.Serial,
		HeadWidthDots: d.Profile.HeadWidthDots,
		DotsPerMM:     d.Profile.DotsPerMM,
		Recognised:    d.Recognised,
	}
}

// Job is one label ready to go on paper.
type Job struct {
	Media  model.Media
	Image  image.Image
	Copies int
	// Density is print darkness, 0 to 15. Speed is inches per second. Zero
	// leaves the printer's current setting alone, which is what an
	// unconfigured printer should do.
	Density int
	Speed   int
	// Rotate180 turns the artwork on the media, which also swaps which edge of
	// the label leaves the printer first. Which one you want depends on the
	// printer's setup and on how the labels are read as they come off, so it
	// is a choice rather than a correctness matter.
	Rotate180 bool
	// OffsetXDots moves the artwork across the label, positive to the right
	// as the label leaves the printer. Whatever moves off an edge is lost.
	OffsetXDots int
}

// BuildJob produces the TSPL a label would be printed with, without needing a
// printer.
//
// This is what the download offers: the exact bytes, from the same code path
// that prints them.
func BuildJob(profile libmodel.Profile, job Job) ([]byte, error) {
	built, err := compose(profile, job)
	if err != nil {
		return nil, err
	}
	return built.Bytes(), nil
}

// Defaults the driver's own Label applies. Matched here so that leaving a
// printer unconfigured behaves the same whichever path builds the job.
const (
	defaultDensity = 8
	defaultSpeed   = 4
)

// compose lays the artwork onto a label and builds the job for it.
//
// The job is assembled from tspl.PageSetup rather than through Label.Job,
// which is otherwise the same thing: Label does not expose the print
// direction, and that is the one setting here that is genuinely the user's to
// make. Everything else, including the emission itself, is still the driver's.
func compose(profile libmodel.Profile, job Job) (*tspl.Job, error) {
	label := xprinter.NewLabel(profile, toLibraryMedia(job.Media))

	if err := fits(label.Bounds().Size(), job.Image.Bounds().Size(), profile); err != nil {
		return nil, err
	}
	label.DrawImage(image.Point{X: offsetX(job)}, job.Image)

	copies := job.Copies
	if copies < 1 {
		copies = 1
	}

	built := tspl.NewJob(tspl.PageSetup{
		Media:     toLibraryMedia(job.Media),
		Profile:   profile,
		Direction: direction(job.Rotate180),
		Density:   orDefault(job.Density, defaultDensity),
		Speed:     orDefault(job.Speed, defaultSpeed),
	})
	built.Bitmap(0, 0, label.Bitmap(), tspl.ModeOverwrite)
	built.Print(1, copies)

	return built, nil
}

// offsetX is where the artwork's left edge goes on the label.
//
// The offset is a physical correction: it says which way the print has to move
// as the label leaves the printer. DIRECTION 1 turns the whole label over, so
// moving the artwork right on the label moves it left on the paper, and the
// offset has to be turned over with it.
func offsetX(job Job) int {
	if job.Rotate180 {
		return -job.OffsetXDots
	}
	return job.OffsetXDots
}

// direction maps the rotation choice onto TSPL's DIRECTION.
//
// Under DIRECTION 0 the origin is the label's top-left, which is where the
// renderer draws from. DIRECTION 1 turns the image 180 degrees on the media.
func direction(rotate180 bool) int {
	if rotate180 {
		return 1
	}
	return 0
}

func orDefault(value, fallback int) int {
	if value > 0 {
		return value
	}
	return fallback
}

// DefaultProfile is used when no printer has been chosen, so a label can still
// be rendered and downloaded.
func DefaultProfile() libmodel.Profile {
	return libmodel.XP420B
}

// ProfileFor returns the geometry of a printer model, and whether it was known.
func ProfileFor(name string) (libmodel.Profile, bool) {
	return libmodel.ProfileFor(name)
}

// Print sends a rendered label to a printer.
//
// target is anything the library can resolve: a stored transport URL, a device
// id, a serial, or a model name. The printer's state is checked first, so a
// job is not reported as printed into a machine that is out of paper.
func Print(ctx context.Context, target string, job Job, log *slog.Logger) error {
	if log == nil {
		log = slog.Default()
	}

	// One printer, one job at a time. The control channel is a single
	// request/reply stream with no request identifiers, so two callers would
	// read each other's replies.
	unlock := lockPrinter(target)
	defer unlock()

	p, err := open(ctx, target, log)
	if err != nil {
		return err
	}
	defer p.Close()

	if err := checkReady(ctx, p, log); err != nil {
		return err
	}

	// Composed against the printer's own profile rather than an assumed one,
	// so the head width check is the real one for this machine.
	built, err := compose(p.Profile(), job)
	if err != nil {
		return err
	}

	if err := p.Send(ctx, built); err != nil {
		return fmt.Errorf("print: %w", err)
	}
	return nil
}

// open resolves a target to a printer.
//
// A transport URL is opened directly; anything else is treated as a name to
// look the device up by, which is what makes a stored printer id survive being
// unplugged and moved to another port.
func open(ctx context.Context, target string, log *slog.Logger) (*xprinter.Printer, error) {
	if looksLikeTransport(target) {
		p, err := xprinter.Open(ctx, target, log)
		if err != nil {
			return nil, fmt.Errorf("open printer %q: %w", target, err)
		}
		return p, nil
	}

	device, err := xprinter.Find(ctx, target)
	if err != nil {
		return nil, fmt.Errorf("find printer %q: %w", target, err)
	}

	p, err := device.Open(ctx, log)
	if err != nil {
		return nil, fmt.Errorf("open printer %q: %w", device, err)
	}
	return p, nil
}

// checkReady refuses to print into a printer that says it cannot.
//
// A transport that cannot be read from cannot answer, and that is not a fault:
// treat an unanswered query as unknown and go ahead, which is what makes
// printing to a file or a socket still work.
func checkReady(ctx context.Context, p *xprinter.Printer, log *slog.Logger) error {
	status, err := p.Status(ctx)
	if err != nil {
		log.Debug("printer status unavailable, printing anyway", "err", err)
		return nil
	}
	if !status.OK() {
		return fmt.Errorf("the printer is not ready: %s", notReadyReason(status))
	}
	return nil
}

// notReadyReason says what a person standing at the printer should do about a
// status that refused a job. The raw codes follow in brackets, for anyone who
// needs them.
func notReadyReason(status xprinter.Status) string {
	var reason string
	switch status.MediaFault {
	case xprinter.MediaFaultPaperEmpty:
		reason = "it is out of labels, or cannot find them. If a roll was just changed, " +
			"calibrate it by holding FEED while switching it on"
	case xprinter.MediaFaultPaperJam:
		reason = "the labels are jammed"
	case xprinter.MediaFaultHeadOpen:
		reason = "the lid is open"
	case xprinter.MediaFaultRibbonEmpty, xprinter.MediaFaultRibbonJam:
		reason = "there is a ribbon fault"
	default:
		reason = "it reports an error"
	}
	switch status.Fault {
	case xprinter.FaultHeadOverheat, xprinter.FaultMotorOverheat:
		reason = "it is overheating; let it cool down"
	case xprinter.FaultCutterJam:
		reason = "the cutter is jammed"
	}
	return fmt.Sprintf("%s (%s)", reason, status)
}

// fits reports whether artwork will land on the label.
//
// The head is narrower than the widest stock the printer feeds and the firmware
// clips without complaining, so a label designed wider than the head loses its
// right-hand edge silently. Saying so is the whole point of checking.
func fits(label, artwork image.Point, profile libmodel.Profile) error {
	if artwork.X <= label.X && artwork.Y <= label.Y {
		return nil
	}
	return fmt.Errorf(
		"the label is %dx%d dots but this printer can only mark %dx%d; its head covers %d dots",
		artwork.X, artwork.Y, label.X, label.Y, profile.HeadWidthDots)
}

// toLibraryMedia converts stock to the driver's representation.
func toLibraryMedia(m model.Media) libmodel.Media {
	return libmodel.Media{
		WidthMM:     m.WidthMM,
		HeightMM:    m.HeightMM,
		GapMM:       m.GapMM,
		GapOffsetMM: m.OffsetMM,
		Type:        toLibraryMediaType(m.Kind),
	}
}

func toLibraryMediaType(kind model.MediaKind) libmodel.MediaType {
	switch kind {
	case model.MediaBLine:
		return libmodel.MediaBlackMark
	case model.MediaContinuous:
		return libmodel.MediaContinuous
	}
	return libmodel.MediaGap
}

// looksLikeTransport reports whether a target names a connection rather than a
// device to search for.
func looksLikeTransport(target string) bool {
	for _, prefix := range []string{"usb:", "tcp:", "file:", "/dev/", "null:"} {
		if len(target) >= len(prefix) && target[:len(prefix)] == prefix {
			return true
		}
	}
	return false
}

// printerLocks serialises access per target.
var printerLocks sync.Map

func lockPrinter(target string) func() {
	value, _ := printerLocks.LoadOrStore(target, &sync.Mutex{})
	mu := value.(*sync.Mutex)
	mu.Lock()
	return mu.Unlock
}
