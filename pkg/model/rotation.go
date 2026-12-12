package model

import (
	"fmt"
	"strconv"
)

// Rotation is an object's rotation in whole degrees clockwise, from 0 to 359.
//
// Any angle is allowed because the label is printed as a bitmap: the object is
// drawn upright, turned dot by dot, and the result is what the printer gets.
// TSPL's own rotation parameter, which takes only right angles, is never used.
// The right angles are still special in one way — they turn the dot grid onto
// itself, so they lose nothing — and the renderer treats them exactly.
type Rotation int

// The right angles, which rotate without resampling.
const (
	Rotate0   Rotation = 0
	Rotate90  Rotation = 90
	Rotate180 Rotation = 180
	Rotate270 Rotation = 270
)

// String implements fmt.Stringer.
func (r Rotation) String() string {
	return strconv.Itoa(int(r)) + " degrees"
}

// Valid reports whether r is a whole number of degrees in [0, 360).
func (r Rotation) Valid() bool {
	return r >= 0 && r < 360
}

// Validate returns an error describing why r is not a usable rotation.
func (r Rotation) Validate() error {
	if !r.Valid() {
		return fmt.Errorf("rotation must be 0 to 359 degrees, got %d", int(r))
	}
	return nil
}

// Right reports whether r is one of the four right angles.
func (r Rotation) Right() bool {
	return r%90 == 0
}

// Swaps reports whether the rotation exchanges the width and height of a
// bounding box.
func (r Rotation) Swaps() bool {
	return r == Rotate90 || r == Rotate270
}
