package web_test

import (
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"testing"

	"github.com/borud/labeler/pkg/web"
)

// frontendDir writes a minimal frontend to a temporary directory.
func frontendDir(t *testing.T) string {
	t.Helper()

	dir := t.TempDir()
	if err := os.WriteFile(filepath.Join(dir, "index.html"), []byte("<html>app</html>"), 0o644); err != nil {
		t.Fatalf("write index: %v", err)
	}
	if err := os.MkdirAll(filepath.Join(dir, "styles"), 0o755); err != nil {
		t.Fatalf("make styles dir: %v", err)
	}
	if err := os.WriteFile(filepath.Join(dir, "styles", "main.css"), []byte("body{}"), 0o644); err != nil {
		t.Fatalf("write css: %v", err)
	}
	return dir
}

func get(t *testing.T, handler http.Handler, path string) *httptest.ResponseRecorder {
	t.Helper()

	rec := httptest.NewRecorder()
	handler.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, path, nil))
	return rec
}

func TestServesIndexAtRoot(t *testing.T) {
	handler, err := web.Handler(frontendDir(t))
	if err != nil {
		t.Fatalf("Handler: %v", err)
	}

	rec := get(t, handler, "/")
	if rec.Code != http.StatusOK {
		t.Fatalf("status = %d", rec.Code)
	}
	if rec.Body.String() != "<html>app</html>" {
		t.Errorf("body = %q", rec.Body.String())
	}
}

func TestServesStaticFiles(t *testing.T) {
	handler, err := web.Handler(frontendDir(t))
	if err != nil {
		t.Fatalf("Handler: %v", err)
	}

	if rec := get(t, handler, "/styles/main.css"); rec.Code != http.StatusOK {
		t.Errorf("status = %d, want 200", rec.Code)
	}
}

func TestDeepLinkFallsBackToIndex(t *testing.T) {
	// The router runs in the browser, so the server has no file for
	// /labels/abc. Returning a 404 would look like a broken application.
	handler, err := web.Handler(frontendDir(t))
	if err != nil {
		t.Fatalf("Handler: %v", err)
	}

	rec := get(t, handler, "/labels/abc123")
	if rec.Code != http.StatusOK {
		t.Fatalf("status = %d, want 200", rec.Code)
	}
	if rec.Body.String() != "<html>app</html>" {
		t.Errorf("body = %q, want the application shell", rec.Body.String())
	}
}

func TestMissingAssetIsNotFound(t *testing.T) {
	// A missing script or stylesheet must fail loudly. Falling back to the
	// shell hands the browser HTML where it expected JavaScript, and the
	// failure then shows up as a blank screen with no clue where it came from.
	handler, err := web.Handler(frontendDir(t))
	if err != nil {
		t.Fatalf("Handler: %v", err)
	}

	for _, path := range []string{"/labels/elm.js", "/nope/main.css", "/missing.png"} {
		t.Run(path, func(t *testing.T) {
			if rec := get(t, handler, path); rec.Code != http.StatusNotFound {
				t.Errorf("status = %d, want 404", rec.Code)
			}
		})
	}
}

func TestMissingFrontendDirectoryIsAnError(t *testing.T) {
	if _, err := web.Handler("/no/such/directory"); err == nil {
		t.Error("Handler accepted a missing directory, want error")
	}
}

func TestEmbeddedFrontendIsUsedWhenNoDirectoryIsGiven(t *testing.T) {
	// The embedded copy may be a placeholder in a source checkout, so this only
	// checks that a handler is returned and answers.
	handler, err := web.Handler("")
	if err != nil {
		t.Fatalf("Handler: %v", err)
	}
	if rec := get(t, handler, "/"); rec.Code != http.StatusOK && rec.Code != http.StatusNotFound {
		t.Errorf("status = %d, want 200 or 404", rec.Code)
	}
}

func TestFrontendIsRevalidated(t *testing.T) {
	handler, err := web.Handler(frontendDir(t))
	if err != nil {
		t.Fatalf("Handler: %v", err)
	}

	for _, path := range []string{"/", "/styles/main.css", "/quick"} {
		rec := get(t, handler, path)
		if got := rec.Header().Get("Cache-Control"); got != "no-cache" {
			t.Errorf("%s: Cache-Control = %q, want no-cache", path, got)
		}
	}

	first := get(t, handler, "/styles/main.css")
	tag := first.Header().Get("ETag")
	if tag == "" {
		t.Fatal("no ETag on a static file")
	}

	req := httptest.NewRequest(http.MethodGet, "/styles/main.css", nil)
	req.Header.Set("If-None-Match", tag)
	rec := httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	if rec.Code != http.StatusNotModified {
		t.Errorf("revalidation status = %d, want 304", rec.Code)
	}
}
