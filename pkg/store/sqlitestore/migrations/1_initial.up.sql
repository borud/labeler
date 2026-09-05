-- Media is the physical label stock. Dimensions are millimetres because that
-- is how stock is specified and bought; dots are derived per printer.
CREATE TABLE media (
    id         TEXT    PRIMARY KEY,
    name       TEXT    NOT NULL,
    width_mm   REAL    NOT NULL,
    height_mm  REAL    NOT NULL,
    gap_mm     REAL    NOT NULL DEFAULT 0,
    offset_mm  REAL    NOT NULL DEFAULT 0,
    kind       TEXT    NOT NULL,
    created_at INTEGER NOT NULL,
    updated_at INTEGER NOT NULL
);

-- Labels store their canvas in dots along with the DPI it was authored at, so
-- a label is self-describing and survives its media being edited or deleted.
--
-- Objects and params are JSON documents rather than joined rows: a label is
-- small, is always read and written whole, and nothing queries an individual
-- object.
CREATE TABLE labels (
    id          TEXT    PRIMARY KEY,
    name        TEXT    NOT NULL,
    media_id    TEXT    NOT NULL DEFAULT '',
    dpi         INTEGER NOT NULL,
    width_dots  INTEGER NOT NULL,
    height_dots INTEGER NOT NULL,
    objects     TEXT    NOT NULL DEFAULT '[]',
    is_template INTEGER NOT NULL DEFAULT 0,
    params      TEXT    NOT NULL DEFAULT '[]',
    created_at  INTEGER NOT NULL,
    updated_at  INTEGER NOT NULL
);

CREATE INDEX labels_is_template ON labels (is_template);

-- Printers are configured rather than discovered, so one can be set up on a
-- machine that is not currently attached to it. The transport is a URL.
CREATE TABLE printers (
    id         TEXT    PRIMARY KEY,
    name       TEXT    NOT NULL,
    transport  TEXT    NOT NULL,
    dpi        INTEGER NOT NULL,
    density    INTEGER NOT NULL DEFAULT 0,
    speed      INTEGER NOT NULL DEFAULT 0,
    direction  INTEGER NOT NULL DEFAULT 1,
    created_at INTEGER NOT NULL,
    updated_at INTEGER NOT NULL
);
