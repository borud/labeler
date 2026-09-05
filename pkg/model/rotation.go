package model

import (
	"fmt"
	"strconv"
)

// Rotation is an object's rotation in degrees clockwise. The printer supports
// only the four right angles — TSPL's rotation parameter takes 0, 90, 180 or
// 270 and nothing else — so the designer must never produce anything else.
type Rotation int

// The only rotations a TSPL printer can render.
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

// Valid reports whether r is one of the four supported right angles.
func (r Rotation) Valid() bool {
	switch r {
	case Rotate0, Rotate90, Rotate180, Rotate270:
		return true
	}
	return false
}

// Validate returns an error describing why r is not a usable rotation.
func (r Rotation) Validate() error {
	if !r.Valid() {
		return fmt.Errorf("rotation must be 0, 90, 180 or 270, got %d", int(r))
	}
	return nil
}

// Swaps reports whether the rotation exchanges the width and height of a
// bounding box.
func (r Rotation) Swaps() bool {
	return r == Rotate90 || r == Rotate270
}
