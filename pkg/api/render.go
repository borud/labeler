package api

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"net/http"
	"strconv"
	"strings"

	"github.com/borud/tspl/pkg/model"
	"github.com/borud/tspl/pkg/printer"
	"github.com/borud/tspl/pkg/raster"
	"github.com/borud/tspl/pkg/store"
	"github.com/borud/tspl/pkg/tspl"
)

// defaultPreviewScale magnifies the preview so a dot is visible on screen
// without the caller having to ask.
const defaultPreviewScale = 2

// printRequest is the body of a print call.
type printRequest struct {
	PrinterID string `json:"printerId"`
	// Target prints to a device that discovery found, without it having to be
	// configured first. Plugging a printer in and pressing print is the case
	// this exists for.
	Target string            `json:"target,omitempty"`
	Sets   int               `json:"sets"`
	Copies int               `json:"copies"`
	Params map[string]string `json:"params,omitempty"`
}

// renderLabel returns the label as a PNG.
//
// This is the authoritative preview: the same bitmap goes to the printer, so
// what the designer displays is what will print rather than an approximation
// that has to be kept in step by hand.
//
// Any query parameter other than scale binds a template slot, which keeps
// previewing a filled-in template on the same endpoint as previewing an empty
// one.
func (s *Server) renderLabel(w http.ResponseWriter, r *http.Request) {
	scale, err := intParam(r, "scale", defaultPreviewScale)
	if err != nil {
		writeError(w, s.log, http.StatusBadRequest, err)
		return
	}

	label, err := s.boundLabel(r.Context(), r.PathValue("id"), queryParams(r))
	if err != nil {
		writeError(w, s.log, http.StatusInternalServerError, err)
		return
	}

	result, err := raster.Render(label, s.fonts)
	if err != nil {
		writeError(w, s.log, http.StatusBadRequest, err)
		return
	}

	// Render to a buffer first: an encoding failure after the headers are out
	// would leave the client with a truncated image and a 200.
	var buf bytes.Buffer
	if err := result.Bitmap.PNG(&buf, scale); err != nil {
		writeError(w, s.log, http.StatusBadRequest, err)
		return
	}

	w.Header().Set("Content-Type", "image/png")
	w.Header().Set("Content-Length", strconv.Itoa(buf.Len()))
	// The preview changes on every edit and is cheap to regenerate, so caching
	// it would only ever show the user a stale label.
	w.Header().Set("Cache-Control", "no-store")
	w.Write(buf.Bytes())
}

// labelTSPL returns the exact bytes that would be sent to the printer.
func (s *Server) labelTSPL(w http.ResponseWriter, r *http.Request) {
	job, err := s.buildJob(r.Context(), r.PathValue("id"), r.URL.Query().Get("printer"), r.URL.Query().Get("target"), queryParams(r), 1, 1)
	if err != nil {
		writeError(w, s.log, http.StatusBadRequest, err)
		return
	}

	var buf bytes.Buffer
	if err := tspl.WriteJob(&buf, job); err != nil {
		writeError(w, s.log, http.StatusInternalServerError, err)
		return
	}

	w.Header().Set("Content-Type", "application/octet-stream")
	w.Header().Set("Content-Length", strconv.Itoa(buf.Len()))
	w.Write(buf.Bytes())
}

// printLabel renders a label and sends it to a printer.
func (s *Server) printLabel(w http.ResponseWriter, r *http.Request) {
	req := printRequest{Sets: 1, Copies: 1}
	if err := readJSON(w, r, &req); err != nil {
		writeError(w, s.log, http.StatusBadRequest, err)
		return
	}

	job, err := s.buildJob(r.Context(), r.PathValue("id"), req.PrinterID, req.Target, req.Params, req.Sets, req.Copies)
	if err != nil {
		writeError(w, s.log, http.StatusBadRequest, err)
		return
	}

	// Serialize the job before opening the transport. A malformed job should
	// fail without having claimed the printer, and without leaving a partial
	// command stream in its buffer for the next job to trip over.
	var buf bytes.Buffer
	if err := tspl.WriteJob(&buf, job); err != nil {
		writeError(w, s.log, http.StatusInternalServerError, err)
		return
	}

	transport, err := printer.Open(r.Context(), job.Printer.Transport, s.log)
	if err != nil {
		writeError(w, s.log, http.StatusBadGateway, err)
		return
	}
	defer transport.Close()

	if _, err := transport.Write(buf.Bytes()); err != nil {
		writeError(w, s.log, http.StatusBadGateway, fmt.Errorf("send job to printer: %w", err))
		return
	}

	s.log.Info("printed label",
		"label", r.PathValue("id"), "printer", job.Printer.Name,
		"sets", job.Sets, "copies", job.Copies, "bytes", buf.Len())

	writeJSON(w, http.StatusOK, map[string]any{
		"printed": true,
		"bytes":   buf.Len(),
		"sets":    job.Sets,
		"copies":  job.Copies,
	})
}

// buildJob assembles everything needed to print one label.
func (s *Server) buildJob(ctx context.Context, labelID, printerID, target string, params map[string]string, sets, copies int) (tspl.Job, error) {
	label, err := s.boundLabel(ctx, labelID, params)
	if err != nil {
		return tspl.Job{}, err
	}

	prn, err := s.resolvePrinter(ctx, printerID, target)
	if err != nil {
		return tspl.Job{}, err
	}

	media, err := s.resolveMedia(ctx, label, prn.DPI)
	if err != nil {
		return tspl.Job{}, err
	}

	result, err := raster.Render(label, s.fonts)
	if err != nil {
		return tspl.Job{}, err
	}

	return tspl.Job{
		Bitmap:  result.Bitmap,
		Media:   media,
		Printer: prn,
		Sets:    sets,
		Copies:  copies,
	}, nil
}

// boundLabel loads a label and substitutes any template slots.
func (s *Server) boundLabel(ctx context.Context, id string, params map[string]string) (model.Label, error) {
	label, err := s.store.GetLabel(ctx, id)
	if err != nil {
		return model.Label{}, err
	}
	return label.Bind(params), nil
}

// resolvePrinter returns the named printer, or the only configured one when no
// name is given.
//
// Defaulting matters because the common installation has exactly one printer,
// and making every caller name it would be ceremony. Defaulting when there are
// several would be a guess, so that is an error instead.
func (s *Server) resolvePrinter(ctx context.Context, id, target string) (model.Printer, error) {
	if id != "" {
		return s.store.GetPrinter(ctx, id)
	}

	// A discovered device is printed to as it was found, with the printer
	// defaults, since there is no stored configuration to read.
	if target != "" {
		return model.Printer{
			ID:        "",
			Name:      target,
			Transport: target,
			DPI:       model.DefaultDPI,
			Density:   8,
			Speed:     4,
			Direction: 1,
		}, nil
	}

	printers, err := s.store.ListPrinters(ctx)
	if err != nil {
		return model.Printer{}, err
	}
	switch len(printers) {
	case 0:
		return model.Printer{}, fmt.Errorf("no printer configured")
	case 1:
		return printers[0], nil
	}
	return model.Printer{}, fmt.Errorf("several printers are configured; name one")
}

// resolveMedia returns the label's media.
//
// A label carries its own dimensions, so one whose media has been deleted is
// still perfectly printable. Rather than fail, synthesise a continuous stock of
// the right size: the only thing lost is gap detection, which continuous stock
// does not use anyway.
func (s *Server) resolveMedia(ctx context.Context, label model.Label, dpi int) (model.Media, error) {
	if label.MediaID != "" {
		media, err := s.store.GetMedia(ctx, label.MediaID)
		if err == nil {
			return media, nil
		}
		if !errors.Is(err, store.ErrNotFound) {
			return model.Media{}, err
		}
		s.log.Warn("label references missing media; using its own dimensions",
			"label", label.ID, "media", label.MediaID)
	}

	return model.Media{
		ID:       "",
		Name:     "label dimensions",
		Kind:     model.MediaContinuous,
		WidthMM:  model.DotsToMMAt(label.WidthDots, dpi),
		HeightMM: model.DotsToMMAt(label.HeightDots, dpi),
	}, nil
}

// queryParams returns the query string as template values, dropping the
// parameters the endpoints use for themselves.
//
// Anything starting with an underscore is reserved too. The designer appends a
// cache-busting value to the preview URL, and without a reserved namespace that
// would arrive here as a template slot named after whatever the client happened
// to call it.
func queryParams(r *http.Request) map[string]string {
	reserved := map[string]bool{"scale": true, "printer": true}

	params := map[string]string{}
	for name, values := range r.URL.Query() {
		if reserved[name] || strings.HasPrefix(name, "_") || len(values) == 0 {
			continue
		}
		params[name] = values[0]
	}
	return params
}
