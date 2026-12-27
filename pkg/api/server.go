// Package api is the REST interface to the label designer.
//
// Routing uses the standard library's pattern matching, which since Go 1.22
// covers methods and path wildcards; a router dependency would earn its keep
// only if this API were much larger than it is.
package api

import (
	"context"
	"log/slog"
	"net/http"

	"github.com/borud/labeler/pkg/printer"
	"github.com/borud/labeler/pkg/raster"
	"github.com/borud/labeler/pkg/store"
)

// Server holds everything the handlers need.
type Server struct {
	store    store.Store
	fonts    *raster.FontSet
	log      *slog.Logger
	frontend http.Handler

	// discover is a field so tests do not reach for whatever printer happens
	// to be plugged into the machine running them.
	discover func(context.Context) ([]printer.Device, error)
}

// New returns a Server. The frontend handler may be nil, in which case only the
// API is served.
func New(st store.Store, fonts *raster.FontSet, frontend http.Handler, log *slog.Logger) *Server {
	if log == nil {
		log = slog.Default()
	}
	return &Server{
		store:    st,
		fonts:    fonts,
		log:      log,
		frontend: frontend,
		discover: printer.Discover,
	}
}

// SetDiscoverer replaces printer discovery. Used by tests.
func (s *Server) SetDiscoverer(discover func(context.Context) ([]printer.Device, error)) {
	s.discover = discover
}

// Routes returns the HTTP handler for the whole application.
func (s *Server) Routes() http.Handler {
	mux := http.NewServeMux()

	mux.HandleFunc("GET /api/media", s.listMedia)
	mux.HandleFunc("POST /api/media", s.createMedia)
	mux.HandleFunc("GET /api/media/{id}", s.getMedia)
	mux.HandleFunc("PUT /api/media/{id}", s.updateMedia)
	mux.HandleFunc("DELETE /api/media/{id}", s.deleteMedia)

	mux.HandleFunc("GET /api/labels", s.listLabels)
	mux.HandleFunc("POST /api/labels", s.createLabel)
	mux.HandleFunc("GET /api/labels/{id}", s.getLabel)
	mux.HandleFunc("PUT /api/labels/{id}", s.updateLabel)
	mux.HandleFunc("DELETE /api/labels/{id}", s.deleteLabel)
	// Previewing the working copy is a POST because the document travels in
	// the request; the GET renders whatever is stored.
	mux.HandleFunc("POST /api/preview", s.preview)
	mux.HandleFunc("POST /api/images", s.prepareImage)
	mux.HandleFunc("GET /api/labels/{id}/render.png", s.renderLabel)
	mux.HandleFunc("GET /api/labels/{id}/tspl", s.labelTSPL)
	mux.HandleFunc("POST /api/labels/{id}/print", s.printLabel)

	// Quick print sets some text as large as the loaded sticker allows and
	// prints it, without a label ever being stored.
	mux.HandleFunc("POST /api/quick/preview", s.quickPreview)
	mux.HandleFunc("POST /api/quick/print", s.quickPrint)

	mux.HandleFunc("GET /api/printers", s.listPrinters)
	mux.HandleFunc("GET /api/printers/discover", s.discoverPrinters)
	mux.HandleFunc("POST /api/printers", s.createPrinter)
	mux.HandleFunc("GET /api/printers/{id}", s.getPrinter)
	mux.HandleFunc("PUT /api/printers/{id}", s.updatePrinter)
	mux.HandleFunc("DELETE /api/printers/{id}", s.deletePrinter)

	mux.HandleFunc("GET /api/fonts", s.listFonts)
	mux.HandleFunc("GET /api/fonts.css", s.fontStylesheet)
	mux.HandleFunc("GET /api/fonts/{family}/{style}", s.fontFile)
	mux.HandleFunc("GET /healthz", s.health)

	if s.frontend != nil {
		mux.Handle("/", s.frontend)
	}
	return mux
}

func (s *Server) health(w http.ResponseWriter, _ *http.Request) {
	writeJSON(w, http.StatusOK, map[string]string{"status": "ok"})
}
