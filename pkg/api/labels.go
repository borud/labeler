package api

import (
	"crypto/rand"
	"encoding/hex"
	"fmt"
	"net/http"

	"github.com/borud/labeler/pkg/model"
)

// newID returns an identifier for a newly created entity.
//
// Random rather than sequential so that a label exported from one installation
// and imported into another does not collide with whatever happened to be
// created there in the meantime.
func newID() string {
	var b [12]byte
	if _, err := rand.Read(b[:]); err != nil {
		panic("crypto/rand failed: " + err.Error())
	}
	return hex.EncodeToString(b[:])
}

func (s *Server) listLabels(w http.ResponseWriter, r *http.Request) {
	list := s.store.ListLabels
	if r.URL.Query().Get("template") == "true" {
		list = s.store.ListTemplates
	}

	labels, err := list(r.Context())
	if err != nil {
		writeError(w, s.log, http.StatusInternalServerError, err)
		return
	}
	writeJSON(w, http.StatusOK, labels)
}

func (s *Server) createLabel(w http.ResponseWriter, r *http.Request) {
	var l model.Label
	if err := readJSON(w, r, &l); err != nil {
		writeError(w, s.log, http.StatusBadRequest, err)
		return
	}

	if l.ID == "" {
		l.ID = newID()
	}
	if l.DPI == 0 {
		l.DPI = model.DefaultDPI
	}

	// A label sized from its media is the common case, and asking the caller to
	// do the millimetre-to-dot conversion invites two answers to the same
	// question.
	if l.WidthDots == 0 && l.HeightDots == 0 && l.MediaID != "" {
		media, err := s.store.GetMedia(r.Context(), l.MediaID)
		if err != nil {
			writeError(w, s.log, http.StatusBadRequest, fmt.Errorf("media %q: %w", l.MediaID, err))
			return
		}
		l.WidthDots = media.WidthDots(l.DPI)
		l.HeightDots = media.HeightDots(l.DPI)
	}

	l, err := prepareLabelImages(l)
	if err != nil {
		writeError(w, s.log, http.StatusBadRequest, err)
		return
	}

	created, err := s.store.CreateLabel(r.Context(), l)
	if err != nil {
		writeError(w, s.log, http.StatusBadRequest, err)
		return
	}
	writeJSON(w, http.StatusCreated, created)
}

func (s *Server) getLabel(w http.ResponseWriter, r *http.Request) {
	l, err := s.store.GetLabel(r.Context(), r.PathValue("id"))
	if err != nil {
		writeError(w, s.log, http.StatusInternalServerError, err)
		return
	}
	writeJSON(w, http.StatusOK, l)
}

func (s *Server) updateLabel(w http.ResponseWriter, r *http.Request) {
	var l model.Label
	if err := readJSON(w, r, &l); err != nil {
		writeError(w, s.log, http.StatusBadRequest, err)
		return
	}

	id := r.PathValue("id")
	if l.ID != "" && l.ID != id {
		writeError(w, s.log, http.StatusBadRequest,
			fmt.Errorf("body id %q does not match path id %q", l.ID, id))
		return
	}
	l.ID = id

	l, err := prepareLabelImages(l)
	if err != nil {
		writeError(w, s.log, http.StatusBadRequest, err)
		return
	}

	updated, err := s.store.UpdateLabel(r.Context(), l)
	if err != nil {
		writeError(w, s.log, http.StatusBadRequest, err)
		return
	}
	writeJSON(w, http.StatusOK, updated)
}

func (s *Server) deleteLabel(w http.ResponseWriter, r *http.Request) {
	if err := s.store.DeleteLabel(r.Context(), r.PathValue("id")); err != nil {
		writeError(w, s.log, http.StatusInternalServerError, err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}
