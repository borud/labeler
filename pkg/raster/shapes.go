package raster

import (
	"math"

	"github.com/borud/labeler/pkg/model"
)

// Shape primitives draw in bitmap coordinates and clip at the edges. They test
// the centre of each dot against the shape's true geometry rather than stepping
// along an integer path, which keeps corners and thin strokes consistent
// between fill and stroke and avoids the seams a scanline rasterizer leaves at
// the joins of a rounded rectangle.
//
// Nothing is antialiased. A thermal dot is burned or it is not, so a shape
// resolves to hard edges here rather than promising the user detail the printer
// cannot deliver.

// FillRoundRect fills a rectangle, optionally with rounded corners. A radius of
// zero is a plain rectangle.
func (b *Bitmap) FillRoundRect(x, y, w, h, radius int, ink bool) {
	if w <= 0 || h <= 0 {
		return
	}

	fx, fy, fw, fh := float64(x), float64(y), float64(w), float64(h)
	r := clampRadius(float64(radius), fw, fh)

	b.eachDotIn(x, y, w, h, func(px, py float64) bool {
		return insideRoundRect(px, py, fx, fy, fw, fh, r)
	}, ink)
}

// StrokeRoundRect draws the outline of a rectangle. The stroke is drawn inside
// the bounding box, so a shape never grows beyond the area the user positioned
// it in.
func (b *Bitmap) StrokeRoundRect(x, y, w, h, radius, thickness int, ink bool) {
	if w <= 0 || h <= 0 || thickness <= 0 {
		return
	}
	if thickness*2 >= w || thickness*2 >= h {
		b.FillRoundRect(x, y, w, h, radius, ink)
		return
	}

	fx, fy, fw, fh := float64(x), float64(y), float64(w), float64(h)
	t := float64(thickness)
	outer := clampRadius(float64(radius), fw, fh)
	inner := math.Max(0, outer-t)

	b.eachDotIn(x, y, w, h, func(px, py float64) bool {
		return insideRoundRect(px, py, fx, fy, fw, fh, outer) &&
			!insideRoundRect(px, py, fx+t, fy+t, fw-2*t, fh-2*t, inner)
	}, ink)
}

// FillEllipse fills the ellipse inscribed in the bounding box.
func (b *Bitmap) FillEllipse(x, y, w, h int, ink bool) {
	if w <= 0 || h <= 0 {
		return
	}

	cx, cy := float64(x)+float64(w)/2, float64(y)+float64(h)/2
	rx, ry := float64(w)/2, float64(h)/2

	b.eachDotIn(x, y, w, h, func(px, py float64) bool {
		return insideEllipse(px, py, cx, cy, rx, ry)
	}, ink)
}

// StrokeEllipse draws the outline of the ellipse inscribed in the bounding box,
// with the stroke drawn inside the box.
func (b *Bitmap) StrokeEllipse(x, y, w, h, thickness int, ink bool) {
	if w <= 0 || h <= 0 || thickness <= 0 {
		return
	}
	if thickness*2 >= w || thickness*2 >= h {
		b.FillEllipse(x, y, w, h, ink)
		return
	}

	cx, cy := float64(x)+float64(w)/2, float64(y)+float64(h)/2
	rx, ry := float64(w)/2, float64(h)/2
	t := float64(thickness)

	b.eachDotIn(x, y, w, h, func(px, py float64) bool {
		return insideEllipse(px, py, cx, cy, rx, ry) &&
			!insideEllipse(px, py, cx, cy, rx-t, ry-t)
	}, ink)
}

// Line draws a straight line of the given thickness between two dots, ends
// included, with square caps.
//
// The endpoints name dots rather than the grid lines between them, so a line
// from (0,0) to (5,5) covers both of those dots.
//
// The band across the line is half open: a dot is ink when its centre lies in
// [-t/2, +t/2) of the line. A closed interval would count both edges whenever
// they landed exactly on dot centres, so odd thicknesses came out one dot too
// wide — a 1 dot rule printed 2 dots thick, and a 3 dot rule printed 4.
func (b *Bitmap) Line(x1, y1, x2, y2, thickness int, ink bool) {
	if thickness <= 0 {
		return
	}

	// Dot (x, y) occupies the unit square whose centre is at (x+0.5, y+0.5).
	fx1, fy1 := float64(x1)+0.5, float64(y1)+0.5
	fx2, fy2 := float64(x2)+0.5, float64(y2)+0.5
	half := float64(thickness) / 2

	length := math.Hypot(fx2-fx1, fy2-fy1)
	if length == 0 {
		b.FillRoundRect(x1-(thickness-1)/2, y1-(thickness-1)/2, thickness, thickness, 0, ink)
		return
	}

	// Unit vectors along the line and across it.
	ux, uy := (fx2-fx1)/length, (fy2-fy1)/length
	nx, ny := -uy, ux

	minX, maxX := minMax(x1, x2)
	minY, maxY := minMax(y1, y2)
	pad := thickness/2 + 1

	b.eachDotIn(minX-pad, minY-pad, maxX-minX+1+2*pad, maxY-minY+1+2*pad, func(px, py float64) bool {
		rx, ry := px-fx1, py-fy1

		along := rx*ux + ry*uy
		if along < 0 || along > length {
			return false
		}

		across := rx*nx + ry*ny
		return across >= -half && across < half
	}, ink)
}

// LineInBox draws a line spanning a bounding box.
//
// When the box is no thicker than the line itself in one axis the line is
// axis-aligned and fills the box. Drawing that case as a corner-to-corner
// diagonal would put a visible slope on what the user asked to be a straight
// rule — a 200 x 4 box would drop four dots across its length.
func (b *Bitmap) LineInBox(x, y, w, h, thickness int, dir model.LineDirection, ink bool) {
	if w <= 0 || h <= 0 || thickness <= 0 {
		return
	}
	if h <= thickness || w <= thickness {
		b.FillRoundRect(x, y, w, h, 0, ink)
		return
	}

	if dir == model.LineBottomLeftToTopRight {
		b.Line(x, y+h-1, x+w-1, y, thickness, ink)
		return
	}
	b.Line(x, y, x+w-1, y+h-1, thickness, ink)
}

// Rotated returns a copy of the bitmap rotated clockwise. The result has its
// width and height swapped for 90 and 270 degrees, and for any other angle is
// the bounding box of the turned rectangle.
//
// Rotation happens after an object is drawn into its own bitmap, so an object's
// declared width and height are always in its own coordinate space. A 100 x 30
// text box rotated 90 degrees occupies 30 x 100 on the label.
func (b *Bitmap) Rotated(r model.Rotation) (*Bitmap, error) {
	out, _, err := b.rotated(r)
	return out, err
}

// rotated is Rotated, and also returns the footprint of the turned rectangle
// for angles that are not right angles: the dots of the result that came from
// inside the source. The rest of the bounding box is corners the object does
// not cover, which an opaque object must not paint over. For right angles the
// whole result is covered and the footprint is nil.
func (b *Bitmap) rotated(r model.Rotation) (*Bitmap, *Bitmap, error) {
	if r == model.Rotate0 {
		return b, nil, nil
	}
	if !r.Right() {
		return b.rotatedFree(r)
	}

	w, h := b.Width, b.Height
	if r.Swaps() {
		w, h = h, w
	}

	out, err := New(w, h)
	if err != nil {
		return nil, nil, err
	}

	for sy := range b.Height {
		for sx := range b.Width {
			if !b.Get(sx, sy) {
				continue
			}
			switch r {
			case model.Rotate90:
				out.Set(b.Height-1-sy, sx, true)
			case model.Rotate180:
				out.Set(b.Width-1-sx, b.Height-1-sy, true)
			case model.Rotate270:
				out.Set(sy, b.Width-1-sx, true)
			default:
				panic("unexpected rotation: " + r.String())
			}
		}
	}
	return out, nil, nil
}

// rotatedFree turns the bitmap by an angle that does not map the dot grid onto
// itself. Each dot of the result looks up the source dot its centre falls in,
// turned back: nearest neighbour, because the printer has no grey and a
// smoothed rotation would only be thresholded back into the same dots with
// ragged edges.
func (b *Bitmap) rotatedFree(r model.Rotation) (*Bitmap, *Bitmap, error) {
	sin, cos := math.Sincos(float64(r) * math.Pi / 180)
	w, h := float64(b.Width), float64(b.Height)

	outW := int(math.Ceil(math.Abs(w*cos) + math.Abs(h*sin) - 1e-9))
	outH := int(math.Ceil(math.Abs(w*sin) + math.Abs(h*cos) - 1e-9))

	out, err := New(outW, outH)
	if err != nil {
		return nil, nil, err
	}
	footprint, err := New(outW, outH)
	if err != nil {
		return nil, nil, err
	}

	ox, oy := float64(outW)/2, float64(outH)/2
	for y := range outH {
		for x := range outW {
			dx, dy := float64(x)+0.5-ox, float64(y)+0.5-oy
			sx := int(math.Floor(dx*cos + dy*sin + w/2))
			sy := int(math.Floor(-dx*sin + dy*cos + h/2))
			if sx < 0 || sy < 0 || sx >= b.Width || sy >= b.Height {
				continue
			}

			footprint.Set(x, y, true)
			if b.Get(sx, sy) {
				out.Set(x, y, true)
			}
		}
	}
	return out, footprint, nil
}

// eachDotIn applies inside to the centre of every dot in a rectangle, clipped
// to the bitmap, and sets the ones it accepts.
func (b *Bitmap) eachDotIn(x, y, w, h int, inside func(px, py float64) bool, ink bool) {
	x0, y0 := max(x, 0), max(y, 0)
	x1, y1 := min(x+w, b.Width), min(y+h, b.Height)

	for py := y0; py < y1; py++ {
		for px := x0; px < x1; px++ {
			if inside(float64(px)+0.5, float64(py)+0.5) {
				b.Set(px, py, ink)
			}
		}
	}
}

// insideRoundRect reports whether a point lies within a rectangle with rounded
// corners, using the standard corner-clamp distance test.
func insideRoundRect(px, py, x, y, w, h, r float64) bool {
	if w <= 0 || h <= 0 {
		return false
	}
	if px < x || py < y || px >= x+w || py >= y+h {
		return false
	}
	if r <= 0 {
		return true
	}

	cx := math.Min(math.Max(px, x+r), x+w-r)
	cy := math.Min(math.Max(py, y+r), y+h-r)
	dx, dy := px-cx, py-cy
	return dx*dx+dy*dy <= r*r
}

// insideEllipse reports whether a point lies within an ellipse.
func insideEllipse(px, py, cx, cy, rx, ry float64) bool {
	if rx <= 0 || ry <= 0 {
		return false
	}

	dx, dy := (px-cx)/rx, (py-cy)/ry
	return dx*dx+dy*dy <= 1
}

// clampRadius keeps a corner radius within half the smaller side, so that
// opposite corners cannot overlap and invert the shape.
func clampRadius(r, w, h float64) float64 {
	return math.Min(math.Max(r, 0), math.Min(w, h)/2)
}

func minMax(a, b int) (int, int) {
	if a > b {
		return b, a
	}
	return a, b
}
