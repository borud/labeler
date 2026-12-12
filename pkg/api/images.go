package api

import (
	"fmt"
	"io"
	"net/http"

	"github.com/borud/labeler/pkg/model"
	"github.com/borud/labeler/pkg/raster"
)

// maxUploadBytes bounds an uploaded image. A phone photograph is a few
// megabytes; this leaves room for a large PNG without letting one request
// exhaust memory.
const maxUploadBytes = 32 << 20

// preparedImage is the reply to an image upload.
type preparedImage struct {
	// Data is the prepared image, PNG encoded. It is base64 in JSON, which is
	// how a label carries an image.
	Data []byte `json:"data"`
}

// prepareImage takes an image file as the request body and returns it the way
// a label keeps it. See raster.PrepareImage.
func (s *Server) prepareImage(w http.ResponseWriter, r *http.Request) {
	r.Body = http.MaxBytesReader(w, r.Body, maxUploadBytes)

	data, err := io.ReadAll(r.Body)
	if err != nil {
		writeError(w, s.log, http.StatusBadRequest, fmt.Errorf("read image: %w", err))
		return
	}

	prepared, err := raster.PrepareImage(data)
	if err != nil {
		writeError(w, s.log, http.StatusBadRequest, err)
		return
	}
	writeJSON(w, http.StatusOK, preparedImage{Data: prepared})
}

// prepareLabelImages brings every image in a label down to what an upload
// would have been made into.
//
// Labels saved before images were prepared on the way in carry the original
// file, and render slowly for as long as they do. Doing it on save fixes them
// the next time they are touched, and costs nothing for an image that is
// already prepared.
func prepareLabelImages(l model.Label) (model.Label, error) {
	for i, o := range l.Objects {
		if o.Kind != model.KindImage || o.Image == nil || len(o.Image.Data) == 0 {
			continue
		}
		if raster.Prepared(o.Image.Data) {
			continue
		}

		prepared, err := raster.PrepareImage(o.Image.Data)
		if err != nil {
			return l, fmt.Errorf("object %q: %w", o.ID, err)
		}

		props := *o.Image
		props.Data = prepared
		l.Objects[i].Image = &props
	}
	return l, nil
}
