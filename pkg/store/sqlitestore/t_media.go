package sqlitestore

import (
	"context"

	"github.com/borud/dbx"
	"github.com/jmoiron/sqlx"

	"github.com/borud/labeler/pkg/model"
)

const mediaColumns = `id, name, width_mm, height_mm, gap_mm, offset_mm, kind, created_at, updated_at`

type mediaStmts struct {
	insert dbx.EntityQueryRowxFunc[model.Media]
	update dbx.EntityQueryRowxFunc[model.Media]
	get    dbx.QueryRowxFunc[model.Media]
	delete dbx.ExecFunc
	list   dbx.SelectFunc[model.Media]
	page   dbx.PaginatedSelectFunc[model.Media]
	iter   dbx.QueryxIteratorFunc[model.Media]
}

func newMediaStmts(db *sqlx.DB) mediaStmts {
	return mediaStmts{
		insert: dbx.NewEntityQueryRowxFunc[model.Media](db,
			`INSERT INTO media (`+mediaColumns+`)
			 VALUES (:id, :name, :width_mm, :height_mm, :gap_mm, :offset_mm, :kind, :created_at, :updated_at)
			 RETURNING `+mediaColumns),

		update: dbx.NewEntityQueryRowxFunc[model.Media](db,
			`UPDATE media
			    SET name = :name, width_mm = :width_mm, height_mm = :height_mm,
			        gap_mm = :gap_mm, offset_mm = :offset_mm, kind = :kind,
			        updated_at = :updated_at
			  WHERE id = :id
			 RETURNING `+mediaColumns),

		get:    dbx.NewQueryRowxFunc[model.Media](db, `SELECT `+mediaColumns+` FROM media WHERE id = ?`),
		delete: dbx.NewExecFunc(db, `DELETE FROM media WHERE id = ?`),
		list:   dbx.NewSelectFunc[model.Media](db, `SELECT `+mediaColumns+` FROM media ORDER BY name`),
		iter:   dbx.NewQueryxIteratorFunc[model.Media](db, `SELECT `+mediaColumns+` FROM media ORDER BY name`),
		page: dbx.NewPaginatedSelectFunc(db, "media", "id", "",
			func(m model.Media) string { return m.ID }),
	}
}

// CreateMedia stores a new media definition.
func (s *Store) CreateMedia(ctx context.Context, m model.Media) (model.Media, error) {
	if err := m.Validate(); err != nil {
		return model.Media{}, err
	}

	stamp(&m.CreatedAt, &m.UpdatedAt)
	return s.media.insert(ctx, m)
}

// GetMedia returns one media definition.
func (s *Store) GetMedia(ctx context.Context, id string) (model.Media, error) {
	m, err := s.media.get(ctx, id)
	return m, translateNotFound(err)
}

// UpdateMedia replaces a media definition.
func (s *Store) UpdateMedia(ctx context.Context, m model.Media) (model.Media, error) {
	if err := m.Validate(); err != nil {
		return model.Media{}, err
	}

	m.UpdatedAt = model.Now()
	updated, err := s.media.update(ctx, m)
	return updated, translateNotFound(err)
}

// DeleteMedia removes a media definition. Labels keep their own dimensions, so
// removing the stock they were designed for does not break them.
func (s *Store) DeleteMedia(ctx context.Context, id string) error {
	return translateNotFound(s.media.delete(ctx, id))
}

// ListMedia returns every media definition.
func (s *Store) ListMedia(ctx context.Context) ([]model.Media, error) {
	return nonNil(s.media.list(ctx))
}

// PageMedia returns one page of media definitions.
func (s *Store) PageMedia(ctx context.Context, page dbx.PageRequest) ([]model.Media, dbx.PageResponse, error) {
	rows, resp, err := s.media.page(ctx, page)
	rows, err = nonNil(rows, err)
	return rows, resp, err
}

// IterMedia streams every media definition.
func (s *Store) IterMedia(ctx context.Context) func(func(model.Media, error) bool) {
	return s.media.iter(ctx)
}
