package tspl

import (
	"fmt"
	"io"

	"github.com/borud/tspl/pkg/model"
	"github.com/borud/tspl/pkg/raster"
)

// Job is everything needed to print one rendered label.
type Job struct {
	Bitmap  *raster.Bitmap
	Media   model.Media
	Printer model.Printer
	// Sets is how many labels to print, Copies how many of each.
	Sets   int
	Copies int
}

// WriteJob emits a complete print job.
//
// The sequence is the one every TSPL implementation uses: describe the media,
// set the printer up, clear the buffer, send the image, print. Media and
// printer settings come first because CLS must follow SIZE, and because the
// printer stores them — leaving them out would silently inherit whatever the
// last job set.
func WriteJob(dst io.Writer, job Job) error {
	if job.Bitmap == nil {
		return fmt.Errorf("job has no bitmap")
	}
	if job.Sets < 1 {
		return fmt.Errorf("job must print at least one set, got %d", job.Sets)
	}
	if job.Copies < 1 {
		return fmt.Errorf("job must print at least one copy, got %d", job.Copies)
	}

	dpi := job.Printer.DPI
	if dpi <= 0 {
		dpi = model.DefaultDPI
	}

	w := NewWriter(dst)

	w.SizeDots(job.Media.WidthDots(dpi), job.Media.HeightDots(dpi))
	writeMediaDetection(w, job.Media, dpi)

	w.Direction(job.Printer.Direction, false)
	if job.Printer.Density > 0 {
		w.Density(job.Printer.Density)
	}
	if job.Printer.Speed > 0 {
		w.Speed(job.Printer.Speed)
	}

	w.Cls()
	w.Bitmap(0, 0, job.Bitmap, ModeOverwrite)
	w.Print(job.Sets, job.Copies)

	return w.Err()
}

// writeMediaDetection emits the command that tells the printer how to find the
// start of the next label.
func writeMediaDetection(w *Writer, media model.Media, dpi int) {
	switch media.Kind {
	case model.MediaGap:
		w.GapDots(media.GapDots(dpi), media.OffsetDots(dpi))
	case model.MediaBLine:
		w.BLineDots(media.GapDots(dpi), media.OffsetDots(dpi))
	case model.MediaContinuous:
		// Continuous stock has nothing to detect. A zero gap is how TSPL says
		// "do not look for one"; omitting the command entirely would leave
		// whatever the previous job configured.
		w.GapDots(0, 0)
	default:
		panic(fmt.Sprintf("unexpected media kind: %q", media.Kind))
	}
}
