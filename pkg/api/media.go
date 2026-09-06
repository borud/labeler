package api

import (
	"fmt"
	"net/http"

	"github.com/borud/labeler/pkg/model"
)

func (s *Server) listMedia(w http.ResponseWriter, r *http.Request) {
	media, err := s.store.ListMedia(r.Context())
	if err != nil {
		writeError(w, s.log, http.StatusInternalServerError, err)
		return
	}
	writeJSON(w, http.StatusOK, media)
}

func (s *Server) createMedia(w http.ResponseWriter, r *http.Request) {
	var m model.Media
	if err := readJSON(w, r, &m); err != nil {
		writeError(w, s.log, http.StatusBadRequest, err)
		return
	}

	if m.ID == "" {
		m.ID = newID()
	}

	created, err := s.store.CreateMedia(r.Context(), m)
	if err != nil {
		writeError(w, s.log, http.StatusBadRequest, err)
		return
	}
	writeJSON(w, http.StatusCreated, created)
}

func (s *Server) getMedia(w http.ResponseWriter, r *http.Request) {
	m, err := s.store.GetMedia(r.Context(), r.PathValue("id"))
	if err != nil {
		writeError(w, s.log, http.StatusInternalServerError, err)
		return
	}
	writeJSON(w, http.StatusOK, m)
}

func (s *Server) updateMedia(w http.ResponseWriter, r *http.Request) {
	var m model.Media
	if err := readJSON(w, r, &m); err != nil {
		writeError(w, s.log, http.StatusBadRequest, err)
		return
	}

	// The path is authoritative, so a body naming a different id is a mistake
	// worth reporting rather than quietly renaming or overwriting something
	// else.
	id := r.PathValue("id")
	if m.ID != "" && m.ID != id {
		writeError(w, s.log, http.StatusBadRequest,
			fmt.Errorf("body id %q does not match path id %q", m.ID, id))
		return
	}
	m.ID = id

	updated, err := s.store.UpdateMedia(r.Context(), m)
	if err != nil {
		writeError(w, s.log, http.StatusBadRequest, err)
		return
	}
	writeJSON(w, http.StatusOK, updated)
}

func (s *Server) deleteMedia(w http.ResponseWriter, r *http.Request) {
	if err := s.store.DeleteMedia(r.Context(), r.PathValue("id")); err != nil {
		writeError(w, s.log, http.StatusInternalServerError, err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}
