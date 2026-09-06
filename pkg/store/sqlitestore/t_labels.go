package sqlitestore

import (
	"context"

	"github.com/borud/dbx"
	"github.com/jmoiron/sqlx"

	"github.com/borud/labeler/pkg/model"
)

const labelColumns = `id, name, media_id, dpi, width_dots, height_dots, objects, is_template, params, created_at, updated_at`

type labelStmts struct {
	insert    dbx.EntityQueryRowxFunc[model.Label]
	update    dbx.EntityQueryRowxFunc[model.Label]
	get       dbx.QueryRowxFunc[model.Label]
	delete    dbx.ExecFunc
	list      dbx.SelectFunc[model.Label]
	templates dbx.SelectFunc[model.Label]
	page      dbx.PaginatedSelectFunc[model.Label]
	iter      dbx.QueryxIteratorFunc[model.Label]
}

func newLabelStmts(db *sqlx.DB) labelStmts {
	return labelStmts{
		insert: dbx.NewEntityQueryRowxFunc[model.Label](db,
			`INSERT INTO labels (`+labelColumns+`)
			 VALUES (:id, :name, :media_id, :dpi, :width_dots, :height_dots, :objects,
			         :is_template, :params, :created_at, :updated_at)
			 RETURNING `+labelColumns),

		update: dbx.NewEntityQueryRowxFunc[model.Label](db,
			`UPDATE labels
			    SET name = :name, media_id = :media_id, dpi = :dpi,
			        width_dots = :width_dots, height_dots = :height_dots,
			        objects = :objects, is_template = :is_template, params = :params,
			        updated_at = :updated_at
			  WHERE id = :id
			 RETURNING `+labelColumns),

		get:    dbx.NewQueryRowxFunc[model.Label](db, `SELECT `+labelColumns+` FROM labels WHERE id = ?`),
		delete: dbx.NewExecFunc(db, `DELETE FROM labels WHERE id = ?`),
		list:   dbx.NewSelectFunc[model.Label](db, `SELECT `+labelColumns+` FROM labels ORDER BY name`),
		templates: dbx.NewSelectFunc[model.Label](db,
			`SELECT `+labelColumns+` FROM labels WHERE is_template = 1 ORDER BY name`),
		iter: dbx.NewQueryxIteratorFunc[model.Label](db, `SELECT `+labelColumns+` FROM labels ORDER BY name`),
		page: dbx.NewPaginatedSelectFunc(db, "labels", "id", "",
			func(l model.Label) string { return l.ID }),
	}
}

// CreateLabel stores a new label.
func (s *Store) CreateLabel(ctx context.Context, l model.Label) (model.Label, error) {
	if err := l.Validate(); err != nil {
		return model.Label{}, err
	}

	stamp(&l.CreatedAt, &l.UpdatedAt)
	return s.labels.insert(ctx, l)
}

// GetLabel returns one label.
func (s *Store) GetLabel(ctx context.Context, id string) (model.Label, error) {
	l, err := s.labels.get(ctx, id)
	return l, translateNotFound(err)
}

// UpdateLabel replaces a label.
func (s *Store) UpdateLabel(ctx context.Context, l model.Label) (model.Label, error) {
	if err := l.Validate(); err != nil {
		return model.Label{}, err
	}

	l.UpdatedAt = model.Now()
	updated, err := s.labels.update(ctx, l)
	return updated, translateNotFound(err)
}

// DeleteLabel removes a label.
func (s *Store) DeleteLabel(ctx context.Context, id string) error {
	return translateNotFound(s.labels.delete(ctx, id))
}

// ListLabels returns every label, templates included.
func (s *Store) ListLabels(ctx context.Context) ([]model.Label, error) {
	return nonNil(s.labels.list(ctx))
}

// ListTemplates returns only the labels marked as templates.
func (s *Store) ListTemplates(ctx context.Context) ([]model.Label, error) {
	return nonNil(s.labels.templates(ctx))
}

// PageLabels returns one page of labels.
func (s *Store) PageLabels(ctx context.Context, page dbx.PageRequest) ([]model.Label, dbx.PageResponse, error) {
	rows, resp, err := s.labels.page(ctx, page)
	rows, err = nonNil(rows, err)
	return rows, resp, err
}

// IterLabels streams every label.
func (s *Store) IterLabels(ctx context.Context) func(func(model.Label, error) bool) {
	return s.labels.iter(ctx)
}
