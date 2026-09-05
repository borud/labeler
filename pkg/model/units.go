// Package model contains the core types shared across the project: the label
// document, the objects it contains, and the media and printers it targets.
//
// Two units appear, and which one a field uses is deliberate:
//
//   - Millimetres describe physical stock. Label media is bought and specified
//     in mm, so Media stores mm and that is what the user interface shows.
//   - Dots describe everything inside a label. Object coordinates land on the
//     printer's dot grid, and keeping them integral there avoids accumulating
//     rounding error as objects are moved, aligned and snapped.
//
// The origin is the top left corner with y growing downward, matching TSPL (and
// ZPL), so no coordinate transform is needed when emitting.
package model

// DefaultDPI is the resolution of the printers we target.
const DefaultDPI = 203

// DotsPerMMAt returns the dots per millimetre the printer firmware uses at a
// given resolution.
//
// These are the firmware's own numbers rather than dpi/25.4. At 203 dpi the
// arithmetic value is 7.992, but the firmware uses 8: a 50 mm label measures
// exactly 400 dots on an XP-420B, not 399. See plan/research.md.
func DotsPerMMAt(dpi int) float64 {
	switch dpi {
	case 203:
		return 8
	case 300:
		return 11.8
	}
	return float64(dpi) / 25.4
}

// MMToDotsAt converts millimetres to dots, truncating toward zero the way the
// printer firmware does: the manual is explicit that 2 mm at 300 dpi is 23.6
// dots and becomes 23.
func MMToDotsAt(mm float64, dpi int) int {
	return int(mm * DotsPerMMAt(dpi))
}

// DotsToMMAt converts dots back to millimetres for display.
func DotsToMMAt(dots int, dpi int) float64 {
	return float64(dots) / DotsPerMMAt(dpi)
}

// PointsToDotsAt converts typographic points to dots. One point is 1/72 inch.
func PointsToDotsAt(pt float64, dpi int) int {
	return int(pt * float64(dpi) / 72)
}
