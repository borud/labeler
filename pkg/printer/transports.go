package printer

import (
	"fmt"
	"net"
	"net/url"
	"os"
	"time"
)

// dialTimeout bounds how long a network printer has to answer. Label printers
// are on a local network; anything slower than this is not coming.
const dialTimeout = 5 * time.Second

// nullTransport discards everything written to it.
type nullTransport struct{}

func (nullTransport) Write(p []byte) (int, error) { return len(p), nil }
func (nullTransport) Read([]byte) (int, error)    { return 0, ErrNoStatus }
func (nullTransport) Close() error                { return nil }

// openFile opens a path for writing.
//
// On Linux the printer appears as a character device at /dev/usb/lp0, which is
// readable as well, so this doubles as the zero-dependency USB transport there.
// The file is opened read-write when possible and write-only otherwise, so that
// pointing this at an ordinary file for a dry run still works.
func openFile(u *url.URL) (Transport, error) {
	path := u.Path
	if path == "" {
		path = u.Opaque
	}
	if path == "" {
		return nil, fmt.Errorf("file transport has no path")
	}

	if f, err := os.OpenFile(path, os.O_RDWR, 0); err == nil {
		return f, nil
	}

	f, err := os.OpenFile(path, os.O_WRONLY|os.O_CREATE|os.O_TRUNC, 0o644)
	if err != nil {
		return nil, fmt.Errorf("open printer device %q: %w", path, err)
	}
	return f, nil
}

// openTCP connects to a network print server, defaulting to the conventional
// raw printing port.
func openTCP(u *url.URL) (Transport, error) {
	address := u.Host
	if address == "" {
		return nil, fmt.Errorf("tcp transport has no host")
	}
	if u.Port() == "" {
		address = net.JoinHostPort(address, "9100")
	}

	conn, err := net.DialTimeout("tcp", address, dialTimeout)
	if err != nil {
		return nil, fmt.Errorf("connect to printer at %q: %w", address, err)
	}
	return conn, nil
}
