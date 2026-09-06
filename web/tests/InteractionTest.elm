module InteractionTest exposing (suite)

{-| Tests for the editing interactions.

Hit-testing and dragging are done in Elm rather than left to the browser, which
is what makes them testable at all. These are the parts a user notices
immediately when they are wrong: an object that will not select, one that jumps
when grabbed, or a resize that turns it inside out.

-}

import Dict
import Expect
import Model exposing (Drag, DragMode(..), Handle(..))
import Test exposing (Test, describe, test)
import Types exposing (Object, Props(..), Rotation(..))


{-| An object at (10, 20) measuring 100 x 50.
-}
box : String -> Int -> Int -> Int -> Int -> Object
box id x y w h =
    { id = id
    , name = ""
    , x = x
    , y = y
    , w = w
    , h = h
    , rotation = Rotate0
    , locked = False
    , hidden = False
    , props = Rect { fill = False, thickness = 1, radius = 0 }
    }


suite : Test
suite =
    describe "editor interactions"
        [ hitTesting
        , bounds
        , handles
        , moving
        , resizing
        , renderedSizes
        ]


hitTesting : Test
hitTesting =
    describe "hit testing"
        [ test "finds an object under the pointer" <|
            \_ ->
                Model.hitTest Dict.empty [ box "a" 10 20 100 50 ] 50 30
                    |> Maybe.map .id
                    |> Expect.equal (Just "a")
        , test "misses outside the object" <|
            \_ ->
                Model.hitTest Dict.empty [ box "a" 10 20 100 50 ] 5 5
                    |> Expect.equal Nothing
        , test "includes the top and left edges but not the bottom and right" <|
            \_ ->
                let
                    objects =
                        [ box "a" 10 20 100 50 ]

                    at x y =
                        Model.hitTest Dict.empty objects x y /= Nothing
                in
                Expect.equal
                    { topLeft = at 10 20
                    , insideBottomRight = at 109 69
                    , pastRight = at 110 20
                    , pastBottom = at 10 70
                    }
                    { topLeft = True
                    , insideBottomRight = True
                    , pastRight = False
                    , pastBottom = False
                    }
        , test "picks the topmost of two overlapping objects" <|
            \_ ->
                -- Later objects paint over earlier ones, so the last match is
                -- the one the user can actually see.
                Model.hitTest Dict.empty [ box "under" 0 0 100 100, box "over" 0 0 100 100 ] 50 50
                    |> Maybe.map .id
                    |> Expect.equal (Just "over")
        , test "ignores hidden objects" <|
            \_ ->
                let
                    hidden =
                        box "a" 0 0 100 100
                in
                Model.hitTest Dict.empty [ { hidden | hidden = True } ] 50 50
                    |> Expect.equal Nothing
        , test "ignores locked objects" <|
            \_ ->
                let
                    locked =
                        box "a" 0 0 100 100
                in
                Model.hitTest Dict.empty [ { locked | locked = True } ] 50 50
                    |> Expect.equal Nothing
        , test "sees through a hidden object to the one beneath" <|
            \_ ->
                let
                    hidden =
                        box "over" 0 0 100 100
                in
                Model.hitTest Dict.empty [ box "under" 0 0 100 100, { hidden | hidden = True } ] 50 50
                    |> Maybe.map .id
                    |> Expect.equal (Just "under")
        ]


bounds : Test
bounds =
    describe "bounds"
        [ test "an unrotated object occupies its own width and height" <|
            \_ ->
                Model.boundsOf Dict.empty (box "a" 10 20 100 50)
                    |> Expect.equal { x = 10, y = 20, w = 100, h = 50 }
        , test "a quarter turn swaps width and height" <|
            \_ ->
                -- An object's size is in its own coordinate space, and the
                -- renderer rotates it afterwards. If the outline did not swap
                -- too it would sit beside the ink rather than over it.
                let
                    turned =
                        box "a" 10 20 100 50
                in
                Model.boundsOf Dict.empty { turned | rotation = Rotate90 }
                    |> Expect.equal { x = 10, y = 20, w = 50, h = 100 }
        , test "a half turn leaves the footprint alone" <|
            \_ ->
                let
                    turned =
                        box "a" 10 20 100 50
                in
                Model.boundsOf Dict.empty { turned | rotation = Rotate180 }
                    |> Expect.equal { x = 10, y = 20, w = 100, h = 50 }
        , test "hit testing follows the rotated footprint" <|
            \_ ->
                let
                    turned =
                        box "a" 0 0 100 20

                    rotated =
                        { turned | rotation = Rotate90 }
                in
                -- 100 x 20 turned a quarter is 20 x 100: tall, not wide.
                Expect.equal
                    ( Model.hitTest Dict.empty [ rotated ] 10 90 /= Nothing
                    , Model.hitTest Dict.empty [ rotated ] 90 10 /= Nothing
                    )
                    ( True, False )
        ]


handles : Test
handles =
    describe "resize handles"
        [ test "sits on each corner" <|
            \_ ->
                Model.handlePositions Dict.empty (box "a" 10 20 100 50)
                    |> Expect.equal
                        [ ( NorthWest, 10, 20 )
                        , ( NorthEast, 110, 20 )
                        , ( SouthWest, 10, 70 )
                        , ( SouthEast, 110, 70 )
                        ]
        , test "is found at its corner" <|
            \_ ->
                Model.handleAt Dict.empty 1 (box "a" 10 20 100 50) 110 70
                    |> Expect.equal (Just SouthEast)
        , test "is found slightly off its corner" <|
            \_ ->
                -- A handle has to be grabbable at low magnification, where one
                -- dot is one screen pixel.
                Model.handleAt Dict.empty 1 (box "a" 10 20 100 50) 112 68
                    |> Expect.equal (Just SouthEast)
        , test "shrinks in label dots as the view magnifies" <|
            \_ ->
                -- The handle is a fixed size on screen, so at 6x it covers far
                -- fewer dots. Drawing and hit testing share this, which is what
                -- keeps what you see and what you can grab the same thing.
                Expect.all
                    [ \_ -> Expect.equal (Model.handleSize 1) Model.handleScreenSize
                    , \_ -> Expect.lessThan (Model.handleSize 1) (Model.handleSize 6)
                    , \_ -> Expect.atLeast 3 (Model.handleSize 100)
                    ]
                    ()
        , test "at high magnification a far away point misses" <|
            \_ ->
                Model.handleAt Dict.empty 6 (box "a" 10 20 100 50) 118 78
                    |> Expect.equal Nothing
        , test "is not found in the middle of the object" <|
            \_ ->
                Model.handleAt Dict.empty 1 (box "a" 10 20 100 50) 60 45
                    |> Expect.equal Nothing
        ]


{-| A drag that began at (50, 40) on the given object.
-}
dragFrom : Object -> DragMode -> Drag
dragFrom object mode =
    { objectId = object.id
    , mode = mode
    , startX = 50
    , startY = 40
    , origin = object
    }


moving : Test
moving =
    describe "moving"
        [ test "follows the pointer without jumping" <|
            \_ ->
                -- The object moves by the pointer's delta, not to the pointer,
                -- so grabbing it anywhere keeps it under the same spot.
                let
                    object =
                        box "a" 10 20 100 50

                    moved =
                        Model.applyDrag (dragFrom object Moving) 60 50
                in
                Expect.equal ( moved.x, moved.y ) ( 20, 30 )
        , test "moves backwards too" <|
            \_ ->
                let
                    object =
                        box "a" 10 20 100 50

                    moved =
                        Model.applyDrag (dragFrom object Moving) 40 30
                in
                Expect.equal ( moved.x, moved.y ) ( 0, 10 )
        , test "leaves the size alone" <|
            \_ ->
                let
                    object =
                        box "a" 10 20 100 50

                    moved =
                        Model.applyDrag (dragFrom object Moving) 200 200
                in
                Expect.equal ( moved.w, moved.h ) ( 100, 50 )
        , test "is applied to the original, so a return to the start restores it" <|
            \_ ->
                -- Every move is applied to the object as it was when the drag
                -- began. Accumulating deltas instead would let rounding drift
                -- over a long drag.
                let
                    object =
                        box "a" 10 20 100 50

                    drag =
                        dragFrom object Moving

                    wandered =
                        Model.applyDrag drag 500 500

                    returned =
                        Model.applyDrag drag 50 40
                in
                Expect.all
                    [ \_ -> Expect.notEqual ( wandered.x, wandered.y ) ( object.x, object.y )
                    , \_ -> Expect.equal ( returned.x, returned.y ) ( object.x, object.y )
                    ]
                    ()
        ]


resizing : Test
resizing =
    describe "resizing"
        [ test "the south east handle grows width and height" <|
            \_ ->
                let
                    resized =
                        Model.applyDrag (dragFrom (box "a" 10 20 100 50) (Resizing SouthEast)) 70 60
                in
                Expect.equal { x = resized.x, y = resized.y, w = resized.w, h = resized.h }
                    { x = 10, y = 20, w = 120, h = 70 }
        , test "the north west handle moves the origin and shrinks the size" <|
            \_ ->
                let
                    resized =
                        Model.applyDrag (dragFrom (box "a" 10 20 100 50) (Resizing NorthWest)) 70 60
                in
                Expect.equal { x = resized.x, y = resized.y, w = resized.w, h = resized.h }
                    { x = 30, y = 40, w = 80, h = 30 }
        , test "the south west handle moves x but not y" <|
            \_ ->
                let
                    resized =
                        Model.applyDrag (dragFrom (box "a" 10 20 100 50) (Resizing SouthWest)) 70 60
                in
                Expect.equal { x = resized.x, y = resized.y, w = resized.w, h = resized.h }
                    { x = 30, y = 20, w = 80, h = 70 }
        , test "the north east handle moves y but not x" <|
            \_ ->
                let
                    resized =
                        Model.applyDrag (dragFrom (box "a" 10 20 100 50) (Resizing NorthEast)) 70 60
                in
                Expect.equal { x = resized.x, y = resized.y, w = resized.w, h = resized.h }
                    { x = 10, y = 40, w = 120, h = 30 }
        , test "cannot be dragged inside out" <|
            \_ ->
                -- A negative extent is something nothing downstream can render,
                -- so the size stops rather than passing through zero.
                let
                    resized =
                        Model.applyDrag (dragFrom (box "a" 10 20 100 50) (Resizing SouthEast)) -500 -500
                in
                Expect.all
                    [ \r -> Expect.greaterThan 0 r.w
                    , \r -> Expect.greaterThan 0 r.h
                    ]
                    resized
        , test "an inside out north west drag keeps the far corner anchored" <|
            \_ ->
                -- Dragging past the opposite corner must not teleport the
                -- object: the corner the user is not holding stays put.
                let
                    object =
                        box "a" 10 20 100 50

                    resized =
                        Model.applyDrag (dragFrom object (Resizing NorthWest)) 5000 5000
                in
                Expect.equal ( resized.x + resized.w, resized.y + resized.h ) ( 110, 70 )
        ]


renderedSizes : Test
renderedSizes =
    describe "rendered sizes"
        [ test "a rendered size overrides the declared one" <|
            \_ ->
                -- A barcode sizes itself from its data, so the declared size is
                -- only a request. Outlining the request would draw a box that
                -- does not match what printed.
                let
                    sizes =
                        Dict.fromList [ ( "a", { w = 240, h = 60 } ) ]
                in
                Model.boundsOf sizes (box "a" 10 20 1 60)
                    |> Expect.equal { x = 10, y = 20, w = 240, h = 60 }
        , test "hit testing follows the rendered size" <|
            \_ ->
                let
                    sizes =
                        Dict.fromList [ ( "a", { w = 240, h = 60 } ) ]

                    objects =
                        [ box "a" 10 20 1 60 ]
                in
                Expect.all
                    [ \_ -> Expect.notEqual Nothing (Model.hitTest sizes objects 200 40)
                    , \_ -> Expect.equal Nothing (Model.hitTest Dict.empty objects 200 40)
                    ]
                    ()
        , test "an object with no rendered size keeps its declared one" <|
            \_ ->
                Model.boundsOf (Dict.fromList [ ( "other", { w = 9, h = 9 } ) ]) (box "a" 10 20 100 50)
                    |> Expect.equal { x = 10, y = 20, w = 100, h = 50 }
        ]
