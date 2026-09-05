// Package printer carries a print job to a physical device.
//
// A printer is addressed by URL rather than by a device handle, so one can be
// configured on a machine that is not currently attached to it, and so tests
// and dry runs have somewhere harmless to send bytes.
package printer

import (
	"errors"
	"fmt"
	"io"
	"net/url"
)

// ErrNoStatus is returned by Read on transports that have no back channel.
var ErrNoStatus = errors.New("transport has no status channel")

// Transport is a bidirectional connection to a printer.
//
// TSPL status queries are answered on the same connection the job goes out on,
// so a transport that can read is worth having even before anything uses it.
// Transports that cannot read return ErrNoStatus rather than blocking forever.
type Transport interface {
	io.ReadWriteCloser
}

// The transport URL schemes.
const (
	// SchemeNull discards everything written. For tests and dry runs.
	SchemeNull = "null"
	// SchemeFile writes to a path, which on Linux includes the printer's
	// character device at /dev/usb/lp0.
	SchemeFile = "file"
	// SchemeTCP connects to a network print server, conventionally on 9100.
	SchemeTCP = "tcp"
	// SchemeUSB addresses the printer over USB directly. Not implemented yet;
	// it arrives with the xprinter driver library.
	SchemeUSB = "usb"
)

// Open connects to the printer named by a transport URL.
func Open(rawURL string) (Transport, error) {
	u, err := url.Parse(rawURL)
	if err != nil {
		return nil, fmt.Errorf("parse transport %q: %w", rawURL, err)
	}

	switch u.Scheme {
	case SchemeNull:
		return nullTransport{}, nil

	case SchemeFile:
		return openFile(u)

	case SchemeTCP:
		return openTCP(u)

	case SchemeUSB:
		return nil, fmt.Errorf("transport %q: usb is not implemented yet; use file:///dev/usb/lp0 on Linux", rawURL)
	}

	return nil, fmt.Errorf("transport %q: unknown scheme %q", rawURL, u.Scheme)
}
