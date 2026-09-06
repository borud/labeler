// Package store is the persistence layer. It defines the Store interface that
// the rest of the application depends on; implementations live in
// subdirectories.
package store

import (
	"context"
	"errors"

	"github.com/borud/dbx"

	"github.com/borud/labeler/pkg/model"
)

// ErrNotFound is returned when a lookup finds nothing. Implementations
// translate their driver's own no-rows error into this so callers do not have
// to know which database they are talking to.
var ErrNotFound = errors.New("not found")

// Store is the persistence interface, grouped by the table each method touches.
//
// Every listing operation comes in three forms, because they answer genuinely
// different questions: List returns everything and suits small sets a user
// interface renders whole, Page walks a large set a screen at a time, and Iter
// streams without holding the whole result in memory.
type Store interface {
	// Media.
	CreateMedia(ctx context.Context, m model.Media) (model.Media, error)
	GetMedia(ctx context.Context, id string) (model.Media, error)
	UpdateMedia(ctx context.Context, m model.Media) (model.Media, error)
	DeleteMedia(ctx context.Context, id string) error
	ListMedia(ctx context.Context) ([]model.Media, error)
	PageMedia(ctx context.Context, page dbx.PageRequest) ([]model.Media, dbx.PageResponse, error)
	IterMedia(ctx context.Context) func(func(model.Media, error) bool)

	// Labels.
	CreateLabel(ctx context.Context, l model.Label) (model.Label, error)
	GetLabel(ctx context.Context, id string) (model.Label, error)
	UpdateLabel(ctx context.Context, l model.Label) (model.Label, error)
	DeleteLabel(ctx context.Context, id string) error
	ListLabels(ctx context.Context) ([]model.Label, error)
	ListTemplates(ctx context.Context) ([]model.Label, error)
	PageLabels(ctx context.Context, page dbx.PageRequest) ([]model.Label, dbx.PageResponse, error)
	IterLabels(ctx context.Context) func(func(model.Label, error) bool)

	// Printers.
	CreatePrinter(ctx context.Context, p model.Printer) (model.Printer, error)
	GetPrinter(ctx context.Context, id string) (model.Printer, error)
	UpdatePrinter(ctx context.Context, p model.Printer) (model.Printer, error)
	DeletePrinter(ctx context.Context, id string) error
	ListPrinters(ctx context.Context) ([]model.Printer, error)

	Close() error
}
