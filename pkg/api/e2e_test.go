package api_test

import (
	"bytes"
	"fmt"
	"io"
	"net/http"
	"strconv"
	"testing"

	"github.com/makiuchi-d/gozxing"
	"github.com/makiuchi-d/gozxing/oned"

	"github.com/borud/labeler/pkg/model"
	"github.com/borud/labeler/pkg/raster"
)

// TestPrintedBytesContainAScannableBarcode closes the loop on the whole
// pipeline.
//
// It creates a label over the API, asks for the exact bytes the printer would
// receive, pulls the bitmap back out of the TSPL command stream, and decodes
// the barcode from it with an independent reader.
//
// Every stage between the document and the printer is covered by its own tests,
// but each of those checks its own output. This one checks the thing that
// actually matters: that what leaves the machine is a label a scanner can read.
// It is also the test that would catch a polarity, stride or framing mistake,
// none of which any single-stage test can see.
func TestPrintedBytesContainAScannableBarcode(t *testing.T) {
	const payload = "END-TO-END-1"

	srv, db := newServer(t)
	seedMedia(t, db)
	seedPrinter(t, db, "null://")
	seedLabel(t, db, model.Object{
		ID:   "code",
		Kind: model.KindBarcode,
		X:    20, Y: 100, W: 1, H: 90,
		Barcode: &model.BarcodeProps{
			Symbology:  model.Code128,
			Data:       payload,
			ModuleDots: 2,
		},
	})

	resp := do(t, http.MethodGet, srv.URL+"/api/labels/l1/tspl", nil)
	job, err := io.ReadAll(resp.Body)
	if err != nil {
		t.Fatalf("read job: %v", err)
	}
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("status = %d; body: %s", resp.StatusCode, job)
	}

	bitmap, err := bitmapFromTSPL(job)
	if err != nil {
		t.Fatalf("recover bitmap from job: %v", err)
	}

	if bitmap.Width != 400 || bitmap.Height != 320 {
		t.Fatalf("recovered bitmap is %dx%d, want 400x320", bitmap.Width, bitmap.Height)
	}

	bmp, err := gozxing.NewBinaryBitmapFromImage(bitmap.Gray())
	if err != nil {
		t.Fatalf("NewBinaryBitmapFromImage: %v", err)
	}

	result, err := oned.NewCode128Reader().Decode(bmp, map[gozxing.DecodeHintType]any{
		gozxing.DecodeHintType_TRY_HARDER: true,
	})
	if err != nil {
		t.Fatalf("decode the barcode out of the printed bytes: %v", err)
	}
	if result.GetText() != payload {
		t.Errorf("decoded %q, want %q", result.GetText(), payload)
	}
}

// bitmapFromTSPL parses a job's BITMAP command back into a bitmap.
//
// This is the printer's side of the contract, written independently of the
// emitter: it reads the header the way the firmware documentation describes and
// inverts the payload back, so a change to either convention shows up here as a
// failure rather than as two mistakes that cancel out.
func bitmapFromTSPL(job []byte) (*raster.Bitmap, error) {
	const marker = "BITMAP "

	start := bytes.Index(job, []byte(marker))
	if start < 0 {
		return nil, fmt.Errorf("no BITMAP command in the job")
	}
	start += len(marker)

	// x, y, width in bytes, height in dots, mode — then the raw data.
	fields := make([]int, 0, 5)
	at := start
	for range 5 {
		comma := bytes.IndexByte(job[at:], ',')
		if comma < 0 {
			return nil, fmt.Errorf("truncated BITMAP header")
		}

		n, err := strconv.Atoi(string(job[at : at+comma]))
		if err != nil {
			return nil, fmt.Errorf("bad BITMAP header field: %w", err)
		}
		fields = append(fields, n)
		at += comma + 1
	}

	stride, height := fields[2], fields[3]

	data := job[at:]
	if len(data) < stride*height {
		return nil, fmt.Errorf("BITMAP payload is %d bytes, want %d", len(data), stride*height)
	}
	data = data[:stride*height]

	b, err := raster.New(stride*8, height)
	if err != nil {
		return nil, err
	}

	// TSPL treats a clear bit as a black dot, the opposite of the in-memory
	// convention, so the payload inverts on the way back in.
	for y := range height {
		for x := range stride * 8 {
			if data[y*stride+x/8]&(0x80>>(x%8)) == 0 {
				b.Set(x, y, true)
			}
		}
	}
	return b, nil
}
