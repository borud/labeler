-- How far to move the print across the label, in millimetres. Positive moves
-- it right as the label comes out of the printer.
--
-- Where the stock sits under the head depends on the printer's guides and on
-- the roll, so artwork that is centred in the file can land a few millimetres
-- to one side on paper. This is a correction for that particular printer, not
-- part of any label.
ALTER TABLE printers ADD COLUMN offset_x_mm REAL NOT NULL DEFAULT 0;
