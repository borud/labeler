// Package tspl emits TSPL, the command language of TSC and Xprinter thermal
// label printers.
//
// Only the commands a raster-first designer needs are here. The label is
// rendered host-side and sent as a single BITMAP, so none of the printer's own
// text, barcode or shape commands are used. See plan/research.md for why.
package tspl

import (
	"fmt"
	"io"
	"strconv"

	"github.com/borud/tspl/pkg/raster"
)

// Terminator ends every TSPL command line.
const Terminator = "\r\n"

// BitmapMode selects how a BITMAP composites with what is already in the
// printer's image buffer.
type BitmapMode int

// The BITMAP compositing modes.
const (
	ModeOverwrite BitmapMode = 0
	ModeOr        BitmapMode = 1
	ModeXOR       BitmapMode = 2
)

// Writer emits TSPL commands to an underlying writer.
//
// Errors are sticky, in the manner of bufio.Writer: the first failure is
// remembered, every later call becomes a no-op, and the caller checks once at
// the end with Err. A TSPL job is a straight run of a dozen commands with no
// branching, so checking each one would triple the size of every caller without
// telling anyone anything new.
type Writer struct {
	w   io.Writer
	err error
}

// NewWriter returns a Writer that emits to w.
func NewWriter(w io.Writer) *Writer {
	return &Writer{w: w}
}

// Err returns the first error that occurred, if any.
func (w *Writer) Err() error { return w.err }

// SizeDots declares the label size.
//
// Dots are used rather than millimetres because the document is authored in
// dots; converting would introduce a rounding error in the one command that
// decides how much of the label the printer will accept. The "dot" unit needs
// firmware V6.27 EZ or later.
func (w *Writer) SizeDots(width, height int) {
	w.command("SIZE ", strconv.Itoa(width), " dot,", strconv.Itoa(height), " dot")
}

// GapDots declares the gap between labels on die-cut stock.
func (w *Writer) GapDots(gap, offset int) {
	w.command("GAP ", strconv.Itoa(gap), " dot,", strconv.Itoa(offset), " dot")
}

// BLineDots declares the black mark height on marked stock.
func (w *Writer) BLineDots(mark, offset int) {
	w.command("BLINE ", strconv.Itoa(mark), " dot,", strconv.Itoa(offset), " dot")
}

// Direction sets the print direction and mirroring. The direction selects which
// end of the label leaves the printer first.
func (w *Writer) Direction(n int, mirror bool) {
	m := "0"
	if mirror {
		m = "1"
	}
	w.command("DIRECTION ", strconv.Itoa(n), ",", m)
}

// Reference moves the origin.
func (w *Writer) Reference(x, y int) {
	w.command("REFERENCE ", strconv.Itoa(x), ",", strconv.Itoa(y))
}

// Density sets the print heat, 0 to 15. Higher is darker.
func (w *Writer) Density(n int) {
	w.command("DENSITY ", strconv.Itoa(n))
}

// Speed sets the print speed in inches per second.
func (w *Writer) Speed(n int) {
	w.command("SPEED ", strconv.Itoa(n))
}

// Cls clears the image buffer. It must follow SIZE.
func (w *Writer) Cls() {
	w.command("CLS")
}

// Bitmap sends an image to the printer's buffer.
//
// The width is given in bytes, not dots, and the raw bytes follow the final
// comma with no separator — TSPL's one binary command, wedged into an otherwise
// line-oriented protocol. The bitmap is inverted on the way out because TSPL
// treats a clear bit as a black dot.
func (w *Writer) Bitmap(x, y int, bm *raster.Bitmap, mode BitmapMode) {
	if w.err != nil {
		return
	}

	w.write(fmt.Sprintf("BITMAP %d,%d,%d,%d,%d,", x, y, bm.Stride, bm.Height, mode))
	w.writeBytes(bm.TSPLBits())
	w.write(Terminator)
}

// Print prints the image buffer.
func (w *Writer) Print(sets, copies int) {
	w.command("PRINT ", strconv.Itoa(sets), ",", strconv.Itoa(copies))
}

// command writes the concatenated parts followed by a terminator.
func (w *Writer) command(parts ...string) {
	if w.err != nil {
		return
	}
	for _, p := range parts {
		w.write(p)
	}
	w.write(Terminator)
}

func (w *Writer) write(s string) {
	w.writeBytes([]byte(s))
}

func (w *Writer) writeBytes(b []byte) {
	if w.err != nil {
		return
	}
	if _, err := w.w.Write(b); err != nil {
		w.err = fmt.Errorf("write tspl: %w", err)
	}
}
