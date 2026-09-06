package sqlitestore

import (
	"database/sql"
	"errors"

	"github.com/borud/labeler/pkg/model"
	"github.com/borud/labeler/pkg/store"
)

// translateNotFound converts the driver's no-rows error into the store's own,
// so callers do not have to know which database they are talking to. dbx wraps
// statement errors with the failing SQL, hence errors.Is rather than equality.
func translateNotFound(err error) error {
	if errors.Is(err, sql.ErrNoRows) {
		return store.ErrNotFound
	}
	return err
}

// nonNil returns an empty slice in place of a nil one.
//
// A query that matches nothing yields a nil slice, which marshals to JSON null
// rather than [], and an API consumer that has to handle both is one that will
// eventually handle neither.
func nonNil[T any](s []T, err error) ([]T, error) {
	if s == nil {
		return []T{}, err
	}
	return s, err
}

// stamp fills in creation and modification times on insert.
//
// A caller that supplies its own CreatedAt keeps it, which is what makes
// importing existing labels and restoring a backup preserve their history
// rather than rewriting it to the moment of import.
func stamp(createdAt, updatedAt *model.UnixTime) {
	now := model.Now()
	if createdAt.Time().IsZero() {
		*createdAt = now
	}
	*updatedAt = now
}
