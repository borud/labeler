package api

import (
	"bytes"
	"cmp"
	"context"
	"errors"
	"fmt"
	"image"
	"net/http"
	"slices"
	"strings"

	"github.com/borud/labeler/pkg/model"
	"github.com/borud/labeler/pkg/printer"
	"github.com/borud/labeler/pkg/raster"
	"github.com/borud/labeler/pkg/store"
)

// quickFont is the face quick print uses when the caller does not name one.
//
// Bold and condensed because the point of a quick label is to be read from
// across a room: a condensed face fits more letters across a sticker at the
// same height, so the search settles on a larger size, and a heavy stem stays
// solid at 203 dpi where a light one breaks up.
const quickFont = "barlow condensed"

// quickMarginsMM are the margins quick print offers, on every side of the
// sticker. Normal is what an empty choice means.
//
// They are wider than the stock alone would need, because where the print
// lands across the label varies by a millimetre or two from printer to printer
// and roll to roll. Text set right up to the edge loses a letter to that; a
// little more air costs a fraction of the type size.
var quickMarginsMM = map[string]float64{
	"tight":  2,
	"normal": 4,
	"wide":   6,
}

// quickRequest describes a one-line-of-thought label: some text, set as large
// as the sticker allows.
type quickRequest struct {
	Text   string `json:"text"`
	Font   string `json:"font"`
	Bold   bool   `json:"bold"`
	Wrap   bool   `json:"wrap"`
	Rotate bool   `json:"rotate"`
	Margin string `json:"margin"`
	// MediaID is the sticker the text is fitted to. The client names it rather
	// than the server reading it off the printer, so the preview shows exactly
	// the stock the client believes is loaded and a print can tell when that
	// belief has gone stale.
	MediaID   string `json:"mediaId"`
	PrinterID string `json:"printerId"`
	Scale     int    `json:"scale"`
}

// quickPreviewResponse is the sticker as it will print.
type quickPreviewResponse struct {
	PNG    string   `json:"png"`
	SizePt float64  `json:"sizePt"`
	Lines  []string `json:"lines"`
	// WidthDots and HeightDots are the sticker's, upright, whatever the
	// rotation of the text on it.
	WidthDots  int    `json:"widthDots"`
	HeightDots int    `json:"heightDots"`
	MediaID    string `json:"mediaId"`
	// LineBoxes are where each line's ink is on the sticker, in sticker dots
	// after any rotation, in the order of Lines. They let a client draw a caret
	// after the last letter without knowing how the text was laid out.
	LineBoxes []quickBox `json:"lineBoxes"`
}

// quickBox is a rectangle on the sticker, in dots.
type quickBox struct {
	X int `json:"x"`
	Y int `json:"y"`
	W int `json:"w"`
	H int `json:"h"`
}

// quickLabel is a composed quick print sticker.
type quickLabel struct {
	bitmap *raster.Bitmap
	media  model.Media
	sizePt float64
	lines  []string
	boxes  []quickBox
}

// quickPreview renders a quick print sticker without printing it.
//
// Nothing is stored: a quick label exists only for as long as the request that
// describes it, so there is no label to save, list or clean up afterwards.
func (s *Server) quickPreview(w http.ResponseWriter, r *http.Request) {
	req := quickRequest{Scale: defaultPreviewScale}
	if err := readJSON(w, r, &req); err != nil {
		writeError(w, s.log, http.StatusBadRequest, err)
		return
	}

	dpi, err := s.previewDPI(r.Context(), req.PrinterID)
	if err != nil {
		writeError(w, s.log, http.StatusInternalServerError, err)
		return
	}

	label, status, err := s.composeQuick(r.Context(), req, dpi)
	if err != nil {
		writeError(w, s.log, status, err)
		return
	}

	var png bytes.Buffer
	if err := label.bitmap.PNG(&png, req.Scale); err != nil {
		writeError(w, s.log, http.StatusBadRequest, err)
		return
	}

	writeJSON(w, http.StatusOK, quickPreviewResponse{
		PNG:        dataURL("image/png", png.Bytes()),
		SizePt:     label.sizePt,
		Lines:      label.lines,
		WidthDots:  label.bitmap.Width,
		HeightDots: label.bitmap.Height,
		MediaID:    label.media.ID,
		LineBoxes:  label.boxes,
	})
}

// quickPrint composes a quick print sticker and sends it to a printer.
func (s *Server) quickPrint(w http.ResponseWriter, r *http.Request) {
	// One label per press. Someone who wants another presses Print again,
	// which keeps the screen down to the text and the button.
	req := quickRequest{Scale: defaultPreviewScale}
	if err := readJSON(w, r, &req); err != nil {
		writeError(w, s.log, http.StatusBadRequest, err)
		return
	}

	if req.PrinterID == "" {
		writeError(w, s.log, http.StatusBadRequest, errors.New("printerId is required"))
		return
	}
	if strings.TrimSpace(req.Text) == "" {
		writeError(w, s.log, http.StatusBadRequest, errors.New("nothing to print"))
		return
	}

	destination, settings, profile, err := s.resolveDestination(r.Context(), req.PrinterID, "")
	if err != nil {
		writeError(w, s.log, http.StatusBadRequest, err)
		return
	}

	// Another phone may have changed the loaded stock since this one last
	// looked. Printing anyway would fit the text to a sticker that is not in
	// the printer, so the caller is told to look again instead.
	if settings.MediaID != "" && settings.MediaID != req.MediaID {
		writeError(w, s.log, http.StatusConflict,
			fmt.Errorf("printer %q is loaded with %q, not %q", settings.ID, settings.MediaID, req.MediaID))
		return
	}

	label, status, err := s.composeQuick(r.Context(), req, printerDPI(settings))
	if err != nil {
		writeError(w, s.log, status, err)
		return
	}

	job := newPrintJob(label.bitmap, label.media, settings, destination, profile, 1)
	if err := printer.Print(r.Context(), job.Target, job.Job, s.log); err != nil {
		writeError(w, s.log, http.StatusBadGateway, err)
		return
	}

	s.log.Info("printed quick label",
		"printer", job.Target, "media", label.media.ID, "sizePt", label.sizePt)

	writeJSON(w, http.StatusOK, map[string]any{"printed": true})
}

// composeQuick draws a quick print sticker at a resolution. The status
// returned with an error says whose fault it was.
func (s *Server) composeQuick(ctx context.Context, req quickRequest, dpi int) (quickLabel, int, error) {
	marginName := cmp.Or(req.Margin, "normal")
	marginMM, ok := quickMarginsMM[marginName]
	if !ok {
		return quickLabel{}, http.StatusBadRequest, fmt.Errorf("unknown margin %q", req.Margin)
	}

	family, err := s.quickFamily(req.Font)
	if err != nil {
		return quickLabel{}, http.StatusBadRequest, err
	}

	if req.MediaID == "" {
		return quickLabel{}, http.StatusBadRequest, errors.New("mediaId is required")
	}
	media, err := s.store.GetMedia(ctx, req.MediaID)
	if errors.Is(err, store.ErrNotFound) {
		return quickLabel{}, http.StatusBadRequest, fmt.Errorf("unknown media %q", req.MediaID)
	}
	if err != nil {
		return quickLabel{}, http.StatusInternalServerError, err
	}

	canvas, err := raster.New(media.WidthDots(dpi), media.HeightDots(dpi))
	if err != nil {
		return quickLabel{}, http.StatusBadRequest, fmt.Errorf("media %q: %w", media.ID, err)
	}

	margin := model.MMToDotsAt(marginMM, dpi)
	boxW, boxH := canvas.Width-2*margin, canvas.Height-2*margin
	if boxW <= 0 || boxH <= 0 {
		return quickLabel{}, http.StatusBadRequest,
			fmt.Errorf("a %s margin leaves no room on %q", marginName, media.ID)
	}

	// Turned text is laid out in the turned box, so a long word on a tall
	// narrow sticker runs along its length.
	if req.Rotate {
		boxW, boxH = boxH, boxW
	}

	text, err := raster.DrawTextMax(model.TextProps{
		Content: req.Text,
		Font:    family,
		Bold:    req.Bold,
		Wrap:    req.Wrap,
	}, boxW, boxH, dpi, s.fonts)
	if err != nil {
		return quickLabel{}, http.StatusBadRequest, err
	}

	drawn := text.Bitmap
	if req.Rotate {
		if drawn, err = drawn.Rotated(model.Rotate90); err != nil {
			return quickLabel{}, http.StatusInternalServerError, err
		}
	}
	canvas.Draw(drawn, margin, margin)

	boxes := make([]quickBox, 0, len(text.LineBoxes))
	for _, box := range text.LineBoxes {
		boxes = append(boxes, stickerBox(box, text.Bitmap.Height, margin, req.Rotate))
	}

	return quickLabel{
		bitmap: canvas,
		media:  media,
		sizePt: text.SizePt,
		lines:  text.Lines,
		boxes:  boxes,
	}, http.StatusOK, nil
}

// stickerBox moves a rectangle from the text box onto the sticker: turned as
// the text was, if it was, then shifted by the margin. boxH is the height of
// the text box before turning.
//
// Turning a quarter clockwise sends the dot (x, y) to (boxH-1-y, x), so a
// rectangle's right edge becomes its bottom and its bottom its left.
func stickerBox(r image.Rectangle, boxH, margin int, rotate bool) quickBox {
	if rotate {
		r = image.Rect(boxH-r.Max.Y, r.Min.X, boxH-r.Min.Y, r.Max.X)
	}
	r = r.Add(image.Pt(margin, margin))
	return quickBox{X: r.Min.X, Y: r.Min.Y, W: r.Dx(), H: r.Dy()}
}

// quickFamily resolves the requested font family.
//
// The font set itself would fall back or fail only once there was text to
// draw; checking here means an unknown family is reported even for an empty
// sticker, rather than appearing to work until the first letter is typed.
func (s *Server) quickFamily(name string) (string, error) {
	if name == "" {
		return quickFont, nil
	}
	if !slices.Contains(s.fonts.Families(), strings.ToLower(name)) {
		return "", fmt.Errorf("unknown font family %q", name)
	}
	return name, nil
}

// previewDPI is the resolution a preview is drawn at: the printer's if one is
// named, the usual one otherwise.
//
// A printer that no longer exists is not an error. A phone remembers its
// choice of printer, and a stale choice should still show a preview; the
// print itself will say the printer is gone.
func (s *Server) previewDPI(ctx context.Context, printerID string) (int, error) {
	if printerID == "" {
		return model.DefaultDPI, nil
	}

	p, err := s.store.GetPrinter(ctx, printerID)
	if errors.Is(err, store.ErrNotFound) {
		return model.DefaultDPI, nil
	}
	if err != nil {
		return 0, err
	}
	return printerDPI(p), nil
}

// printerDPI is a printer's resolution, or the usual one if it has not said.
func printerDPI(p model.Printer) int {
	if p.DPI <= 0 {
		return model.DefaultDPI
	}
	return p.DPI
}
