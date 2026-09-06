// Package printer carries a print job to a physical device.
//
// The transports themselves come from github.com/borud/xprinter, which is the
// driver library for this hardware and already knows how to find a printer on
// USB, on the network and as a character device. This package is a thin adapter
// over it: it adds a discard target for tests and dry runs, and keeps the rest
// of the application from depending on the driver's types directly.
package printer

import (
	"context"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"strings"

	"github.com/borud/xprinter/pkg/transport"
)

// ErrNoStatus is returned by Read on transports that have no back channel.
var ErrNoStatus = errors.New("transport has no status channel")

// Transport is a bidirectional connection to a printer.
//
// TSPL status queries are answered on the same connection the job goes out on,
// so a transport that can read is worth having. Transports that cannot read
// return an error rather than blocking forever.
type Transport interface {
	io.ReadWriteCloser
}

// SchemeNull discards everything written to it, for tests and dry runs. Every
// other scheme is whatever the driver library registers.
const SchemeNull = "null"

// Device is a printer that discovery found.
type Device struct {
	// Target is the string to print to.
	Target  string `json:"target"`
	Vendor  string `json:"vendor,omitempty"`
	Product string `json:"product,omitempty"`
	Serial  string `json:"serial,omitempty"`
}

// Name returns a label for the device, falling back to the target when the
// device would not answer its string descriptors.
func (d Device) Name() string {
	switch {
	case d.Vendor != "" && d.Product != "":
		return d.Vendor + " " + d.Product
	case d.Product != "":
		return d.Product
	case d.Vendor != "":
		return d.Vendor
	}
	return d.Target
}

// Schemes returns the transport schemes this build can open.
//
// It is build dependent on purpose: USB discovery needs cgo and libusb, which
// are present on a developer's machine and pointless on the Raspberry Pi, where
// the printer appears as a character device instead.
func Schemes() []string {
	return append([]string{SchemeNull}, transport.Schemes()...)
}

// Discover enumerates the printers attached to this machine.
//
// A backend that cannot enumerate is skipped rather than failing the scan, so a
// missing USB permission does not hide a printer on the network.
func Discover(ctx context.Context) ([]Device, error) {
	found, err := transport.Discover(ctx)
	if err != nil {
		return nil, fmt.Errorf("discover printers: %w", err)
	}

	devices := make([]Device, 0, len(found))
	for _, d := range found {
		devices = append(devices, Device{
			Target:  d.Target,
			Vendor:  d.Vendor,
			Product: d.Product,
			Serial:  d.Serial,
		})
	}
	return devices, nil
}

// Open connects to the printer named by a target.
func Open(ctx context.Context, target string, log *slog.Logger) (Transport, error) {
	if log == nil {
		log = slog.Default()
	}
	if isNull(target) {
		return nullTransport{}, nil
	}

	t, err := transport.Open(ctx, target, log)
	if err != nil {
		return nil, fmt.Errorf("open printer %q: %w", target, err)
	}
	return t, nil
}

func isNull(target string) bool {
	return target == SchemeNull+"://" || strings.HasPrefix(target, SchemeNull+"://")
}

// nullTransport discards everything written to it.
type nullTransport struct{}

func (nullTransport) Write(p []byte) (int, error) { return len(p), nil }
func (nullTransport) Read([]byte) (int, error)    { return 0, ErrNoStatus }
func (nullTransport) Close() error                { return nil }
