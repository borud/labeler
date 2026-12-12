package raster

import (
	"fmt"
	"image"
	"math"

	"github.com/borud/labeler/pkg/model"
)

// DefaultCell is the halftone screen pitch, in dots, when none is given. At 8
// dots per millimetre it is a 0.75 mm screen: coarse enough that each dot holds
// its shape on a thermal head, fine enough to read as a picture at arm's
// length.
const DefaultCell = 6

// tone is a greyscale image as brightness from 0 (black) to 1 (white), which is
// what every reduction here works in.
type tone struct {
	w, h int
	v    []float64
}

func (t tone) at(x, y int) float64 { return t.v[y*t.w+x] }

// adjustTone converts the scaled image to brightness values and applies the
// label's brightness, contrast and gamma, in that order.
func adjustTone(src *image.RGBA, props model.ImageProps) tone {
	b := src.Bounds()
	t := tone{w: b.Dx(), h: b.Dy(), v: make([]float64, b.Dx()*b.Dy())}

	brightness := float64(clampInt(props.Brightness, -100, 100)) / 200
	contrast := 1 + float64(clampInt(props.Contrast, -100, 100))/100
	gamma := props.Gamma
	if gamma <= 0 {
		gamma = 1
	}
	gamma = math.Min(math.Max(gamma, 0.1), 10)

	for y := range t.h {
		for x := range t.w {
			r, g, bl, _ := src.At(b.Min.X+x, b.Min.Y+y).RGBA()
			// Rec. 601 luma, the weighting image/color uses for grey.
			v := (0.299*float64(r) + 0.587*float64(g) + 0.114*float64(bl)) / 0xffff

			v += brightness
			v = (v-0.5)*contrast + 0.5
			v = math.Pow(clamp01(v), 1/gamma)

			t.v[y*t.w+x] = v
		}
	}
	return t
}

// reduce turns tone into dots with the label's chosen method.
func reduce(t tone, props model.ImageProps) (*Bitmap, error) {
	threshold := props.Threshold
	if threshold == 0 {
		threshold = DefaultImageThreshold
	}
	cut := float64(threshold) / 255

	switch props.Dither {
	// No mode has always meant a threshold, and labels saved that way must
	// keep printing as they did.
	case model.DitherThreshold, "":
		return thresholded(t, cut)
	case model.DitherFloydSteinberg:
		return diffused(t, cut, floydSteinberg)
	case model.DitherAtkinson:
		return diffused(t, cut, atkinson)
	case model.DitherStucki:
		return diffused(t, cut, stucki)
	case model.DitherBayer4:
		return ordered(t, bayer(4))
	case model.DitherBayer8:
		return ordered(t, bayer(8))
	case model.DitherHalftone:
		cell := props.Cell
		if cell <= 0 {
			cell = DefaultCell
		}
		return halftoned(t, clampInt(cell, 2, 32))
	default:
		return nil, fmt.Errorf("unknown dither mode %q", props.Dither)
	}
}

func thresholded(t tone, cut float64) (*Bitmap, error) {
	out, err := New(t.w, t.h)
	if err != nil {
		return nil, err
	}
	for y := range t.h {
		for x := range t.w {
			if t.at(x, y) < cut {
				out.Set(x, y, true)
			}
		}
	}
	return out, nil
}

// kernel is an error diffusion matrix: where the error goes, relative to the
// dot just decided, and what fraction of it each neighbour receives.
type kernel []struct {
	dx, dy int
	weight float64
}

var floydSteinberg = kernel{
	{1, 0, 7.0 / 16},
	{-1, 1, 3.0 / 16}, {0, 1, 5.0 / 16}, {1, 1, 1.0 / 16},
}

// atkinson's weights sum to 3/4: a quarter of the error is dropped on purpose.
var atkinson = kernel{
	{1, 0, 1.0 / 8}, {2, 0, 1.0 / 8},
	{-1, 1, 1.0 / 8}, {0, 1, 1.0 / 8}, {1, 1, 1.0 / 8},
	{0, 2, 1.0 / 8},
}

var stucki = kernel{
	{1, 0, 8.0 / 42}, {2, 0, 4.0 / 42},
	{-2, 1, 2.0 / 42}, {-1, 1, 4.0 / 42}, {0, 1, 8.0 / 42}, {1, 1, 4.0 / 42}, {2, 1, 2.0 / 42},
	{-2, 2, 1.0 / 42}, {-1, 2, 2.0 / 42}, {0, 2, 4.0 / 42}, {1, 2, 2.0 / 42}, {2, 2, 1.0 / 42},
}

// diffused applies error diffusion, scanning serpentine: every other row runs
// right to left with the kernel mirrored. Scanning one way only drags the
// error the same direction on every row, which shows as diagonal drift.
func diffused(t tone, cut float64, k kernel) (*Bitmap, error) {
	out, err := New(t.w, t.h)
	if err != nil {
		return nil, err
	}

	work := make([]float64, len(t.v))
	copy(work, t.v)

	for y := range t.h {
		reverse := y%2 == 1
		for i := range t.w {
			x := i
			if reverse {
				x = t.w - 1 - i
			}

			old := work[y*t.w+x]
			value := 1.0
			if old < cut {
				value = 0
				out.Set(x, y, true)
			}
			spread := old - value

			for _, n := range k {
				dx := n.dx
				if reverse {
					dx = -dx
				}
				nx, ny := x+dx, y+n.dy
				if nx < 0 || nx >= t.w || ny >= t.h {
					continue
				}
				work[ny*t.w+nx] += spread * n.weight
			}
		}
	}
	return out, nil
}

// bayer returns the n-by-n Bayer threshold matrix, n a power of two, scaled so
// its values sit at the centres of n*n equal steps between 0 and 1.
func bayer(n int) [][]float64 {
	m := [][]int{{0}}
	for size := 1; size < n; size *= 2 {
		next := make([][]int, size*2)
		for y := range next {
			next[y] = make([]int, size*2)
		}
		for y := range size {
			for x := range size {
				v := m[y][x] * 4
				next[y][x] = v
				next[y][x+size] = v + 2
				next[y+size][x] = v + 3
				next[y+size][x+size] = v + 1
			}
		}
		m = next
	}

	out := make([][]float64, n)
	for y := range n {
		out[y] = make([]float64, n)
		for x := range n {
			out[y][x] = (float64(m[y][x]) + 0.5) / float64(n*n)
		}
	}
	return out
}

func ordered(t tone, matrix [][]float64) (*Bitmap, error) {
	out, err := New(t.w, t.h)
	if err != nil {
		return nil, err
	}
	n := len(matrix)
	for y := range t.h {
		for x := range t.w {
			if t.at(x, y) < matrix[y%n][x%n] {
				out.Set(x, y, true)
			}
		}
	}
	return out, nil
}

// halftoned draws round dots on a screen turned 45 degrees, cell dots apart.
//
// Each dot's position in its cell is scored by a spot function that is highest
// at the cell's centre; a dot is inked when the image there is darker than the
// score says it needs to be. Dark areas therefore grow each round dot outward
// from the centre until neighbours touch, which is how a printed halftone
// works. The 45 degree screen is the least visible to the eye.
func halftoned(t tone, cell int) (*Bitmap, error) {
	out, err := New(t.w, t.h)
	if err != nil {
		return nil, err
	}

	pitch := float64(cell)
	for y := range t.h {
		for x := range t.w {
			px, py := float64(x)+0.5, float64(y)+0.5
			u := (px + py) / (math.Sqrt2 * pitch)
			v := (px - py) / (math.Sqrt2 * pitch)

			spot := (math.Cos(2*math.Pi*u)+math.Cos(2*math.Pi*v))/4 + 0.5
			darkness := 1 - t.at(x, y)
			if darkness > 1-spot {
				out.Set(x, y, true)
			}
		}
	}
	return out, nil
}

func clamp01(v float64) float64 { return math.Min(math.Max(v, 0), 1) }

func clampInt(v, low, high int) int { return min(max(v, low), high) }
