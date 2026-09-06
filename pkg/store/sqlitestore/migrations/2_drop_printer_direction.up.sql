-- DIRECTION is not the application's to choose.
--
-- It was stored as a printer setting described as "which end of the label
-- leaves the printer first". It is not: DIRECTION 1 rotates the image 180
-- degrees, and the renderer draws from the top-left, which is where DIRECTION 0
-- puts the origin. Anything other than 0 prints upside down, so there is no
-- setting to make.
ALTER TABLE printers DROP COLUMN direction;
