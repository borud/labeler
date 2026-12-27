package api_test

import (
	"bytes"
	"encoding/base64"
	"image"
	"image/png"
	"net/http"
	"os"
	"strings"
	"testing"

	"github.com/borud/labeler/pkg/model"
	"github.com/borud/labeler/pkg/store"
)

type quickPreview struct {
	PNG        string   `json:"png"`
	SizePt     float64  `json:"sizePt"`
	Lines      []string `json:"lines"`
	WidthDots  int      `json:"widthDots"`
	HeightDots int      `json:"heightDots"`
	MediaID    string   `json:"mediaId"`
	LineBoxes  []struct {
		X, Y, W, H int
	} `json:"lineBoxes"`
}

func quickBody(text string, overrides map[string]any) map[string]any {
	body := map[string]any{
		"text": text, "bold": true, "wrap": true, "mediaId": "m1", "scale": 1,
	}
	for k, v := range overrides {
		body[k] = v
	}
	return body
}

func postQuickPreview(t *testing.T, url string, body map[string]any) quickPreview {
	t.Helper()

	var got quickPreview
	decodeBody(t, do(t, http.MethodPost, url+"/api/quick/preview", body), http.StatusOK, &got)
	return got
}

// previewInk decodes a preview and returns its ink bounding box.
func previewInk(t *testing.T, p quickPreview) image.Rectangle {
	t.Helper()

	encoded, ok := strings.CutPrefix(p.PNG, "data:image/png;base64,")
	if !ok {
		t.Fatalf("png is not a PNG data URL: %.40s", p.PNG)
	}
	raw, err := base64.StdEncoding.DecodeString(encoded)
	if err != nil {
		t.Fatalf("decode data URL: %v", err)
	}
	img, err := png.Decode(bytes.NewReader(raw))
	if err != nil {
		t.Fatalf("decode png: %v", err)
	}

	var ink image.Rectangle
	b := img.Bounds()
	for y := b.Min.Y; y < b.Max.Y; y++ {
		for x := b.Min.X; x < b.Max.X; x++ {
			if r, _, _, _ := img.At(x, y).RGBA(); r < 0x8000 {
				ink = ink.Union(image.Rect(x, y, x+1, y+1))
			}
		}
	}
	return ink
}

func seedQuickPrinter(t *testing.T, db store.Store, transport, mediaID string) {
	t.Helper()

	if _, err := db.CreatePrinter(t.Context(), model.Printer{
		ID: "p1", Name: "test", Transport: transport,
		DPI: model.DefaultDPI, Density: 8, Speed: 4, MediaID: mediaID,
	}); err != nil {
		t.Fatalf("seed printer: %v", err)
	}
}

func TestQuickPreview(t *testing.T) {
	srv, db := newServer(t)
	seedMedia(t, db)

	got := postQuickPreview(t, srv.URL, quickBody("SPARE USB\nCABLES", nil))

	if got.WidthDots != 400 || got.HeightDots != 320 || got.MediaID != "m1" {
		t.Errorf("sticker = %dx%d %q, want 400x320 m1", got.WidthDots, got.HeightDots, got.MediaID)
	}
	if got.SizePt <= 12 {
		t.Errorf("size = %g pt, want the text set larger than a default size", got.SizePt)
	}
	if len(got.Lines) != 2 || got.Lines[0] != "SPARE USB" || got.Lines[1] != "CABLES" {
		t.Errorf("lines = %q", got.Lines)
	}

	// Normal margin is 2 mm, which is 16 dots at 203 dpi.
	ink := previewInk(t, got)
	if ink.Min.X < 16 || ink.Min.Y < 16 || ink.Max.X > 400-16 || ink.Max.Y > 320-16 {
		t.Errorf("ink %v crosses the margin", ink)
	}
}

func TestQuickPreviewOptions(t *testing.T) {
	srv, db := newServer(t)
	seedMedia(t, db)

	tests := []struct {
		name string
		// smaller must come out set smaller than larger.
		smaller, larger map[string]any
		text            string
	}{
		{"wide margin is smaller than normal", map[string]any{"margin": "wide"}, map[string]any{"margin": "normal"}, "HELLO"},
		{"normal margin is smaller than tight", map[string]any{"margin": "normal"}, map[string]any{"margin": "tight"}, "HELLO"},
		{"one line is smaller than wrapped", map[string]any{"wrap": false}, map[string]any{"wrap": true}, "SPARE USB CABLES"},
	}
	for _, tc := range tests {
		t.Run(tc.name, func(t *testing.T) {
			small := postQuickPreview(t, srv.URL, quickBody(tc.text, tc.smaller))
			large := postQuickPreview(t, srv.URL, quickBody(tc.text, tc.larger))
			if small.SizePt >= large.SizePt {
				t.Errorf("sizes %g pt and %g pt, want the first smaller", small.SizePt, large.SizePt)
			}
		})
	}

	t.Run("a long word sets the size", func(t *testing.T) {
		short := postQuickPreview(t, srv.URL, quickBody("A B", nil))
		long := postQuickPreview(t, srv.URL, quickBody("A B INTERCHANGEABLE", nil))
		if long.SizePt >= short.SizePt {
			t.Errorf("long word at %g pt, want smaller than %g pt", long.SizePt, short.SizePt)
		}
	})

	t.Run("empty margin means normal", func(t *testing.T) {
		empty := postQuickPreview(t, srv.URL, quickBody("HELLO", map[string]any{"margin": ""}))
		normal := postQuickPreview(t, srv.URL, quickBody("HELLO", map[string]any{"margin": "normal"}))
		if empty.SizePt != normal.SizePt {
			t.Errorf("empty margin set %g pt, normal %g pt", empty.SizePt, normal.SizePt)
		}
	})
}

func TestQuickPreviewRotate(t *testing.T) {
	// One line of text fills the width of an upright sticker. Turned, it runs
	// up the sticker instead, so its ink is taller than it is wide.
	srv, db := newServer(t)
	seedMedia(t, db)

	upright := postQuickPreview(t, srv.URL, quickBody("LONG LINE", map[string]any{"wrap": false}))
	turned := postQuickPreview(t, srv.URL, quickBody("LONG LINE", map[string]any{"wrap": false, "rotate": true}))

	if turned.WidthDots != 400 || turned.HeightDots != 320 {
		t.Errorf("turned sticker is %dx%d, want it to stay 400x320", turned.WidthDots, turned.HeightDots)
	}

	up := previewInk(t, upright)
	if up.Dx() <= up.Dy() {
		t.Errorf("upright ink is %v, want wider than tall", up)
	}
	rot := previewInk(t, turned)
	if rot.Dy() <= rot.Dx() {
		t.Errorf("turned ink is %v, want taller than wide", rot)
	}
	if turned.SizePt >= upright.SizePt {
		t.Errorf("turned %g pt, upright %g pt: the shorter run should set it smaller", turned.SizePt, upright.SizePt)
	}
}

func TestQuickPreviewLineBoxes(t *testing.T) {
	// The line boxes are where the ink is, after turning: together they cover
	// the printed ink, lines follow each other down an upright sticker and
	// leftwards across a turned one.
	srv, db := newServer(t)
	seedMedia(t, db)

	for _, rotate := range []bool{false, true} {
		got := postQuickPreview(t, srv.URL, quickBody("SPARE\nCABLES", map[string]any{"rotate": rotate}))

		if len(got.LineBoxes) != len(got.Lines) || len(got.Lines) != 2 {
			t.Fatalf("rotate %v: %d boxes for lines %q", rotate, len(got.LineBoxes), got.Lines)
		}

		var union image.Rectangle
		for _, b := range got.LineBoxes {
			union = union.Union(image.Rect(b.X, b.Y, b.X+b.W, b.Y+b.H))
		}
		ink := previewInk(t, got)
		const slack = 2
		if !ink.In(union.Inset(-slack)) || !union.In(ink.Inset(-slack)) {
			t.Errorf("rotate %v: boxes cover %v, ink is %v", rotate, union, ink)
		}

		first, second := got.LineBoxes[0], got.LineBoxes[1]
		switch {
		case !rotate && second.Y < first.Y+first.H:
			t.Errorf("upright: second line %+v is not below the first %+v", second, first)
		case rotate && second.X+second.W > first.X:
			t.Errorf("turned: second line %+v is not left of the first %+v", second, first)
		case rotate && first.H <= first.W:
			t.Errorf("turned: first line %+v should run down the sticker", first)
		}
	}

	empty := postQuickPreview(t, srv.URL, quickBody("", nil))
	if empty.LineBoxes == nil || len(empty.LineBoxes) != 0 {
		t.Errorf("empty text has line boxes %#v, want an empty list", empty.LineBoxes)
	}
}

func TestQuickPreviewEmptyText(t *testing.T) {
	srv, db := newServer(t)
	seedMedia(t, db)

	got := postQuickPreview(t, srv.URL, quickBody("  \n ", nil))

	if got.SizePt != 0 || got.Lines == nil || len(got.Lines) != 0 {
		t.Errorf("size %g, lines %#v; want 0 and an empty list", got.SizePt, got.Lines)
	}
	if ink := previewInk(t, got); !ink.Empty() {
		t.Errorf("blank sticker has ink at %v", ink)
	}
}

func TestQuickPreviewRejectsBadInput(t *testing.T) {
	srv, db := newServer(t)
	seedMedia(t, db)

	tests := []struct {
		name      string
		overrides map[string]any
	}{
		{"unknown media", map[string]any{"mediaId": "nope"}},
		{"no media", map[string]any{"mediaId": ""}},
		{"unknown font", map[string]any{"font": "No Such Font"}},
		{"unknown margin", map[string]any{"margin": "huge"}},
		{"unknown field", map[string]any{"size": 12}},
	}
	for _, tc := range tests {
		t.Run(tc.name, func(t *testing.T) {
			// Empty text too: a bad request is bad before anything is typed.
			for _, text := range []string{"HELLO", ""} {
				decodeBody(t, do(t, http.MethodPost, srv.URL+"/api/quick/preview",
					quickBody(text, tc.overrides)), http.StatusBadRequest, nil)
			}
		})
	}
}

func TestQuickPreviewAcceptsAnyCaseFont(t *testing.T) {
	srv, db := newServer(t)
	seedMedia(t, db)

	postQuickPreview(t, srv.URL, quickBody("HELLO", map[string]any{"font": "Inter"}))
}

func TestQuickPrint(t *testing.T) {
	tests := []struct {
		name   string
		loaded string
	}{
		{"loaded stock matches", "m1"},
		{"no loaded stock uses the request", ""},
	}
	for _, tc := range tests {
		t.Run(tc.name, func(t *testing.T) {
			srv, db := newServer(t)
			seedMedia(t, db)
			path := t.TempDir() + "/job.tspl"
			seedQuickPrinter(t, db, "file://"+path, tc.loaded)

			var got map[string]any
			decodeBody(t, do(t, http.MethodPost, srv.URL+"/api/quick/print",
				quickBody("HELLO", map[string]any{"printerId": "p1"})), http.StatusOK, &got)

			if got["printed"] != true {
				t.Errorf("response = %v", got)
			}

			written, err := os.ReadFile(path)
			if err != nil {
				t.Fatalf("read printed job: %v", err)
			}
			for _, want := range []string{"SIZE 50 mm,40 mm", "PRINT 1,1"} {
				if !bytes.Contains(written, []byte(want)) {
					t.Errorf("job lacks %q:\n%s", want, written[:min(len(written), 160)])
				}
			}

			bitmap, err := bitmapFromTSPL(written)
			if err != nil {
				t.Fatalf("recover bitmap: %v", err)
			}
			if _, _, w, _ := bitmap.InkBounds(); w == 0 {
				t.Error("printed sticker is blank")
			}
		})
	}
}

func TestQuickPrintRejects(t *testing.T) {
	tests := []struct {
		name      string
		loaded    string
		overrides map[string]any
		text      string
		want      int
	}{
		{"stock changed by someone else", "other", map[string]any{"printerId": "p1"}, "HELLO", http.StatusConflict},
		{"empty text", "m1", map[string]any{"printerId": "p1"}, "  ", http.StatusBadRequest},
		{"no printer", "m1", nil, "HELLO", http.StatusBadRequest},
		{"unknown printer", "m1", map[string]any{"printerId": "nope"}, "HELLO", http.StatusNotFound},
		{"unknown margin", "m1", map[string]any{"printerId": "p1", "margin": "huge"}, "HELLO", http.StatusBadRequest},
	}
	for _, tc := range tests {
		t.Run(tc.name, func(t *testing.T) {
			srv, db := newServer(t)
			seedMedia(t, db)
			path := t.TempDir() + "/job.tspl"
			seedQuickPrinter(t, db, "file://"+path, tc.loaded)

			decodeBody(t, do(t, http.MethodPost, srv.URL+"/api/quick/print",
				quickBody(tc.text, tc.overrides)), tc.want, nil)

			if _, err := os.Stat(path); err == nil {
				t.Error("a rejected request still printed")
			}
		})
	}
}

func TestQuickPrintToAnUnreachablePrinterIsABadGateway(t *testing.T) {
	srv, db := newServer(t)
	seedMedia(t, db)
	seedQuickPrinter(t, db, "file:///no/such/directory/job.tspl", "m1")

	decodeBody(t, do(t, http.MethodPost, srv.URL+"/api/quick/print",
		quickBody("HELLO", map[string]any{"printerId": "p1"})), http.StatusBadGateway, nil)
}
