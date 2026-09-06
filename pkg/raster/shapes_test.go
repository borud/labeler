package raster_test

import (
	"strings"
	"testing"

	"github.com/borud/labeler/pkg/model"
	"github.com/borud/labeler/pkg/raster"
)

// render draws a bitmap as text, one character per dot, so that failures show
// the actual shape rather than a byte diff.
func render(b *raster.Bitmap) string {
	var sb strings.Builder
	for y := range b.Height {
		for x := range b.Width {
			if b.Get(x, y) {
				sb.WriteByte('#')
				continue
			}
			sb.WriteByte('.')
		}
		sb.WriteByte('\n')
	}
	return sb.String()
}

// parse turns the same text form back into a bitmap, so expectations can be
// written as pictures.
func parse(t *testing.T, art string) *raster.Bitmap {
	t.Helper()

	lines := strings.Split(strings.Trim(art, "\n"), "\n")
	b, err := raster.New(len(lines[0]), len(lines))
	if err != nil {
		t.Fatalf("parse: %v", err)
	}

	for y, line := range lines {
		if len(line) != b.Width {
			t.Fatalf("parse: line %d is %d wide, want %d", y, len(line), b.Width)
		}
		for x, c := range line {
			if c == '#' {
				b.Set(x, y, true)
			}
		}
	}
	return b
}

func assertPicture(t *testing.T, got *raster.Bitmap, want string) {
	t.Helper()

	if g, w := render(got), render(parse(t, want)); g != w {
		t.Errorf("bitmap mismatch\ngot:\n%swant:\n%s", g, w)
	}
}

func TestFillRect(t *testing.T) {
	b := mustNew(t, 6, 4)
	b.FillRoundRect(1, 1, 4, 2, 0, true)

	assertPicture(t, b, `
......
.####.
.####.
......
`)
}

func TestStrokeRect(t *testing.T) {
	b := mustNew(t, 8, 6)
	b.StrokeRoundRect(1, 1, 6, 4, 0, 1, true)

	assertPicture(t, b, `
........
.######.
.#....#.
.#....#.
.######.
........
`)
}

func TestStrokeRectThicknessGrowsInward(t *testing.T) {
	// A stroke must stay inside the bounding box the user positioned. If it
	// grew outward, nudging the thickness would move the shape.
	b := mustNew(t, 8, 8)
	b.StrokeRoundRect(1, 1, 6, 6, 0, 2, true)

	assertPicture(t, b, `
........
.######.
.######.
.##..##.
.##..##.
.######.
.######.
........
`)
}

func TestStrokeRectCollapsesToFill(t *testing.T) {
	// A stroke thicker than half the box has no interior left, so it must
	// become a solid fill rather than producing a hollow or inverted shape.
	b := mustNew(t, 4, 4)
	b.StrokeRoundRect(0, 0, 4, 4, 0, 5, true)

	assertPicture(t, b, `
####
####
####
####
`)
}

func TestRoundRectCutsCorners(t *testing.T) {
	b := mustNew(t, 8, 8)
	b.FillRoundRect(0, 0, 8, 8, 3, true)

	for _, c := range [][2]int{{0, 0}, {7, 0}, {0, 7}, {7, 7}} {
		if b.Get(c[0], c[1]) {
			t.Errorf("corner (%d, %d) is ink, want cut away", c[0], c[1])
		}
	}
	if !b.Get(4, 0) || !b.Get(0, 4) {
		t.Error("edge midpoints must remain ink")
	}
	if !b.Get(4, 4) {
		t.Error("centre must remain ink")
	}
}

func TestRoundRectRadiusIsClamped(t *testing.T) {
	// An absurd radius must degrade to the largest circle that fits, not
	// invert the shape or wrap around.
	b := mustNew(t, 8, 8)
	b.FillRoundRect(0, 0, 8, 8, 1000, true)

	if b.Get(0, 0) {
		t.Error("corner is ink at a clamped radius")
	}
	if !b.Get(4, 4) {
		t.Error("centre must remain ink at a clamped radius")
	}
}

func TestFillEllipse(t *testing.T) {
	b := mustNew(t, 8, 8)
	b.FillEllipse(0, 0, 8, 8, true)

	for _, c := range [][2]int{{0, 0}, {7, 0}, {0, 7}, {7, 7}} {
		if b.Get(c[0], c[1]) {
			t.Errorf("corner (%d, %d) is ink, want outside the ellipse", c[0], c[1])
		}
	}
	if !b.Get(4, 0) || !b.Get(0, 4) || !b.Get(4, 4) {
		t.Error("axis extremes and centre must be ink")
	}
}

func TestStrokeEllipseIsHollow(t *testing.T) {
	b := mustNew(t, 16, 16)
	b.StrokeEllipse(0, 0, 16, 16, 2, true)

	if b.Get(8, 8) {
		t.Error("centre is ink, want hollow")
	}
	if !b.Get(8, 0) {
		t.Error("top of the stroke is missing")
	}
}

func TestEllipseInNonSquareBox(t *testing.T) {
	b := mustNew(t, 20, 8)
	b.FillEllipse(0, 0, 20, 8, true)

	if !b.Get(10, 4) || !b.Get(1, 4) || !b.Get(18, 4) {
		t.Error("the wide axis is not filled")
	}
	if b.Get(0, 0) || b.Get(19, 7) {
		t.Error("corners must be outside the ellipse")
	}
}

func TestHorizontalLineHasExactThickness(t *testing.T) {
	// Thickness must not gain or lose a row to rounding: a 4 dot rule is 4
	// rows, not 3 or 5.
	for thickness := 1; thickness <= 6; thickness++ {
		b := mustNew(t, 10, 12)
		b.Line(0, 4, 10, 4, thickness, true)

		rows := 0
		for y := range b.Height {
			if b.Get(5, y) {
				rows++
			}
		}
		if rows != thickness {
			t.Errorf("thickness %d produced %d rows", thickness, rows)
		}
	}
}

func TestDiagonalLine(t *testing.T) {
	b := mustNew(t, 6, 6)
	b.Line(0, 0, 5, 5, 1, true)

	for i := range 6 {
		if !b.Get(i, i) {
			t.Errorf("diagonal missing at (%d, %d)", i, i)
		}
	}
	if b.Get(0, 5) || b.Get(5, 0) {
		t.Error("diagonal leaked into the opposite corners")
	}
}

func TestLineWithZeroThicknessDrawsNothing(t *testing.T) {
	b := mustNew(t, 8, 8)
	b.Line(0, 0, 7, 7, 0, true)

	for _, v := range b.Bits {
		if v != 0 {
			t.Fatal("a zero thickness line drew something")
		}
	}
}

func TestLineInBoxFillsThinBox(t *testing.T) {
	// A 10x2 box with a 2 dot rule is a horizontal line. Drawing it corner to
	// corner would slope it by two dots across its length.
	b := mustNew(t, 10, 4)
	b.LineInBox(0, 1, 10, 2, 2, model.LineTopLeftToBottomRight, true)

	assertPicture(t, b, `
..........
##########
##########
..........
`)
}

func TestLineInBoxDirections(t *testing.T) {
	down := mustNew(t, 8, 8)
	down.LineInBox(0, 0, 8, 8, 1, model.LineTopLeftToBottomRight, true)
	if !down.Get(0, 0) || !down.Get(7, 7) {
		t.Error("tl-br line does not span its box")
	}

	up := mustNew(t, 8, 8)
	up.LineInBox(0, 0, 8, 8, 1, model.LineBottomLeftToTopRight, true)
	if !up.Get(0, 7) || !up.Get(7, 0) {
		t.Error("bl-tr line does not span its box")
	}
}

func TestRotate0ReturnsSameBitmap(t *testing.T) {
	b := mustNew(t, 4, 2)

	got, err := b.Rotated(model.Rotate0)
	if err != nil {
		t.Fatalf("Rotated: %v", err)
	}
	if got != b {
		t.Error("Rotate0 should return the original bitmap")
	}
}

func TestRotate90(t *testing.T) {
	// An L shape has no symmetry, so a wrong rotation cannot pass by accident.
	b := parse(t, `
#...
#...
###.
`)

	got, err := b.Rotated(model.Rotate90)
	if err != nil {
		t.Fatalf("Rotated: %v", err)
	}
	if got.Width != 3 || got.Height != 4 {
		t.Fatalf("size = %dx%d, want 3x4", got.Width, got.Height)
	}

	assertPicture(t, got, `
###
#..
#..
...
`)
}

func TestRotate180(t *testing.T) {
	b := parse(t, `
#...
#...
###.
`)

	got, err := b.Rotated(model.Rotate180)
	if err != nil {
		t.Fatalf("Rotated: %v", err)
	}

	assertPicture(t, got, `
.###
...#
...#
`)
}

func TestRotate270(t *testing.T) {
	b := parse(t, `
#...
#...
###.
`)

	got, err := b.Rotated(model.Rotate270)
	if err != nil {
		t.Fatalf("Rotated: %v", err)
	}

	assertPicture(t, got, `
...
..#
..#
###
`)
}

func TestRotateFourTimesIsIdentity(t *testing.T) {
	orig := parse(t, `
#..#
.##.
#...
`)

	got := orig
	for range 4 {
		var err error
		if got, err = got.Rotated(model.Rotate90); err != nil {
			t.Fatalf("Rotated: %v", err)
		}
	}

	assertPicture(t, got, render(orig))
}

func TestShapesClipAtBitmapEdges(t *testing.T) {
	b := mustNew(t, 8, 8)

	b.FillRoundRect(-4, -4, 6, 6, 2, true)
	b.FillEllipse(6, 6, 8, 8, true)
	b.Line(-10, 4, 20, 4, 3, true)

	// Nothing above should have panicked or written outside the buffer.
	if len(b.Bits) != b.Stride*b.Height {
		t.Fatal("drawing outside the bitmap resized the buffer")
	}
}

func TestZeroSizedShapesDrawNothing(t *testing.T) {
	b := mustNew(t, 8, 8)

	b.FillRoundRect(0, 0, 0, 5, 0, true)
	b.FillRoundRect(0, 0, 5, 0, 0, true)
	b.StrokeRoundRect(0, 0, 0, 0, 0, 1, true)
	b.FillEllipse(0, 0, 0, 5, true)
	b.StrokeEllipse(0, 0, 5, 0, 1, true)
	b.LineInBox(0, 0, 0, 5, 1, model.LineTopLeftToBottomRight, true)

	for _, v := range b.Bits {
		if v != 0 {
			t.Fatal("a zero sized shape drew something")
		}
	}
}
