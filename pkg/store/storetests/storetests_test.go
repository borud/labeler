// Package storetests exercises a store.Store implementation against a real
// database.
//
// There are no mocks here on purpose. Most of what can go wrong in this layer —
// a column that does not round-trip, a JSON document that comes back as null, a
// delete that silently matches nothing — is precisely the behaviour a mock
// would be written to fake.
package storetests

import (
	"context"
	"errors"
	"io"
	"log/slog"
	"os"
	"slices"
	"testing"
	"time"

	"github.com/borud/dbx"

	"github.com/borud/labeler/pkg/model"
	"github.com/borud/labeler/pkg/store"
	"github.com/borud/labeler/pkg/store/sqlitestore"
)

// TestMain silences the migration line dbx logs on every open, which otherwise
// buries the actual test output under one line per store created.
func TestMain(m *testing.M) {
	slog.SetDefault(slog.New(slog.NewTextHandler(io.Discard, nil)))
	os.Exit(m.Run())
}

func newStore(t *testing.T) store.Store {
	t.Helper()

	s, err := sqlitestore.Create(":memory:")
	if err != nil {
		t.Fatalf("create store: %v", err)
	}
	t.Cleanup(func() {
		if err := s.Close(); err != nil {
			t.Errorf("close store: %v", err)
		}
	})
	return s
}

func testMedia(id string) model.Media {
	return model.Media{
		ID: id, Name: "50x40 gap", Kind: model.MediaGap,
		WidthMM: 50, HeightMM: 40, GapMM: 3, OffsetMM: 0,
	}
}

func testLabel(id string) model.Label {
	return model.Label{
		ID: id, Name: "shipping", MediaID: "m1",
		DPI: model.DefaultDPI, WidthDots: 400, HeightDots: 320,
		Objects: model.Objects{{
			ID: "t1", Kind: model.KindText, X: 10, Y: 10, W: 200, H: 40,
			Text: &model.TextProps{Content: "Hello", Font: "sans", SizePt: 12},
		}},
		Params: model.ParamDefs{{Name: "sku", Default: "X"}},
	}
}

func testPrinter(id string) model.Printer {
	return model.Printer{
		ID: id, Name: "XP-420B", Transport: "null://",
		DPI: model.DefaultDPI, Density: 8, Speed: 4,
		MediaID: "m1", OffsetXMM: -2.5,
	}
}

func TestMediaRoundTrip(t *testing.T) {
	s := newStore(t)
	ctx := context.Background()

	created, err := s.CreateMedia(ctx, testMedia("m1"))
	if err != nil {
		t.Fatalf("CreateMedia: %v", err)
	}

	got, err := s.GetMedia(ctx, "m1")
	if err != nil {
		t.Fatalf("GetMedia: %v", err)
	}

	if got.Name != created.Name || got.Kind != created.Kind {
		t.Errorf("got %+v, want %+v", got, created)
	}
	// Millimetres are floats; they must survive the trip exactly, since a
	// drifting label size would be very hard to notice.
	if got.WidthMM != 50 || got.HeightMM != 40 || got.GapMM != 3 {
		t.Errorf("dimensions = %g x %g gap %g, want 50 x 40 gap 3", got.WidthMM, got.HeightMM, got.GapMM)
	}
}

func TestTimestampsAreSetOnCreate(t *testing.T) {
	s := newStore(t)

	created, err := s.CreateMedia(context.Background(), testMedia("m1"))
	if err != nil {
		t.Fatalf("CreateMedia: %v", err)
	}

	if created.CreatedAt.Time().IsZero() || created.UpdatedAt.Time().IsZero() {
		t.Fatal("timestamps were not set")
	}
	if since := time.Since(created.CreatedAt.Time()); since > time.Minute || since < -time.Minute {
		t.Errorf("CreatedAt is %v away from now", since)
	}
}

func TestCreatePreservesAnExplicitCreatedAt(t *testing.T) {
	// Importing a label or restoring a backup should keep its history rather
	// than rewriting it to the moment of import.
	s := newStore(t)

	want := model.UnixTime(time.Date(2020, 1, 2, 3, 4, 5, 0, time.UTC))

	media := testMedia("m1")
	media.CreatedAt = want

	created, err := s.CreateMedia(context.Background(), media)
	if err != nil {
		t.Fatalf("CreateMedia: %v", err)
	}
	if !created.CreatedAt.Time().Equal(want.Time()) {
		t.Errorf("CreatedAt = %v, want %v", created.CreatedAt.Time(), want.Time())
	}
}

func TestUpdateMedia(t *testing.T) {
	s := newStore(t)
	ctx := context.Background()

	created, err := s.CreateMedia(ctx, testMedia("m1"))
	if err != nil {
		t.Fatalf("CreateMedia: %v", err)
	}

	created.Name = "renamed"
	created.WidthMM = 100

	updated, err := s.UpdateMedia(ctx, created)
	if err != nil {
		t.Fatalf("UpdateMedia: %v", err)
	}
	if updated.Name != "renamed" || updated.WidthMM != 100 {
		t.Errorf("update did not take: %+v", updated)
	}

	got, err := s.GetMedia(ctx, "m1")
	if err != nil {
		t.Fatalf("GetMedia: %v", err)
	}
	if got.Name != "renamed" {
		t.Error("the update was not persisted")
	}
}

func TestDeleteMedia(t *testing.T) {
	s := newStore(t)
	ctx := context.Background()

	if _, err := s.CreateMedia(ctx, testMedia("m1")); err != nil {
		t.Fatalf("CreateMedia: %v", err)
	}
	if err := s.DeleteMedia(ctx, "m1"); err != nil {
		t.Fatalf("DeleteMedia: %v", err)
	}
	if _, err := s.GetMedia(ctx, "m1"); !errors.Is(err, store.ErrNotFound) {
		t.Errorf("GetMedia after delete = %v, want ErrNotFound", err)
	}
}

func TestMissingRowsReportNotFound(t *testing.T) {
	s := newStore(t)
	ctx := context.Background()

	tests := []struct {
		name string
		call func() error
	}{
		{"get media", func() error { _, err := s.GetMedia(ctx, "nope"); return err }},
		{"get label", func() error { _, err := s.GetLabel(ctx, "nope"); return err }},
		{"get printer", func() error { _, err := s.GetPrinter(ctx, "nope"); return err }},
		{"delete media", func() error { return s.DeleteMedia(ctx, "nope") }},
		{"delete label", func() error { return s.DeleteLabel(ctx, "nope") }},
		{"delete printer", func() error { return s.DeletePrinter(ctx, "nope") }},
		{"update media", func() error { _, err := s.UpdateMedia(ctx, testMedia("nope")); return err }},
		{"update label", func() error { _, err := s.UpdateLabel(ctx, testLabel("nope")); return err }},
		{"update printer", func() error { _, err := s.UpdatePrinter(ctx, testPrinter("nope")); return err }},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			if err := tt.call(); !errors.Is(err, store.ErrNotFound) {
				t.Errorf("got %v, want ErrNotFound", err)
			}
		})
	}
}

func TestStoreRejectsInvalidEntities(t *testing.T) {
	s := newStore(t)
	ctx := context.Background()

	badMedia := testMedia("m1")
	badMedia.Kind = "sprocket"

	badLabel := testLabel("l1")
	badLabel.WidthDots = 0

	badPrinter := testPrinter("p1")
	badPrinter.Transport = "no-scheme"

	tests := []struct {
		name string
		call func() error
	}{
		{"media", func() error { _, err := s.CreateMedia(ctx, badMedia); return err }},
		{"label", func() error { _, err := s.CreateLabel(ctx, badLabel); return err }},
		{"printer", func() error { _, err := s.CreatePrinter(ctx, badPrinter); return err }},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			if err := tt.call(); err == nil {
				t.Error("store accepted an invalid entity")
			}
		})
	}
}

func TestLabelObjectsRoundTrip(t *testing.T) {
	// The object list is a JSON document in one column, so this is where a
	// serialization mistake would surface.
	s := newStore(t)
	ctx := context.Background()

	label := testLabel("l1")
	label.Objects = append(label.Objects, model.Object{
		ID: "qr", Kind: model.KindQR, X: 300, Y: 10, W: 80, H: 80,
		Rotation: model.Rotate270,
		QR:       &model.QRProps{Data: "https://example.com", ECC: model.ECCHigh, ModuleDots: 4},
	})

	if _, err := s.CreateLabel(ctx, label); err != nil {
		t.Fatalf("CreateLabel: %v", err)
	}

	got, err := s.GetLabel(ctx, "l1")
	if err != nil {
		t.Fatalf("GetLabel: %v", err)
	}

	if len(got.Objects) != 2 {
		t.Fatalf("got %d objects, want 2", len(got.Objects))
	}
	if got.Objects[0].Text == nil || got.Objects[0].Text.Content != "Hello" {
		t.Errorf("text payload lost: %+v", got.Objects[0])
	}
	if got.Objects[1].QR == nil || got.Objects[1].QR.ECC != model.ECCHigh {
		t.Errorf("qr payload lost: %+v", got.Objects[1])
	}
	if got.Objects[1].Rotation != model.Rotate270 {
		t.Errorf("rotation = %v, want 270", got.Objects[1].Rotation)
	}
	if len(got.Params) != 1 || got.Params[0].Name != "sku" {
		t.Errorf("params lost: %+v", got.Params)
	}
}

func TestEmptyObjectListStaysEmpty(t *testing.T) {
	// A nil slice would serialize as JSON null and surprise the API's
	// consumers, which expect an array.
	s := newStore(t)
	ctx := context.Background()

	label := testLabel("l1")
	label.Objects = nil
	label.Params = nil

	if _, err := s.CreateLabel(ctx, label); err != nil {
		t.Fatalf("CreateLabel: %v", err)
	}

	got, err := s.GetLabel(ctx, "l1")
	if err != nil {
		t.Fatalf("GetLabel: %v", err)
	}
	if got.Objects == nil {
		t.Error("Objects came back nil, want an empty slice")
	}
	if got.Params == nil {
		t.Error("Params came back nil, want an empty slice")
	}
}

func TestListTemplatesFiltersOnTemplateFlag(t *testing.T) {
	s := newStore(t)
	ctx := context.Background()

	plain := testLabel("l1")

	template := testLabel("l2")
	template.IsTemplate = true

	for _, l := range []model.Label{plain, template} {
		if _, err := s.CreateLabel(ctx, l); err != nil {
			t.Fatalf("CreateLabel: %v", err)
		}
	}

	all, err := s.ListLabels(ctx)
	if err != nil {
		t.Fatalf("ListLabels: %v", err)
	}
	if len(all) != 2 {
		t.Errorf("ListLabels returned %d, want 2", len(all))
	}

	templates, err := s.ListTemplates(ctx)
	if err != nil {
		t.Fatalf("ListTemplates: %v", err)
	}
	if len(templates) != 1 || templates[0].ID != "l2" {
		t.Errorf("ListTemplates returned %v, want just l2", templates)
	}
}

func TestListIsEmptyNotNil(t *testing.T) {
	s := newStore(t)
	ctx := context.Background()

	media, err := s.ListMedia(ctx)
	if err != nil {
		t.Fatalf("ListMedia: %v", err)
	}
	if media == nil {
		t.Error("ListMedia returned nil on an empty table")
	}
}

func TestANewStoreHasTheDefaultSizes(t *testing.T) {
	s := newStore(t)

	media, err := s.ListMedia(context.Background())
	if err != nil {
		t.Fatalf("ListMedia: %v", err)
	}

	names := make([]string, 0, len(media))
	for _, m := range media {
		if err := m.Validate(); err != nil {
			t.Errorf("default size %q is invalid: %v", m.ID, err)
		}
		names = append(names, m.Name)
	}
	want := []string{"100x150mm", "30x20mm", "50x40mm", "80x60mm"}
	if !slices.Equal(names, want) {
		t.Errorf("default sizes = %v, want %v", names, want)
	}
}

func TestIterMediaStreamsEverything(t *testing.T) {
	s := newStore(t)
	ctx := context.Background()

	defaults, err := s.ListMedia(ctx)
	if err != nil {
		t.Fatalf("ListMedia: %v", err)
	}

	const count = 5
	for i := range count {
		m := testMedia(string(rune('a' + i)))
		if _, err := s.CreateMedia(ctx, m); err != nil {
			t.Fatalf("CreateMedia: %v", err)
		}
	}

	seen := 0
	for m, err := range s.IterMedia(ctx) {
		if err != nil {
			t.Fatalf("IterMedia: %v", err)
		}
		if m.ID == "" {
			t.Error("iterator produced an empty row")
		}
		seen++
	}
	if want := len(defaults) + count; seen != want {
		t.Errorf("iterated %d rows, want %d", seen, want)
	}
}

func TestIterStopsWhenTheCallerBreaks(t *testing.T) {
	s := newStore(t)
	ctx := context.Background()

	for i := range 5 {
		if _, err := s.CreateMedia(ctx, testMedia(string(rune('a'+i)))); err != nil {
			t.Fatalf("CreateMedia: %v", err)
		}
	}

	seen := 0
	for range s.IterMedia(ctx) {
		seen++
		break
	}
	if seen != 1 {
		t.Errorf("saw %d rows after breaking, want 1", seen)
	}
}

func TestPageLabelsWalksTheWholeSet(t *testing.T) {
	s := newStore(t)
	ctx := context.Background()

	const count = 7
	for i := range count {
		l := testLabel(string(rune('a' + i)))
		if _, err := s.CreateLabel(ctx, l); err != nil {
			t.Fatalf("CreateLabel: %v", err)
		}
	}

	seen := map[string]struct{}{}
	page := dbx.PageRequest{PageSize: 3}
	for pages := 0; ; pages++ {
		if pages > count {
			t.Fatal("pagination did not terminate")
		}

		rows, resp, err := s.PageLabels(ctx, page)
		if err != nil {
			t.Fatalf("PageLabels: %v", err)
		}
		for _, l := range rows {
			if _, dup := seen[l.ID]; dup {
				t.Fatalf("label %q appeared on two pages", l.ID)
			}
			seen[l.ID] = struct{}{}
		}
		if !resp.HasMore {
			break
		}
		page = dbx.PageRequest{PageSize: 3, After: resp.LastCursor}
	}

	if len(seen) != count {
		t.Errorf("paged through %d labels, want %d", len(seen), count)
	}
}

func TestPrinterRoundTrip(t *testing.T) {
	s := newStore(t)
	ctx := context.Background()

	if _, err := s.CreatePrinter(ctx, testPrinter("p1")); err != nil {
		t.Fatalf("CreatePrinter: %v", err)
	}

	got, err := s.GetPrinter(ctx, "p1")
	if err != nil {
		t.Fatalf("GetPrinter: %v", err)
	}
	if got.Transport != "null://" || got.Density != 8 || got.Speed != 4 {
		t.Errorf("printer did not round-trip: %+v", got)
	}
	// The loaded stock is what a mismatch is checked against, so losing it
	// would silently turn the check off rather than fail visibly.
	if got.MediaID != "m1" {
		t.Errorf("MediaID = %q, want the loaded stock to round-trip", got.MediaID)
	}
	if got.OffsetXMM != -2.5 {
		t.Errorf("OffsetXMM = %g, want -2.5", got.OffsetXMM)
	}

	printers, err := s.ListPrinters(ctx)
	if err != nil {
		t.Fatalf("ListPrinters: %v", err)
	}
	if len(printers) != 1 {
		t.Errorf("ListPrinters returned %d, want 1", len(printers))
	}
}

func TestDuplicateIDIsRejected(t *testing.T) {
	s := newStore(t)
	ctx := context.Background()

	if _, err := s.CreateMedia(ctx, testMedia("m1")); err != nil {
		t.Fatalf("CreateMedia: %v", err)
	}
	if _, err := s.CreateMedia(ctx, testMedia("m1")); err == nil {
		t.Error("a duplicate id was accepted")
	}
}

func TestMigrationsRunOnAFreshDatabase(t *testing.T) {
	// Opening twice must be idempotent: the second open finds the schema
	// already at the right version rather than trying to apply it again.
	dir := t.TempDir()
	dsn := dir + "/labels.db"

	for range 2 {
		s, err := sqlitestore.Create(dsn)
		if err != nil {
			t.Fatalf("Create: %v", err)
		}
		if _, err := s.ListMedia(context.Background()); err != nil {
			t.Errorf("ListMedia: %v", err)
		}
		if err := s.Close(); err != nil {
			t.Errorf("Close: %v", err)
		}
	}
}

func TestDataSurvivesReopening(t *testing.T) {
	dir := t.TempDir()
	dsn := dir + "/labels.db"
	ctx := context.Background()

	first, err := sqlitestore.Create(dsn)
	if err != nil {
		t.Fatalf("Create: %v", err)
	}
	if _, err := first.CreateLabel(ctx, testLabel("l1")); err != nil {
		t.Fatalf("CreateLabel: %v", err)
	}
	if err := first.Close(); err != nil {
		t.Fatalf("Close: %v", err)
	}

	second, err := sqlitestore.Create(dsn)
	if err != nil {
		t.Fatalf("reopen: %v", err)
	}
	defer second.Close()

	got, err := second.GetLabel(ctx, "l1")
	if err != nil {
		t.Fatalf("GetLabel after reopen: %v", err)
	}
	if len(got.Objects) != 1 {
		t.Errorf("objects did not survive reopening: %+v", got.Objects)
	}
}
