-- The label sizes a new installation starts with.
--
-- A label cannot be made without a size to make it on, and a fresh database
-- with none sent the first person to use it to settings before they could do
-- anything. These are the rolls in use here: die-cut, with a 3 mm gap.
--
-- Only into an empty table. A database that already has sizes has the ones its
-- owner chose, and one whose owner removed these did so on purpose; neither
-- should find them back after an upgrade.
INSERT INTO media (id, name, width_mm, height_mm, gap_mm, offset_mm, kind, created_at, updated_at)
SELECT id, name, width_mm, height_mm, 3, 0, 'gap',
       CAST(strftime('%s', 'now') AS INTEGER) * 1000,
       CAST(strftime('%s', 'now') AS INTEGER) * 1000
FROM (
    SELECT 'default-30x20'   AS id, '30x20mm'   AS name, 30  AS width_mm, 20  AS height_mm
    UNION ALL SELECT 'default-50x40',   '50x40mm',   50,  40
    UNION ALL SELECT 'default-80x60',   '80x60mm',   80,  60
    UNION ALL SELECT 'default-100x150', '100x150mm', 100, 150
)
WHERE NOT EXISTS (SELECT 1 FROM media);
