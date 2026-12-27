package api_test

import (
	"bytes"
	"context"
	"encoding/json"
	"image/png"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"os"
	"regexp"
	"strings"
	"testing"

	"github.com/borud/labeler/pkg/api"
	"github.com/borud/labeler/pkg/model"
	"github.com/borud/labeler/pkg/printer"
	"github.com/borud/labeler/pkg/raster"
	"github.com/borud/labeler/pkg/store"
	"github.com/borud/labeler/pkg/store/sqlitestore"
)

func TestMain(m *testing.M) {
	slog.SetDefault(slog.New(slog.NewTextHandler(io.Discard, nil)))
	os.Exit(m.Run())
}

// newServer returns a running test server and the store behind it, so tests can
// seed data directly rather than through the API they are testing.
func newServer(t *testing.T) (*httptest.Server, store.Store) {
	t.Helper()
	return newServerWithDevices(t, nil)
}

// newServerWithDevices runs the API with a fixed set of discovered printers, so
// a test never depends on what happens to be plugged into the machine.
func newServerWithDevices(t *testing.T, devices []printer.Device) (*httptest.Server, store.Store) {
	t.Helper()

	db, err := sqlitestore.Create(":memory:")
	if err != nil {
		t.Fatalf("create store: %v", err)
	}

	fonts, err := raster.NewFontSet()
	if err != nil {
		t.Fatalf("create font set: %v", err)
	}

	server := api.New(db, fonts, nil, slog.Default())
	// No hardware: a test that passes only on the developer's desk is worse
	// than no test.
	server.SetDiscoverer(func(context.Context) ([]printer.Device, error) { return devices, nil })

	srv := httptest.NewServer(server.Routes())
	t.Cleanup(func() {
		srv.Close()
		db.Close()
	})
	return srv, db
}

// do performs a request and returns the response. The body is left open for the
// caller to read and is closed on cleanup.
func do(t *testing.T, method, url string, body any) *http.Response {
	t.Helper()

	var reader io.Reader
	if body != nil {
		encoded, err := json.Marshal(body)
		if err != nil {
			t.Fatalf("encode request: %v", err)
		}
		reader = bytes.NewReader(encoded)
	}

	req, err := http.NewRequest(method, url, reader)
	if err != nil {
		t.Fatalf("build request: %v", err)
	}
	if body != nil {
		req.Header.Set("Content-Type", "application/json")
	}

	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatalf("%s %s: %v", method, url, err)
	}
	t.Cleanup(func() { resp.Body.Close() })
	return resp
}

// decode reads a JSON response body into v, failing on an unexpected status.
func decodeBody(t *testing.T, resp *http.Response, wantStatus int, v any) {
	t.Helper()

	if resp.StatusCode != wantStatus {
		body, _ := io.ReadAll(resp.Body)
		t.Fatalf("status = %d, want %d; body: %s", resp.StatusCode, wantStatus, body)
	}
	if v == nil {
		return
	}
	if err := json.NewDecoder(resp.Body).Decode(v); err != nil {
		t.Fatalf("decode response: %v", err)
	}
}

func seedMedia(t *testing.T, db store.Store) model.Media {
	t.Helper()

	m, err := db.CreateMedia(t.Context(), model.Media{
		ID: "m1", Name: "50x40", Kind: model.MediaGap,
		WidthMM: 50, HeightMM: 40, GapMM: 3,
	})
	if err != nil {
		t.Fatalf("seed media: %v", err)
	}
	return m
}

func seedPrinter(t *testing.T, db store.Store, transport string) model.Printer {
	t.Helper()

	p, err := db.CreatePrinter(t.Context(), model.Printer{
		ID: "p1", Name: "test", Transport: transport,
		DPI: model.DefaultDPI, Density: 8, Speed: 4,
	})
	if err != nil {
		t.Fatalf("seed printer: %v", err)
	}
	return p
}

func seedLabel(t *testing.T, db store.Store, objects ...model.Object) model.Label {
	t.Helper()

	l, err := db.CreateLabel(t.Context(), model.Label{
		ID: "l1", Name: "test", MediaID: "m1",
		DPI: model.DefaultDPI, WidthDots: 400, HeightDots: 320,
		Objects: objects,
	})
	if err != nil {
		t.Fatalf("seed label: %v", err)
	}
	return l
}

func textObject(id, content string) model.Object {
	return model.Object{
		ID: id, Kind: model.KindText, X: 10, Y: 10, W: 300, H: 40,
		Text: &model.TextProps{Content: content, Font: raster.FamilySans, SizePt: 14},
	}
}

func TestHealth(t *testing.T) {
	srv, _ := newServer(t)

	var got map[string]string
	decodeBody(t, do(t, http.MethodGet, srv.URL+"/healthz", nil), http.StatusOK, &got)

	if got["status"] != "ok" {
		t.Errorf("status = %q, want ok", got["status"])
	}
}

func TestMediaCRUD(t *testing.T) {
	srv, _ := newServer(t)

	var created model.Media
	decodeBody(t, do(t, http.MethodPost, srv.URL+"/api/media", model.Media{
		Name: "100x50", Kind: model.MediaGap, WidthMM: 100, HeightMM: 50, GapMM: 2,
	}), http.StatusCreated, &created)

	if created.ID == "" {
		t.Fatal("the server did not assign an id")
	}

	var fetched model.Media
	decodeBody(t, do(t, http.MethodGet, srv.URL+"/api/media/"+created.ID, nil), http.StatusOK, &fetched)
	if fetched.Name != "100x50" {
		t.Errorf("name = %q", fetched.Name)
	}

	created.Name = "renamed"
	var updated model.Media
	decodeBody(t, do(t, http.MethodPut, srv.URL+"/api/media/"+created.ID, created), http.StatusOK, &updated)
	if updated.Name != "renamed" {
		t.Errorf("update did not take: %q", updated.Name)
	}

	decodeBody(t, do(t, http.MethodDelete, srv.URL+"/api/media/"+created.ID, nil), http.StatusNoContent, nil)
	decodeBody(t, do(t, http.MethodGet, srv.URL+"/api/media/"+created.ID, nil), http.StatusNotFound, nil)
}

func TestListsAreArraysNotNull(t *testing.T) {
	// A JSON null where the client expects an array is the kind of thing that
	// works in every test and breaks on the empty installation.
	srv, db := newServer(t)

	// A new database comes with default label sizes, so empty the table to
	// see what an installation with none sends.
	media, err := db.ListMedia(context.Background())
	if err != nil {
		t.Fatalf("ListMedia: %v", err)
	}
	for _, m := range media {
		if err := db.DeleteMedia(context.Background(), m.ID); err != nil {
			t.Fatalf("DeleteMedia: %v", err)
		}
	}

	for _, path := range []string{"/api/media", "/api/labels", "/api/printers"} {
		t.Run(path, func(t *testing.T) {
			resp := do(t, http.MethodGet, srv.URL+path, nil)
			body, err := io.ReadAll(resp.Body)
			if err != nil {
				t.Fatalf("read body: %v", err)
			}
			if got := strings.TrimSpace(string(body)); got != "[]" {
				t.Errorf("body = %s, want []", got)
			}
		})
	}
}

func TestUnknownFieldIsRejected(t *testing.T) {
	// A typo in a field name should be reported rather than silently ignored,
	// which otherwise leaves the user wondering why their change did nothing.
	//
	// Note that encoding/json matches names case-insensitively, so "widthMM"
	// would be accepted as "widthMm". Only a genuinely different name is
	// rejected.
	srv, _ := newServer(t)

	resp := do(t, http.MethodPost, srv.URL+"/api/media", map[string]any{
		"name": "x", "kind": "gap", "widthMm": 50, "heightMm": 40,
		"widht": 50,
	})
	decodeBody(t, resp, http.StatusBadRequest, nil)
}

func TestMismatchedIDIsRejected(t *testing.T) {
	// The path is authoritative; a body naming something else is a mistake
	// worth reporting rather than quietly renaming another row.
	srv, db := newServer(t)
	media := seedMedia(t, db)

	media.ID = "somethingelse"
	decodeBody(t, do(t, http.MethodPut, srv.URL+"/api/media/m1", media), http.StatusBadRequest, nil)
}

func TestCreateLabelSizesFromItsMedia(t *testing.T) {
	// Asking the caller to convert millimetres to dots would invite two
	// answers to the same question.
	srv, db := newServer(t)
	seedMedia(t, db)

	var created model.Label
	decodeBody(t, do(t, http.MethodPost, srv.URL+"/api/labels", model.Label{
		Name: "from media", MediaID: "m1",
	}), http.StatusCreated, &created)

	if created.WidthDots != 400 || created.HeightDots != 320 {
		t.Errorf("size = %dx%d dots, want 400x320", created.WidthDots, created.HeightDots)
	}
	if created.DPI != model.DefaultDPI {
		t.Errorf("dpi = %d, want %d", created.DPI, model.DefaultDPI)
	}
}

func TestListLabelsFiltersTemplates(t *testing.T) {
	srv, db := newServer(t)
	seedMedia(t, db)
	seedLabel(t, db)

	if _, err := db.CreateLabel(t.Context(), model.Label{
		ID: "t1", Name: "template", MediaID: "m1", IsTemplate: true,
		DPI: model.DefaultDPI, WidthDots: 400, HeightDots: 320,
	}); err != nil {
		t.Fatalf("seed template: %v", err)
	}

	var all []model.Label
	decodeBody(t, do(t, http.MethodGet, srv.URL+"/api/labels", nil), http.StatusOK, &all)
	if len(all) != 2 {
		t.Errorf("got %d labels, want 2", len(all))
	}

	var templates []model.Label
	decodeBody(t, do(t, http.MethodGet, srv.URL+"/api/labels?template=true", nil), http.StatusOK, &templates)
	if len(templates) != 1 || templates[0].ID != "t1" {
		t.Errorf("got %v, want just the template", templates)
	}
}

func TestRenderPNG(t *testing.T) {
	srv, db := newServer(t)
	seedMedia(t, db)
	seedLabel(t, db, textObject("t", "Hello"))

	resp := do(t, http.MethodGet, srv.URL+"/api/labels/l1/render.png", nil)
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("status = %d", resp.StatusCode)
	}
	if got := resp.Header.Get("Content-Type"); got != "image/png" {
		t.Errorf("content type = %q, want image/png", got)
	}
	// A stale preview is worse than no preview, and the preview changes on
	// every edit.
	if got := resp.Header.Get("Cache-Control"); got != "no-store" {
		t.Errorf("cache control = %q, want no-store", got)
	}

	img, err := png.Decode(resp.Body)
	if err != nil {
		t.Fatalf("decode png: %v", err)
	}

	// The default scale magnifies so a dot is visible on screen.
	if got := img.Bounds(); got.Dx() != 800 || got.Dy() != 640 {
		t.Errorf("size = %dx%d, want 800x640 at the default scale", got.Dx(), got.Dy())
	}
}

func TestRenderScale(t *testing.T) {
	srv, db := newServer(t)
	seedMedia(t, db)
	seedLabel(t, db)

	resp := do(t, http.MethodGet, srv.URL+"/api/labels/l1/render.png?scale=1", nil)
	img, err := png.Decode(resp.Body)
	if err != nil {
		t.Fatalf("decode png: %v", err)
	}
	if got := img.Bounds(); got.Dx() != 400 || got.Dy() != 320 {
		t.Errorf("size = %dx%d, want the label's 400x320 at scale 1", got.Dx(), got.Dy())
	}
}

func TestRenderRejectsBadScale(t *testing.T) {
	srv, db := newServer(t)
	seedMedia(t, db)
	seedLabel(t, db)

	for _, scale := range []string{"0", "-1", "999", "abc"} {
		t.Run(scale, func(t *testing.T) {
			decodeBody(t, do(t, http.MethodGet, srv.URL+"/api/labels/l1/render.png?scale="+scale, nil),
				http.StatusBadRequest, nil)
		})
	}
}

func TestRenderMissingLabelIsNotFound(t *testing.T) {
	srv, _ := newServer(t)
	decodeBody(t, do(t, http.MethodGet, srv.URL+"/api/labels/nope/render.png", nil), http.StatusNotFound, nil)
}

func TestRenderBindsTemplateSlotsFromTheQuery(t *testing.T) {
	// Previewing a filled-in template and an empty one share an endpoint, so
	// the designer does not need a second code path for templates.
	srv, db := newServer(t)
	seedMedia(t, db)
	seedLabel(t, db, textObject("t", "Part {{sku}}"))

	plain := do(t, http.MethodGet, srv.URL+"/api/labels/l1/render.png?scale=1", nil)
	plainBody, err := io.ReadAll(plain.Body)
	if err != nil {
		t.Fatalf("read body: %v", err)
	}

	bound := do(t, http.MethodGet, srv.URL+"/api/labels/l1/render.png?scale=1&sku=ABC123", nil)
	boundBody, err := io.ReadAll(bound.Body)
	if err != nil {
		t.Fatalf("read body: %v", err)
	}

	if bytes.Equal(plainBody, boundBody) {
		t.Error("binding a slot did not change the rendered label")
	}
}

func TestLabelTSPL(t *testing.T) {
	srv, db := newServer(t)
	seedMedia(t, db)
	seedPrinter(t, db, "null://")
	seedLabel(t, db, textObject("t", "Hello"))

	resp := do(t, http.MethodGet, srv.URL+"/api/labels/l1/tspl", nil)
	body, err := io.ReadAll(resp.Body)
	if err != nil {
		t.Fatalf("read body: %v", err)
	}
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("status = %d; body: %s", resp.StatusCode, body)
	}

	for _, want := range []string{"SIZE 50 mm,40 mm", "GAP 3 mm", "CLS", "BITMAP 0,0,50,320,0,", "PRINT 1,1"} {
		if !bytes.Contains(body, []byte(want)) {
			t.Errorf("missing %q", want)
		}
	}

	// DIRECTION 0 puts the origin at the label's top-left, which is where the
	// renderer draws from. Under DIRECTION 1 the image comes out rotated.
	if !bytes.Contains(body, []byte("DIRECTION 0,")) {
		t.Error("job does not set DIRECTION 0")
	}
}

func TestTSPLNeedsAPrinter(t *testing.T) {
	// With nothing configured and nothing attached there is no geometry to
	// assume, so the job cannot be built.
	srv, db := newServer(t)
	seedMedia(t, db)
	seedLabel(t, db)

	decodeBody(t, do(t, http.MethodGet, srv.URL+"/api/labels/l1/tspl", nil), http.StatusBadRequest, nil)
}

func TestSeveralPrintersMustBeNamed(t *testing.T) {
	// Defaulting to one of several printers would be a guess, and the wrong
	// guess wastes a label.
	srv, db := newServer(t)
	seedMedia(t, db)
	seedLabel(t, db)

	for _, id := range []string{"p1", "p2"} {
		if _, err := db.CreatePrinter(t.Context(), model.Printer{
			ID: id, Name: id, Transport: "null://", DPI: model.DefaultDPI,
		}); err != nil {
			t.Fatalf("seed printer: %v", err)
		}
	}

	decodeBody(t, do(t, http.MethodGet, srv.URL+"/api/labels/l1/tspl", nil), http.StatusBadRequest, nil)
	decodeBody(t, do(t, http.MethodGet, srv.URL+"/api/labels/l1/tspl?printer=p2", nil), http.StatusOK, nil)
}

func TestLabelWiderThanTheHeadIsRejected(t *testing.T) {
	// The head marks 864 dots but the printer feeds stock up to 116 mm, and the
	// firmware clips without complaining. A label designed past that would lose
	// its right-hand edge silently, so it fails instead.
	srv, db := newServer(t)
	seedPrinter(t, db, "null://")

	if _, err := db.CreateMedia(t.Context(), model.Media{
		ID: "wide", Name: "115 mm", Kind: model.MediaGap, WidthMM: 115, HeightMM: 40, GapMM: 3,
	}); err != nil {
		t.Fatalf("seed media: %v", err)
	}
	if _, err := db.CreateLabel(t.Context(), model.Label{
		ID: "wide", Name: "wide", MediaID: "wide",
		DPI: model.DefaultDPI, WidthDots: 920, HeightDots: 320,
	}); err != nil {
		t.Fatalf("seed label: %v", err)
	}

	resp := do(t, http.MethodGet, srv.URL+"/api/labels/wide/tspl", nil)
	body, err := io.ReadAll(resp.Body)
	if err != nil {
		t.Fatalf("read body: %v", err)
	}
	if resp.StatusCode != http.StatusBadRequest {
		t.Fatalf("status = %d, want 400; body: %s", resp.StatusCode, body)
	}
	if !bytes.Contains(body, []byte("864")) {
		t.Errorf("error does not say how wide the head is: %s", body)
	}
}

func TestPrintToAFile(t *testing.T) {
	srv, db := newServer(t)
	seedMedia(t, db)
	seedLabel(t, db, textObject("t", "Print me"))

	path := t.TempDir() + "/job.tspl"
	seedPrinter(t, db, "file://"+path)

	var got map[string]any
	decodeBody(t, do(t, http.MethodPost, srv.URL+"/api/labels/l1/print", map[string]any{
		"copies": 3,
	}), http.StatusOK, &got)

	if got["printed"] != true {
		t.Errorf("response = %v, want printed", got)
	}

	written, err := os.ReadFile(path)
	if err != nil {
		t.Fatalf("read printed job: %v", err)
	}
	// One set of three copies: the driver prints a label repeatedly rather
	// than repeating a set of labels.
	if !bytes.Contains(written, []byte("PRINT 1,3")) {
		t.Errorf("the job did not reach the transport with the requested copies:\n%s", written[:min(len(written), 120)])
	}
}

func TestPrintBindsTemplateParams(t *testing.T) {
	srv, db := newServer(t)
	seedMedia(t, db)
	seedLabel(t, db, textObject("t", "{{sku}}"))

	path := t.TempDir() + "/job.tspl"
	seedPrinter(t, db, "file://"+path)

	decodeBody(t, do(t, http.MethodPost, srv.URL+"/api/labels/l1/print", map[string]any{
		"copies": 1, "params": map[string]string{"sku": "ABC"},
	}), http.StatusOK, nil)

	written, err := os.ReadFile(path)
	if err != nil {
		t.Fatalf("read printed job: %v", err)
	}
	if len(written) == 0 {
		t.Error("nothing was printed")
	}
}

func TestPrintToAnUnreachablePrinterIsABadGateway(t *testing.T) {
	// A printer that is off is not the caller's mistake, and should not read
	// like one.
	srv, db := newServer(t)
	seedMedia(t, db)
	seedLabel(t, db)
	seedPrinter(t, db, "file:///no/such/directory/job.tspl")

	decodeBody(t, do(t, http.MethodPost, srv.URL+"/api/labels/l1/print", map[string]any{
		"copies": 1,
	}), http.StatusBadGateway, nil)
}

func TestLabelWithMissingMediaStillPrints(t *testing.T) {
	// A label carries its own dimensions, so deleting the stock it was designed
	// for must not make it unprintable.
	srv, db := newServer(t)
	seedMedia(t, db)
	seedLabel(t, db, textObject("t", "orphan"))
	seedPrinter(t, db, "null://")

	if err := db.DeleteMedia(t.Context(), "m1"); err != nil {
		t.Fatalf("delete media: %v", err)
	}

	resp := do(t, http.MethodGet, srv.URL+"/api/labels/l1/tspl", nil)
	body, err := io.ReadAll(resp.Body)
	if err != nil {
		t.Fatalf("read body: %v", err)
	}
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("status = %d; body: %s", resp.StatusCode, body)
	}
	if !bytes.Contains(body, []byte("SIZE 50 mm,40 mm")) {
		t.Errorf("the label's own dimensions were not used:\n%s", body[:min(len(body), 120)])
	}
}

func TestPrinterCRUD(t *testing.T) {
	srv, _ := newServer(t)

	var created model.Printer
	decodeBody(t, do(t, http.MethodPost, srv.URL+"/api/printers", model.Printer{
		Name: "shelf", Transport: "tcp://printer.local:9100",
	}), http.StatusCreated, &created)

	if created.DPI != model.DefaultDPI {
		t.Errorf("dpi = %d, want the default %d", created.DPI, model.DefaultDPI)
	}

	decodeBody(t, do(t, http.MethodDelete, srv.URL+"/api/printers/"+created.ID, nil), http.StatusNoContent, nil)
}

func TestPrinterWithoutASchemeIsRejected(t *testing.T) {
	srv, _ := newServer(t)

	decodeBody(t, do(t, http.MethodPost, srv.URL+"/api/printers", model.Printer{
		Name: "bad", Transport: "printer.local",
	}), http.StatusBadRequest, nil)
}

func TestPrinterAtADevicePathIsAccepted(t *testing.T) {
	// A printer found through /dev/usb/lp* is reported by that path, and adding
	// it from the settings page sends exactly that.
	srv, _ := newServer(t)

	decodeBody(t, do(t, http.MethodPost, srv.URL+"/api/printers", model.Printer{
		Name: "Xprinter XP-420B", Transport: "/dev/usb/lp1",
	}), http.StatusCreated, nil)
}

func TestListFonts(t *testing.T) {
	// The designer offers exactly what the renderer can use, so this has to
	// report the real set rather than a hardcoded list.
	srv, _ := newServer(t)

	var fonts []raster.FontName
	decodeBody(t, do(t, http.MethodGet, srv.URL+"/api/fonts", nil), http.StatusOK, &fonts)

	names := map[string]string{}
	stickers := 0
	for _, f := range fonts {
		names[f.Family] = f.Name
		if f.Sticker {
			stickers++
		}
	}

	// Every recommended sticker family must exist, or the phone recommends a
	// font that is not there.
	if stickers != 10 {
		t.Errorf("%d families are marked for stickers, want 10", stickers)
	}
	if _, ok := names[raster.FamilySans]; !ok {
		t.Errorf("fonts = %v, want them to include %q", fonts, raster.FamilySans)
	}

	// A metric-compatible substitute is listed under the font it copies.
	if got, want := names["arimo"], "Arial (Arimo)"; got != want {
		t.Errorf("arimo is listed as %q, want %q", got, want)
	}
}

func TestUnderscoreParamsAreNotTemplateSlots(t *testing.T) {
	// The designer appends a cache-busting value to the preview URL. Without a
	// reserved namespace it would arrive as a template slot and could collide
	// with a real one.
	srv, db := newServer(t)
	seedMedia(t, db)
	seedLabel(t, db, textObject("t", "Part {{sku}}"))

	first := do(t, http.MethodGet, srv.URL+"/api/labels/l1/render.png?scale=1&_v=1", nil)
	firstBody, err := io.ReadAll(first.Body)
	if err != nil {
		t.Fatalf("read body: %v", err)
	}

	second := do(t, http.MethodGet, srv.URL+"/api/labels/l1/render.png?scale=1&_v=2", nil)
	secondBody, err := io.ReadAll(second.Body)
	if err != nil {
		t.Fatalf("read body: %v", err)
	}

	if !bytes.Equal(firstBody, secondBody) {
		t.Error("a reserved parameter changed the rendered label")
	}
}

func TestFontStylesheetDeclaresEveryFace(t *testing.T) {
	// The editor sets its text box in the label's own font, which only works if
	// the browser can fetch it. Declaring every face costs nothing, because a
	// browser downloads a font only when something is actually set in it.
	srv, _ := newServer(t)

	resp := do(t, http.MethodGet, srv.URL+"/api/fonts.css", nil)
	if got := resp.Header.Get("Content-Type"); !strings.HasPrefix(got, "text/css") {
		t.Errorf("content type = %q, want text/css", got)
	}

	body, err := io.ReadAll(resp.Body)
	if err != nil {
		t.Fatalf("read body: %v", err)
	}
	css := string(body)

	for _, want := range []string{`font-family: "liberation sans"`, "font-weight: 700", "font-style: italic", `format("truetype")`} {
		if !strings.Contains(css, want) {
			t.Errorf("stylesheet missing %q", want)
		}
	}

	// Every family the render endpoint offers must be declared, or a label can
	// name a font the editor cannot show.
	var fonts []raster.FontName
	decodeBody(t, do(t, http.MethodGet, srv.URL+"/api/fonts", nil), http.StatusOK, &fonts)

	for _, f := range fonts {
		if !strings.Contains(css, `font-family: "`+f.Family+`"`) {
			t.Errorf("family %q is renderable but not declared in the stylesheet", f.Family)
		}
	}
}

func TestFontFileIsServed(t *testing.T) {
	srv, _ := newServer(t)

	resp := do(t, http.MethodGet, srv.URL+"/api/fonts/liberation%20sans/regular.ttf", nil)
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("status = %d", resp.StatusCode)
	}
	if got := resp.Header.Get("Content-Type"); got != "font/ttf" {
		t.Errorf("content type = %q, want font/ttf", got)
	}

	body, err := io.ReadAll(resp.Body)
	if err != nil {
		t.Fatalf("read body: %v", err)
	}
	if len(body) < 1000 {
		t.Errorf("font is %d bytes, which is not a font", len(body))
	}
	// A TrueType file starts with the sfnt version tag.
	if !bytes.Equal(body[:4], []byte{0x00, 0x01, 0x00, 0x00}) {
		t.Errorf("not a TrueType file: % x", body[:4])
	}
}

func TestEveryDeclaredFaceCanBeFetched(t *testing.T) {
	// A stylesheet naming a file that 404s leaves the editor silently falling
	// back to a system font, which is the bug this whole endpoint exists to fix.
	srv, _ := newServer(t)

	resp := do(t, http.MethodGet, srv.URL+"/api/fonts.css", nil)
	body, err := io.ReadAll(resp.Body)
	if err != nil {
		t.Fatalf("read body: %v", err)
	}

	urls := regexp.MustCompile(`url\("([^"]+)"\)`).FindAllStringSubmatch(string(body), -1)
	if len(urls) < 4 {
		t.Fatalf("only %d faces declared", len(urls))
	}

	for _, match := range urls {
		if got := do(t, http.MethodGet, srv.URL+match[1], nil); got.StatusCode != http.StatusOK {
			t.Errorf("%s returned %d", match[1], got.StatusCode)
		}
	}
}

func TestUnknownFontStyleIsRejected(t *testing.T) {
	srv, _ := newServer(t)

	decodeBody(t, do(t, http.MethodGet, srv.URL+"/api/fonts/liberation%20sans/heavy.ttf", nil),
		http.StatusBadRequest, nil)
	decodeBody(t, do(t, http.MethodGet, srv.URL+"/api/fonts/no%20such%20font/regular.ttf", nil),
		http.StatusNotFound, nil)
}

func TestPreviewReportsResolvedTextMetrics(t *testing.T) {
	// Shrink-to-fit means the size on the object is a request, not a result, so
	// the editor has no way to work out the printed size for itself.
	srv, db := newServer(t)
	seedMedia(t, db)

	shrinking := textObject("t", "A sentence far too long for the box it is in")
	shrinking.Text.SizePt = 24
	shrinking.Text.Fit = true
	shrinking.Text.Wrap = true
	shrinking.W = 150
	shrinking.H = 40

	seedLabel(t, db, shrinking)

	label, err := db.GetLabel(t.Context(), "l1")
	if err != nil {
		t.Fatalf("GetLabel: %v", err)
	}

	var got struct {
		Text map[string]struct {
			SizePt         float64 `json:"sizePt"`
			LineHeightDots int     `json:"lineHeightDots"`
			Lines          int     `json:"lines"`
		} `json:"text"`
	}
	decodeBody(t, do(t, http.MethodPost, srv.URL+"/api/preview", map[string]any{
		"label": label, "scale": 1,
	}), http.StatusOK, &got)

	metrics, ok := got.Text["t"]
	if !ok {
		t.Fatalf("no metrics reported: %+v", got.Text)
	}
	if metrics.SizePt >= 24 {
		t.Errorf("reported %g pt, want less than the requested 24", metrics.SizePt)
	}
	if metrics.LineHeightDots <= 0 || metrics.Lines <= 0 {
		t.Errorf("incomplete metrics: %+v", metrics)
	}
}

func TestPrinterSettingsReachTheJob(t *testing.T) {
	// The stored heat and speed used to be dropped when printing moved to the
	// driver library, which defaults them to its own values. A printer nobody
	// configured leaves the machine alone; one that was configured does not.
	srv, db := newServer(t)
	seedMedia(t, db)
	seedLabel(t, db, textObject("t", "settings"))

	if _, err := db.CreatePrinter(t.Context(), model.Printer{
		ID: "p1", Name: "configured", Transport: "null://",
		DPI: model.DefaultDPI, Density: 11, Speed: 2,
	}); err != nil {
		t.Fatalf("seed printer: %v", err)
	}

	resp := do(t, http.MethodGet, srv.URL+"/api/labels/l1/tspl?printer=p1", nil)
	body, err := io.ReadAll(resp.Body)
	if err != nil {
		t.Fatalf("read body: %v", err)
	}
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("status = %d; body: %s", resp.StatusCode, body)
	}

	for _, want := range []string{"DENSITY 11", "SPEED 2"} {
		if !bytes.Contains(body, []byte(want)) {
			t.Errorf("missing %q in:\n%s", want, body[:min(len(body), 160)])
		}
	}
}

func TestDiscoveredPrintersAreIdentified(t *testing.T) {
	// The dropdown has to name a printer in a way a person recognises, and the
	// id has to be the stable one: a target says where the printer is right
	// now and changes when it is replugged.
	srv, _ := newServerWithDevices(t, []printer.Device{{
		ID: "S420BUH123456789", Stable: true,
		Target: "usb:2d37:83d7/S420BUH123456789", Transport: "usb",
		Name: "Xprinter XP-420B", Model: "XP-420B", Serial: "S420BUH123456789",
		HeadWidthDots: 864, DotsPerMM: 8, Recognised: true,
	}})

	var devices []map[string]any
	decodeBody(t, do(t, http.MethodGet, srv.URL+"/api/printers/discover", nil), http.StatusOK, &devices)

	if len(devices) != 1 {
		t.Fatalf("got %d devices, want 1", len(devices))
	}
	if devices[0]["id"] != "S420BUH123456789" {
		t.Errorf("id = %v, want the serial", devices[0]["id"])
	}
	if devices[0]["name"] != "Xprinter XP-420B" {
		t.Errorf("name = %v", devices[0]["name"])
	}
	// The head width has to reach the client so it can warn about a label
	// wider than the printer can mark.
	if devices[0]["headWidthDots"] != float64(864) {
		t.Errorf("headWidthDots = %v, want 864", devices[0]["headWidthDots"])
	}
}

func TestPrintingToADiscoveredDeviceUsesItsID(t *testing.T) {
	// Printing to something discovery found must not require configuring it
	// first: plug a printer in, press print.
	path := t.TempDir() + "/job.tspl"

	srv, db := newServerWithDevices(t, []printer.Device{{
		ID: "file://" + path, Stable: true, Target: "file://" + path,
		Transport: "file", Name: "test sink", HeadWidthDots: 864, DotsPerMM: 8,
	}})
	seedMedia(t, db)
	seedLabel(t, db, textObject("t", "discovered"))

	decodeBody(t, do(t, http.MethodPost, srv.URL+"/api/labels/l1/print", map[string]any{
		"target": "file://" + path, "copies": 1,
	}), http.StatusOK, nil)

	written, err := os.ReadFile(path)
	if err != nil {
		t.Fatalf("read printed job: %v", err)
	}
	if !bytes.Contains(written, []byte("PRINT 1,1")) {
		t.Error("the job did not reach the discovered device")
	}
}

func TestPrintRotationReachesTheJob(t *testing.T) {
	// DIRECTION 1 turns the artwork on the media and swaps which edge leaves
	// the printer first. Neither is more correct; it depends on the setup.
	srv, db := newServer(t)
	seedMedia(t, db)
	seedLabel(t, db, textObject("t", "rotate"))

	upright := model.Printer{
		ID: "up", Name: "upright", Transport: "null://", DPI: model.DefaultDPI,
	}
	turned := model.Printer{
		ID: "down", Name: "turned", Transport: "null://", DPI: model.DefaultDPI, Rotate180: true,
	}
	for _, p := range []model.Printer{upright, turned} {
		if _, err := db.CreatePrinter(t.Context(), p); err != nil {
			t.Fatalf("seed printer: %v", err)
		}
	}

	job := func(id string) []byte {
		resp := do(t, http.MethodGet, srv.URL+"/api/labels/l1/tspl?printer="+id, nil)
		body, err := io.ReadAll(resp.Body)
		if err != nil {
			t.Fatalf("read body: %v", err)
		}
		if resp.StatusCode != http.StatusOK {
			t.Fatalf("status = %d; body: %s", resp.StatusCode, body)
		}
		return body
	}

	if !bytes.Contains(job("up"), []byte("DIRECTION 0,")) {
		t.Error("an unrotated printer did not emit DIRECTION 0")
	}
	if !bytes.Contains(job("down"), []byte("DIRECTION 1,")) {
		t.Error("a rotated printer did not emit DIRECTION 1")
	}
}

func TestRotationSurvivesTheStore(t *testing.T) {
	srv, _ := newServer(t)

	var created model.Printer
	decodeBody(t, do(t, http.MethodPost, srv.URL+"/api/printers", model.Printer{
		Name: "turned", Transport: "null://", Rotate180: true,
	}), http.StatusCreated, &created)

	if !created.Rotate180 {
		t.Fatal("rotation was lost on create")
	}

	var fetched model.Printer
	decodeBody(t, do(t, http.MethodGet, srv.URL+"/api/printers/"+created.ID, nil), http.StatusOK, &fetched)
	if !fetched.Rotate180 {
		t.Error("rotation was lost in the store")
	}
}

func TestUploadedImagesArePrepared(t *testing.T) {
	srv, _ := newServer(t)

	jpeg, err := os.ReadFile("../raster/testdata/black.jpg")
	if err != nil {
		t.Fatalf("read sample: %v", err)
	}

	resp, err := http.Post(srv.URL+"/api/images", "image/jpeg", bytes.NewReader(jpeg))
	if err != nil {
		t.Fatalf("POST /api/images: %v", err)
	}

	var got struct {
		Data []byte `json:"data"`
	}
	decodeBody(t, resp, http.StatusOK, &got)

	if !raster.Prepared(got.Data) {
		t.Error("the reply is not a prepared image")
	}
}

func TestUploadingSomethingThatIsNotAnImageIsRefused(t *testing.T) {
	srv, _ := newServer(t)

	resp, err := http.Post(srv.URL+"/api/images", "text/plain", strings.NewReader("not an image"))
	if err != nil {
		t.Fatalf("POST /api/images: %v", err)
	}
	decodeBody(t, resp, http.StatusBadRequest, nil)
}

func TestSavingALabelPreparesItsImages(t *testing.T) {
	// A label made before images were prepared on upload still carries the
	// original. Saving it must bring the image down to size.
	srv, _ := newServer(t)

	jpeg, err := os.ReadFile("../raster/testdata/black.jpg")
	if err != nil {
		t.Fatalf("read sample: %v", err)
	}

	label := model.Label{
		Name: "photo", DPI: model.DefaultDPI, WidthDots: 400, HeightDots: 320,
		Objects: model.Objects{{
			ID: "img", Kind: model.KindImage, X: 0, Y: 0, W: 100, H: 100,
			Image: &model.ImageProps{Data: jpeg, Fit: model.FitContain, Dither: model.DitherFloydSteinberg},
		}},
	}

	var created model.Label
	decodeBody(t, do(t, http.MethodPost, srv.URL+"/api/labels", label), http.StatusCreated, &created)

	if !raster.Prepared(created.Objects[0].Image.Data) {
		t.Error("the stored image was not prepared")
	}
}
