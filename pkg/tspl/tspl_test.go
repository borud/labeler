package tspl_test

import (
	"bytes"
	"errors"
	"strings"
	"testing"

	"github.com/borud/tspl/pkg/model"
	"github.com/borud/tspl/pkg/raster"
	"github.com/borud/tspl/pkg/tspl"
)

func mustBitmap(t *testing.T, w, h int) *raster.Bitmap {
	t.Helper()

	b, err := raster.New(w, h)
	if err != nil {
		t.Fatalf("raster.New: %v", err)
	}
	return b
}

func emit(t *testing.T, fn func(*tspl.Writer)) string {
	t.Helper()

	var buf bytes.Buffer
	w := tspl.NewWriter(&buf)
	fn(w)
	if err := w.Err(); err != nil {
		t.Fatalf("writer error: %v", err)
	}
	return buf.String()
}

func TestCommandsAreCRLFTerminated(t *testing.T) {
	got := emit(t, func(w *tspl.Writer) {
		w.Cls()
		w.Print(1, 1)
	})

	if want := "CLS\r\nPRINT 1,1\r\n"; got != want {
		t.Errorf("got %q, want %q", got, want)
	}
}

func TestSetupCommands(t *testing.T) {
	tests := []struct {
		name string
		emit func(*tspl.Writer)
		want string
	}{
		{"size", func(w *tspl.Writer) { w.SizeDots(400, 320) }, "SIZE 400 dot,320 dot\r\n"},
		{"gap", func(w *tspl.Writer) { w.GapDots(24, 0) }, "GAP 24 dot,0 dot\r\n"},
		{"bline", func(w *tspl.Writer) { w.BLineDots(16, 2) }, "BLINE 16 dot,2 dot\r\n"},
		{"direction", func(w *tspl.Writer) { w.Direction(1, false) }, "DIRECTION 1,0\r\n"},
		{"mirrored", func(w *tspl.Writer) { w.Direction(0, true) }, "DIRECTION 0,1\r\n"},
		{"reference", func(w *tspl.Writer) { w.Reference(10, 20) }, "REFERENCE 10,20\r\n"},
		{"density", func(w *tspl.Writer) { w.Density(8) }, "DENSITY 8\r\n"},
		{"speed", func(w *tspl.Writer) { w.Speed(4) }, "SPEED 4\r\n"},
		{"print", func(w *tspl.Writer) { w.Print(3, 2) }, "PRINT 3,2\r\n"},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			if got := emit(t, tt.emit); got != tt.want {
				t.Errorf("got %q, want %q", got, tt.want)
			}
		})
	}
}

func TestSizeUsesDotsNotMillimetres(t *testing.T) {
	// The document is authored in dots. Converting to millimetres here would
	// put a rounding error in the one command that decides how much of the
	// label the printer accepts.
	got := emit(t, func(w *tspl.Writer) { w.SizeDots(813, 407) })

	if !strings.Contains(got, "813 dot") || !strings.Contains(got, "407 dot") {
		t.Errorf("SIZE lost precision: %q", got)
	}
}

func TestBitmapHeaderAndPayload(t *testing.T) {
	// The 16 dot wide bitmap is two bytes per row, which is what the header
	// must report — BITMAP takes a width in bytes, not dots.
	bm := mustBitmap(t, 16, 2)
	bm.Set(0, 0, true)

	got := emit(t, func(w *tspl.Writer) { w.Bitmap(10, 20, bm, tspl.ModeOverwrite) })

	const header = "BITMAP 10,20,2,2,0,"
	if !strings.HasPrefix(got, header) {
		t.Fatalf("header = %q, want prefix %q", got, header)
	}

	payload := got[len(header) : len(got)-len(tspl.Terminator)]
	if len(payload) != 4 {
		t.Fatalf("payload is %d bytes, want 4", len(payload))
	}

	// TSPL treats a clear bit as a black dot, so the one ink dot at (0,0) must
	// appear as a cleared top bit in an otherwise set byte.
	if payload[0] != 0x7F || payload[1] != 0xFF {
		t.Errorf("first row = %#02x %#02x, want 0x7f 0xff", payload[0], payload[1])
	}
	if payload[2] != 0xFF || payload[3] != 0xFF {
		t.Errorf("second row = %#02x %#02x, want 0xff 0xff", payload[2], payload[3])
	}
	if !strings.HasSuffix(got, tspl.Terminator) {
		t.Error("BITMAP is not terminated")
	}
}

func TestBitmapPayloadIsNotEscaped(t *testing.T) {
	// The payload is raw binary in the middle of a line-oriented protocol.
	// Bytes that look like terminators or string delimiters must pass through
	// untouched, or the printer resynchronises in the wrong place and prints
	// garbage.
	bm := mustBitmap(t, 8, 4)

	// Set up rows that, once inverted, are exactly 0x0D, 0x0A, 0x00 and 0x22 —
	// carriage return, line feed, NUL and a double quote.
	for row, want := range []byte{0x0D, 0x0A, 0x00, 0x22} {
		for bit := range 8 {
			if want&(0x80>>bit) == 0 {
				bm.Set(bit, row, true)
			}
		}
	}

	got := emit(t, func(w *tspl.Writer) { w.Bitmap(0, 0, bm, tspl.ModeOverwrite) })

	const header = "BITMAP 0,0,1,4,0,"
	payload := []byte(got[len(header) : len(got)-len(tspl.Terminator)])

	if want := []byte{0x0D, 0x0A, 0x00, 0x22}; !bytes.Equal(payload, want) {
		t.Errorf("payload = % x, want % x", payload, want)
	}
}

func TestBitmapModes(t *testing.T) {
	bm := mustBitmap(t, 8, 1)

	for mode, want := range map[tspl.BitmapMode]string{
		tspl.ModeOverwrite: "BITMAP 0,0,1,1,0,",
		tspl.ModeOr:        "BITMAP 0,0,1,1,1,",
		tspl.ModeXOR:       "BITMAP 0,0,1,1,2,",
	} {
		got := emit(t, func(w *tspl.Writer) { w.Bitmap(0, 0, bm, mode) })
		if !strings.HasPrefix(got, want) {
			t.Errorf("mode %d: got %q, want prefix %q", mode, got, want)
		}
	}
}

// failingWriter fails after letting a fixed number of writes through.
type failingWriter struct {
	remaining int
}

var errFull = errors.New("device full")

func (f *failingWriter) Write(p []byte) (int, error) {
	if f.remaining <= 0 {
		return 0, errFull
	}
	f.remaining--
	return len(p), nil
}

func TestErrorsAreSticky(t *testing.T) {
	// The first failure must be remembered and every later call become a
	// no-op, so a caller can check once at the end.
	dst := &failingWriter{remaining: 1}
	w := tspl.NewWriter(dst)

	w.Cls()
	w.SizeDots(400, 320)
	w.Print(1, 1)

	if !errors.Is(w.Err(), errFull) {
		t.Errorf("Err() = %v, want it to wrap %v", w.Err(), errFull)
	}
}

func TestNoErrorOnSuccess(t *testing.T) {
	var buf bytes.Buffer
	w := tspl.NewWriter(&buf)
	w.Cls()

	if err := w.Err(); err != nil {
		t.Errorf("Err() = %v, want nil", err)
	}
}

func testMedia(kind model.MediaKind) model.Media {
	return model.Media{
		ID: "m", Name: "50x40", Kind: kind,
		WidthMM: 50, HeightMM: 40, GapMM: 3,
	}
}

func testPrinter() model.Printer {
	return model.Printer{
		ID: "p", Name: "XP-420B", Transport: "null://",
		DPI: model.DefaultDPI, Density: 8, Speed: 4, Direction: 1,
	}
}

func TestWriteJobSequence(t *testing.T) {
	var buf bytes.Buffer

	err := tspl.WriteJob(&buf, tspl.Job{
		Bitmap:  mustBitmap(t, 400, 320),
		Media:   testMedia(model.MediaGap),
		Printer: testPrinter(),
		Sets:    1,
		Copies:  1,
	})
	if err != nil {
		t.Fatalf("WriteJob: %v", err)
	}

	// CLS must follow SIZE, and the image must be in the buffer before PRINT.
	want := []string{
		"SIZE 400 dot,320 dot",
		"GAP 24 dot,0 dot",
		"DIRECTION 1,0",
		"DENSITY 8",
		"SPEED 4",
		"CLS",
		"BITMAP 0,0,50,320,0,",
		"PRINT 1,1",
	}

	got := buf.String()
	at := 0
	for _, cmd := range want {
		i := strings.Index(got[at:], cmd)
		if i < 0 {
			t.Fatalf("missing or out of order: %q\nin:\n%q", cmd, got[:min(len(got), 200)])
		}
		at += i + len(cmd)
	}
}

func TestWriteJobMediaDetection(t *testing.T) {
	tests := []struct {
		kind model.MediaKind
		want string
	}{
		{model.MediaGap, "GAP 24 dot,0 dot"},
		{model.MediaBLine, "BLINE 24 dot,0 dot"},
		// Continuous stock still needs the command, or the printer keeps
		// looking for whatever the previous job configured.
		{model.MediaContinuous, "GAP 0 dot,0 dot"},
	}
	for _, tt := range tests {
		t.Run(string(tt.kind), func(t *testing.T) {
			var buf bytes.Buffer

			err := tspl.WriteJob(&buf, tspl.Job{
				Bitmap:  mustBitmap(t, 8, 8),
				Media:   testMedia(tt.kind),
				Printer: testPrinter(),
				Sets:    1, Copies: 1,
			})
			if err != nil {
				t.Fatalf("WriteJob: %v", err)
			}
			if !strings.Contains(buf.String(), tt.want) {
				t.Errorf("missing %q", tt.want)
			}
		})
	}
}

func TestWriteJobDefaultsDPI(t *testing.T) {
	printer := testPrinter()
	printer.DPI = 0

	var buf bytes.Buffer
	err := tspl.WriteJob(&buf, tspl.Job{
		Bitmap:  mustBitmap(t, 8, 8),
		Media:   testMedia(model.MediaGap),
		Printer: printer,
		Sets:    1, Copies: 1,
	})
	if err != nil {
		t.Fatalf("WriteJob: %v", err)
	}
	if !strings.Contains(buf.String(), "SIZE 400 dot,320 dot") {
		t.Error("an unset DPI should fall back to the default, not produce a zero-sized label")
	}
}

func TestWriteJobRejectsBadInput(t *testing.T) {
	valid := tspl.Job{
		Bitmap:  mustBitmap(t, 8, 8),
		Media:   testMedia(model.MediaGap),
		Printer: testPrinter(),
		Sets:    1, Copies: 1,
	}

	tests := []struct {
		name  string
		patch func(*tspl.Job)
	}{
		{"no bitmap", func(j *tspl.Job) { j.Bitmap = nil }},
		{"zero sets", func(j *tspl.Job) { j.Sets = 0 }},
		{"zero copies", func(j *tspl.Job) { j.Copies = 0 }},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			job := valid
			tt.patch(&job)
			if err := tspl.WriteJob(&bytes.Buffer{}, job); err == nil {
				t.Error("WriteJob succeeded, want error")
			}
		})
	}
}

func TestWriteJobOmitsUnsetPrinterSettings(t *testing.T) {
	// Zero is a meaningful density and speed in TSPL, so an unconfigured
	// printer must leave the printer's own defaults alone rather than setting
	// the slowest and lightest possible values.
	printer := testPrinter()
	printer.Density = 0
	printer.Speed = 0

	var buf bytes.Buffer
	err := tspl.WriteJob(&buf, tspl.Job{
		Bitmap:  mustBitmap(t, 8, 8),
		Media:   testMedia(model.MediaGap),
		Printer: printer,
		Sets:    1, Copies: 1,
	})
	if err != nil {
		t.Fatalf("WriteJob: %v", err)
	}

	got := buf.String()
	if strings.Contains(got, "DENSITY") {
		t.Error("emitted DENSITY for an unconfigured printer")
	}
	if strings.Contains(got, "SPEED") {
		t.Error("emitted SPEED for an unconfigured printer")
	}
}
