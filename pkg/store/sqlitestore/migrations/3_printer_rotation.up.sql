-- Which edge of the label leaves the printer first.
--
-- TSPL's DIRECTION 1 turns the artwork 180 degrees on the media, which also
-- swaps the leading edge. Neither setting is more correct than the other: it
-- depends on how the printer is set up and how labels are read as they come
-- off it, so it is the user's choice.
ALTER TABLE printers ADD COLUMN rotate_180 INTEGER NOT NULL DEFAULT 0;
