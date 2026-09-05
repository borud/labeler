package api

import (
	"fmt"
	"net/http"

	"github.com/borud/tspl/pkg/model"
)

func (s *Server) listPrinters(w http.ResponseWriter, r *http.Request) {
	printers, err := s.store.ListPrinters(r.Context())
	if err != nil {
		writeError(w, s.log, http.StatusInternalServerError, err)
		return
	}
	writeJSON(w, http.StatusOK, printers)
}

func (s *Server) createPrinter(w http.ResponseWriter, r *http.Request) {
	var p model.Printer
	if err := readJSON(w, r, &p); err != nil {
		writeError(w, s.log, http.StatusBadRequest, err)
		return
	}

	if p.ID == "" {
		p.ID = newID()
	}
	if p.DPI == 0 {
		p.DPI = model.DefaultDPI
	}

	created, err := s.store.CreatePrinter(r.Context(), p)
	if err != nil {
		writeError(w, s.log, http.StatusBadRequest, err)
		return
	}
	writeJSON(w, http.StatusCreated, created)
}

func (s *Server) getPrinter(w http.ResponseWriter, r *http.Request) {
	p, err := s.store.GetPrinter(r.Context(), r.PathValue("id"))
	if err != nil {
		writeError(w, s.log, http.StatusInternalServerError, err)
		return
	}
	writeJSON(w, http.StatusOK, p)
}

func (s *Server) updatePrinter(w http.ResponseWriter, r *http.Request) {
	var p model.Printer
	if err := readJSON(w, r, &p); err != nil {
		writeError(w, s.log, http.StatusBadRequest, err)
		return
	}

	id := r.PathValue("id")
	if p.ID != "" && p.ID != id {
		writeError(w, s.log, http.StatusBadRequest,
			fmt.Errorf("body id %q does not match path id %q", p.ID, id))
		return
	}
	p.ID = id

	updated, err := s.store.UpdatePrinter(r.Context(), p)
	if err != nil {
		writeError(w, s.log, http.StatusBadRequest, err)
		return
	}
	writeJSON(w, http.StatusOK, updated)
}

func (s *Server) deletePrinter(w http.ResponseWriter, r *http.Request) {
	if err := s.store.DeletePrinter(r.Context(), r.PathValue("id")); err != nil {
		writeError(w, s.log, http.StatusInternalServerError, err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}
