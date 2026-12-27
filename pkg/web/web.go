// Package web serves the designer's frontend.
//
// The compiled Elm application is embedded in the binary, so deploying is a
// copy of one file with no static paths to configure and no separate runtime to
// install. A directory can be given instead during development, which saves
// rebuilding the binary on every change to the frontend.
package web

import (
	"crypto/sha256"
	"embed"
	"encoding/hex"
	"fmt"
	"io/fs"
	"net/http"
	"os"
	"path"
	"strings"
)

//go:embed all:dist
var dist embed.FS

// Handler serves the frontend.
//
// When dir is empty the embedded copy is used. Otherwise files are read from
// disk, which is what --frontend-dir is for.
func Handler(dir string) (http.Handler, error) {
	if dir != "" {
		if _, err := os.Stat(dir); err != nil {
			return nil, fmt.Errorf("frontend directory %q: %w", dir, err)
		}
		return spaHandler{root: os.DirFS(dir)}, nil
	}

	sub, err := fs.Sub(dist, "dist")
	if err != nil {
		return nil, fmt.Errorf("open embedded frontend: %w", err)
	}
	return spaHandler{root: sub}, nil
}

// spaHandler serves static files, falling back to index.html for paths that
// look like navigation.
//
// The fallback is what makes client-side routing work: a browser asked to open
// a deep link sends the whole path to the server, which has no such file, and a
// 404 there looks like the application is broken rather than like the router
// has not run yet.
//
// It applies only to paths with no file extension. Falling back for a missing
// script or stylesheet would hand the browser an HTML page in its place, and
// the failure then shows up as a blank screen with no clue where it came from —
// which is exactly how this rule came to be written.
type spaHandler struct {
	root fs.FS
}

func (h spaHandler) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	name := r.URL.Path
	if name == "/" {
		name = "/index.html"
	}

	// Every response is revalidated. The shell and the script it loads must
	// come from the same build: a browser that kept an old elm.js under a new
	// index.html starts an application that rejects what the page hands it,
	// and shows a blank screen. The embedded files carry no modification time,
	// so the ETag is what makes revalidating cheap.
	w.Header().Set("Cache-Control", "no-cache")

	if data, err := fs.ReadFile(h.root, strings.TrimPrefix(name, "/")); err == nil {
		w.Header().Set("ETag", etag(data))
		http.FileServerFS(h.root).ServeHTTP(w, r)
		return
	}

	if path.Ext(name) != "" {
		http.NotFound(w, r)
		return
	}

	h.serveIndex(w)
}

// serveIndex writes the application shell.
func (h spaHandler) serveIndex(w http.ResponseWriter) {
	data, err := fs.ReadFile(h.root, "index.html")
	if err != nil {
		http.Error(w, "frontend not built", http.StatusNotFound)
		return
	}

	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	w.Write(data)
}

// etag names a file's content, so an unchanged file is answered with 304.
func etag(data []byte) string {
	sum := sha256.Sum256(data)
	return `"` + hex.EncodeToString(sum[:16]) + `"`
}
