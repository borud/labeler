package api

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"net/http"
	"strconv"
	"strings"

	libmodel "github.com/borud/xprinter/pkg/model"

	"github.com/borud/labeler/pkg/model"
	"github.com/borud/labeler/pkg/printer"
	"github.com/borud/labeler/pkg/raster"
	"github.com/borud/labeler/pkg/store"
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
	job, err := s.buildJob(r.Context(), r.PathValue("id"), r.URL.Query().Get("printer"), r.URL.Query().Get("target"), queryParams(r), 1)
	if err != nil {
		writeError(w, s.log, http.StatusBadRequest, err)
		return
	}

	bytes, err := printer.BuildJob(job.Profile, job.Job)
	if err != nil {
		writeError(w, s.log, http.StatusBadRequest, err)
		return
	}

	w.Header().Set("Content-Type", "application/octet-stream")
	w.Header().Set("Content-Length", strconv.Itoa(len(bytes)))
	w.Write(bytes)
}

// printLabel renders a label and sends it to a printer.
func (s *Server) printLabel(w http.ResponseWriter, r *http.Request) {
	req := printRequest{Sets: 1, Copies: 1}
	if err := readJSON(w, r, &req); err != nil {
		writeError(w, s.log, http.StatusBadRequest, err)
		return
	}

	job, err := s.buildJob(r.Context(), r.PathValue("id"), req.PrinterID, req.Target, req.Params, req.Copies)
	if err != nil {
		writeError(w, s.log, http.StatusBadRequest, err)
		return
	}

	if err := printer.Print(r.Context(), job.Target, job.Job, s.log); err != nil {
		writeError(w, s.log, http.StatusBadGateway, err)
		return
	}

	s.log.Info("printed label",
		"label", r.PathValue("id"), "printer", job.Target, "copies", job.Job.Copies)

	writeJSON(w, http.StatusOK, map[string]any{
		"printed": true,
		"copies":  job.Job.Copies,
	})
}

// printJob is everything needed to put one label on paper.
type printJob struct {
	Job printer.Job
	// Target is where the job goes: a stored transport, or a device id that
	// discovery returned. The driver resolves either.
	Target  string
	Profile libmodel.Profile
}

// buildJob assembles everything needed to print one label.
func (s *Server) buildJob(ctx context.Context, labelID, printerID, target string, params map[string]string, copies int) (printJob, error) {
	label, err := s.boundLabel(ctx, labelID, params)
	if err != nil {
		return printJob{}, err
	}

	destination, settings, profile, err := s.resolveDestination(ctx, printerID, target)
	if err != nil {
		return printJob{}, err
	}

	media, err := s.resolveMedia(ctx, label, profile.DPI())
	if err != nil {
		return printJob{}, err
	}

	result, err := raster.Render(label, s.fonts)
	if err != nil {
		return printJob{}, err
	}

	return newPrintJob(result.Bitmap, media, settings, destination, profile, copies), nil
}

// newPrintJob puts a rendered bitmap together with where it is going and the
// printer settings it goes with.
func newPrintJob(bitmap *raster.Bitmap, media model.Media, settings model.Printer, destination string, profile libmodel.Profile, copies int) printJob {
	if copies < 1 {
		copies = 1
	}

	return printJob{
		Job: printer.Job{
			Media:     media,
			Image:     bitmap.Gray(),
			Copies:    copies,
			Density:   settings.Density,
			Speed:     settings.Speed,
			Rotate180: settings.Rotate180,
			// Truncating a negative offset toward zero is as good as
			// rounding it: a dot is an eighth of a millimetre.
			OffsetXDots: model.MMToDotsAt(settings.OffsetXMM, profile.DPI()),
		},
		Target:  destination,
		Profile: profile,
	}
}

// boundLabel loads a label and substitutes any template slots.
func (s *Server) boundLabel(ctx context.Context, id string, params map[string]string) (model.Label, error) {
	label, err := s.store.GetLabel(ctx, id)
	if err != nil {
		return model.Label{}, err
	}
	return label.Bind(params), nil
}

// resolveDestination decides where a job goes and what geometry to assume.
//
// A stored printer contributes its transport; a discovered device contributes
// its id, which survives being unplugged and moved to another port in a way a
// transport address does not. Either way the profile matters, because the print
// head is narrower than the widest stock and content past it disappears.
func (s *Server) resolveDestination(ctx context.Context, id, target string) (string, model.Printer, libmodel.Profile, error) {
	if target != "" {
		return target, model.Printer{}, s.profileForTarget(ctx, target), nil
	}

	if id != "" {
		stored, err := s.store.GetPrinter(ctx, id)
		if err != nil {
			return "", model.Printer{}, printer.DefaultProfile(), err
		}
		return stored.Transport, stored, printer.DefaultProfile(), nil
	}

	printers, err := s.store.ListPrinters(ctx)
	if err != nil {
		return "", model.Printer{}, printer.DefaultProfile(), err
	}
	if len(printers) == 1 {
		return printers[0].Transport, printers[0], printer.DefaultProfile(), nil
	}

	devices, err := s.discover(ctx)
	if err == nil && len(devices) == 1 && len(printers) == 0 {
		return devices[0].ID, model.Printer{}, s.profileForTarget(ctx, devices[0].ID), nil
	}

	if len(printers) == 0 && len(devices) == 0 {
		return "", model.Printer{}, printer.DefaultProfile(), fmt.Errorf("no printer found or configured")
	}
	return "", model.Printer{}, printer.DefaultProfile(), fmt.Errorf("several printers are available; choose one")
}

// profileForTarget looks up the geometry of a discovered device.
//
// Falling back to the default rather than failing keeps a label printable when
// discovery cannot see the device — over the network, say — at the cost of
// assuming this printer family's geometry.
func (s *Server) profileForTarget(ctx context.Context, target string) libmodel.Profile {
	devices, err := s.discover(ctx)
	if err != nil {
		return printer.DefaultProfile()
	}

	for _, d := range devices {
		if d.ID != target && d.Target != target {
			continue
		}
		if profile, ok := printer.ProfileFor(d.Model); ok {
			return profile
		}
	}
	return printer.DefaultProfile()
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
