package api

import (
	"encoding/json"
	"errors"
	"fmt"
	"log/slog"
	"net/http"
	"strconv"

	"github.com/borud/labeler/pkg/store"
)

// maxBodyBytes bounds a request body. Labels carry inline images, so the limit
// has to be generous, but not so generous that one request can exhaust memory.
const maxBodyBytes = 16 << 20

// errorResponse is the body of every failure.
type errorResponse struct {
	Error string `json:"error"`
}

// writeJSON sends a value as JSON.
func writeJSON(w http.ResponseWriter, status int, v any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(status)

	if err := json.NewEncoder(w).Encode(v); err != nil {
		// The status line is already sent, so there is nothing useful left to
		// tell the client. Log it and move on.
		slog.Debug("write json response", "err", err)
	}
}

// writeError maps an error onto a status code and reports it.
//
// Only store.ErrNotFound is distinguished; everything else that reaches a
// handler is either bad input or a genuine fault, and the handler knows which.
func writeError(w http.ResponseWriter, log *slog.Logger, status int, err error) {
	if errors.Is(err, store.ErrNotFound) {
		status = http.StatusNotFound
	}
	if status >= http.StatusInternalServerError {
		log.Error("request failed", "status", status, "err", err)
	}
	writeJSON(w, status, errorResponse{Error: err.Error()})
}

// readJSON decodes a request body, rejecting unknown fields.
//
// Rejecting them turns a typo in a field name into an error the caller sees,
// rather than a silently ignored setting that leaves them wondering why their
// change did nothing.
func readJSON(w http.ResponseWriter, r *http.Request, v any) error {
	r.Body = http.MaxBytesReader(w, r.Body, maxBodyBytes)

	dec := json.NewDecoder(r.Body)
	dec.DisallowUnknownFields()

	if err := dec.Decode(v); err != nil {
		return fmt.Errorf("decode request body: %w", err)
	}
	return nil
}

// intParam reads an integer query parameter, falling back to a default.
func intParam(r *http.Request, name string, fallback int) (int, error) {
	raw := r.URL.Query().Get(name)
	if raw == "" {
		return fallback, nil
	}

	n, err := strconv.Atoi(raw)
	if err != nil {
		return 0, fmt.Errorf("parameter %q must be a number, got %q", name, raw)
	}
	return n, nil
}
