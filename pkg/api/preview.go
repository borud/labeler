package api

import (
	"bytes"
	"encoding/base64"
	"fmt"
	"net/http"

	"github.com/borud/labeler/pkg/model"
	"github.com/borud/labeler/pkg/raster"
)

// previewRequest renders a label the caller is holding, which has not been
// saved and may never be.
type previewRequest struct {
	Label  model.Label       `json:"label"`
	Scale  int               `json:"scale"`
	Params map[string]string `json:"params,omitempty"`
}

// previewResponse carries the rendered label and the geometry the renderer
// settled on.
type previewResponse struct {
	// PNG is a data URL, so the designer can put it straight into an img
	// element. An img can only issue a GET, and the label being previewed is
	// too large for a URL, so the image comes back in the response body of the
	// POST that carried the document.
	PNG string `json:"png"`
	// Sizes reports the footprint each object actually occupies. A barcode or
	// QR code sizes itself from its data, so this is how the designer draws a
	// selection outline around what was really rendered rather than around the
	// size someone typed.
	Sizes map[string]raster.Size `json:"sizes"`
	// Text reports the metrics each text object was laid out with, so an editor
	// can set a text box at the size it will actually print rather than at the
	// size that was asked for.
	Text map[string]raster.TextMetrics `json:"text"`
}

// preview renders a label supplied in the request rather than one from the
// store.
//
// The editor holds a working copy that the server has never seen. Rendering the
// stored label instead would show the designer a picture of the last save,
// which is worse than no preview: it looks live, and it is wrong the moment
// anything is edited.
//
// Nothing here touches the store, so previewing costs nothing and a label that
// is never saved never exists.
func (s *Server) preview(w http.ResponseWriter, r *http.Request) {
	req := previewRequest{Scale: defaultPreviewScale}
	if err := readJSON(w, r, &req); err != nil {
		writeError(w, s.log, http.StatusBadRequest, err)
		return
	}

	// The working copy has no identity until it is saved, and Validate insists
	// on one. A preview does not care which label this is.
	label := req.Label.Bind(req.Params)
	if label.ID == "" {
		label.ID = "preview"
	}

	result, err := raster.Render(label, s.fonts)
	if err != nil {
		writeError(w, s.log, http.StatusBadRequest, err)
		return
	}

	var png bytes.Buffer
	if err := result.Bitmap.PNG(&png, req.Scale); err != nil {
		writeError(w, s.log, http.StatusBadRequest, err)
		return
	}

	writeJSON(w, http.StatusOK, previewResponse{
		PNG:   dataURL("image/png", png.Bytes()),
		Sizes: result.Sizes,
		Text:  result.Text,
	})
}

// dataURL encodes bytes as a data URL.
func dataURL(mediaType string, data []byte) string {
	return fmt.Sprintf("data:%s;base64,%s", mediaType, base64.StdEncoding.EncodeToString(data))
}
