package sqlitestore

import (
	"context"

	"github.com/borud/dbx"
	"github.com/jmoiron/sqlx"

	"github.com/borud/labeler/pkg/model"
)

const printerColumns = `id, name, transport, dpi, density, speed, rotate_180, offset_x_mm, media_id, created_at, updated_at`

type printerStmts struct {
	insert dbx.EntityQueryRowxFunc[model.Printer]
	update dbx.EntityQueryRowxFunc[model.Printer]
	get    dbx.QueryRowxFunc[model.Printer]
	delete dbx.ExecFunc
	list   dbx.SelectFunc[model.Printer]
}

func newPrinterStmts(db *sqlx.DB) printerStmts {
	return printerStmts{
		insert: dbx.NewEntityQueryRowxFunc[model.Printer](db,
			`INSERT INTO printers (`+printerColumns+`)
			 VALUES (:id, :name, :transport, :dpi, :density, :speed, :rotate_180, :offset_x_mm, :media_id, :created_at, :updated_at)
			 RETURNING `+printerColumns),

		update: dbx.NewEntityQueryRowxFunc[model.Printer](db,
			`UPDATE printers
			    SET name = :name, transport = :transport, dpi = :dpi, density = :density,
			        speed = :speed, rotate_180 = :rotate_180, offset_x_mm = :offset_x_mm,
			        media_id = :media_id,
			        updated_at = :updated_at
			  WHERE id = :id
			 RETURNING `+printerColumns),

		get:    dbx.NewQueryRowxFunc[model.Printer](db, `SELECT `+printerColumns+` FROM printers WHERE id = ?`),
		delete: dbx.NewExecFunc(db, `DELETE FROM printers WHERE id = ?`),
		list:   dbx.NewSelectFunc[model.Printer](db, `SELECT `+printerColumns+` FROM printers ORDER BY name`),
	}
}

// CreatePrinter stores a new printer configuration.
func (s *Store) CreatePrinter(ctx context.Context, p model.Printer) (model.Printer, error) {
	if err := p.Validate(); err != nil {
		return model.Printer{}, err
	}

	stamp(&p.CreatedAt, &p.UpdatedAt)
	return s.printers.insert(ctx, p)
}

// GetPrinter returns one printer configuration.
func (s *Store) GetPrinter(ctx context.Context, id string) (model.Printer, error) {
	p, err := s.printers.get(ctx, id)
	return p, translateNotFound(err)
}

// UpdatePrinter replaces a printer configuration.
func (s *Store) UpdatePrinter(ctx context.Context, p model.Printer) (model.Printer, error) {
	if err := p.Validate(); err != nil {
		return model.Printer{}, err
	}

	p.UpdatedAt = model.Now()
	updated, err := s.printers.update(ctx, p)
	return updated, translateNotFound(err)
}

// DeletePrinter removes a printer configuration.
func (s *Store) DeletePrinter(ctx context.Context, id string) error {
	return translateNotFound(s.printers.delete(ctx, id))
}

// ListPrinters returns every printer configuration.
func (s *Store) ListPrinters(ctx context.Context) ([]model.Printer, error) {
	return nonNil(s.printers.list(ctx))
}
