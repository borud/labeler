-- The stock currently loaded in the printer.
--
-- A printer holds one roll at a time, and a label sized for different stock
-- either jams, wastes a label, or prints off the edge. Recording what is loaded
-- is what lets the application say so before the job is sent rather than after.
--
-- Empty means unknown, which is the honest state for a printer nobody has told
-- us about, so the column has no foreign key: deleting a stock definition must
-- not delete the printer that happened to reference it.
ALTER TABLE printers ADD COLUMN media_id TEXT NOT NULL DEFAULT '';
