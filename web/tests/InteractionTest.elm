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
import Update


{-| A rendered size with no ink information, which is what most of these tests
want: they are about boxes, and an object with no reported ink falls back to its
box.
-}
renderedSize : Int -> Int -> Model.Size
renderedSize w h =
    { w = w, h = h, inkX = 0, inkY = 0, inkW = 0, inkH = 0, contentW = 0, contentH = 0, moduleDots = 0 }


{-| A rendered size whose marks sit inside its box, the way a barcode's do.
-}
inkedSize : Int -> Int -> Int -> Int -> Int -> Int -> Model.Size
inkedSize w h inkX inkY inkW inkH =
    { w = w, h = h, inkX = inkX, inkY = inkY, inkW = inkW, inkH = inkH, contentW = w, contentH = h, moduleDots = 0 }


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
    , rotation = 0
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
        , contentResizing
        , cursors
        , reordering
        , inPlaceEditing
        , viewRotation
        , snapping
        , nudging
        , guides
        , fieldValues
        , aligning
        ]


{-| Aligning to the label, by the box drawn around the selection.

Text is the case that matters: its box starts above its capitals, so lining up
the letters with the top edge pushed the top of the box, and anything drawn in
it, off the label.

-}
aligning : Test
aligning =
    let
        -- 100 x 50 box whose marks start 12 dots down and 3 in.
        editor =
            editorWith [ textObject "t" ]
                |> (\e ->
                        { e
                            | selected = Just "t"
                            , sizes = Dict.fromList [ ( "t", inkedSize 100 50 3 12 90 30 ) ]
                        }
                   )

        placed edge =
            Update.alignSelected edge editor
                |> .label
                |> .objects
                |> List.head
                |> Maybe.map (\o -> ( o.x, o.y ))
    in
    describe "aligning to the label"
        [ test "top puts the box on the top edge" <|
            \_ -> Expect.equal (Just ( 10, 0 )) (placed Update.AlignTop)
        , test "bottom puts the box on the bottom edge" <|
            \_ -> Expect.equal (Just ( 10, 320 - 50 )) (placed Update.AlignBottom)
        , test "left puts the box on the left edge" <|
            \_ -> Expect.equal (Just ( 0, 20 )) (placed Update.AlignStart)
        , test "right puts the box on the right edge" <|
            \_ -> Expect.equal (Just ( 400 - 100, 20 )) (placed Update.AlignEnd)
        ]


{-| Grid snapping, in dots, from a grid stated in millimetres.

At 203 dpi one millimetre is 7.99 dots, which rounds to 8. Every expectation
here is a multiple of that step, because the point of snapping is that two
objects snapped to the same grid line up exactly rather than nearly.

-}
snapping : Test
snapping =
    let
        -- Most of these are about boxes, so the ink is the box.
        onGrid gridMm object =
            Model.snapObject gridMm 203 (Model.boundsOf Dict.empty object) object
    in
    describe "snapping to the grid"
        [ test "rounds position and size to the nearest step" <|
            \_ ->
                onGrid 1 (box "a" 11 20 100 53)
                    |> Expect.equal (box "a" 8 24 104 56)
        , test "leaves something already on the grid alone" <|
            \_ ->
                onGrid 1 (box "a" 16 24 96 56)
                    |> Expect.equal (box "a" 16 24 96 56)
        , test "a coarser grid rounds further" <|
            -- 5 mm is 40 dots. A width of 100 is exactly between 80 and 120,
            -- and a tie rounds up.
            \_ ->
                onGrid 5 (box "a" 11 20 100 53)
                    |> Expect.equal (box "a" 0 40 120 40)
        , test "never snaps below one dot, however fine the grid" <|
            -- A grid finer than the print resolution can only pretend to place
            -- things the head cannot.
            \_ ->
                onGrid 0.01 (box "a" 11 21 101 53)
                    |> Expect.equal (box "a" 11 21 101 53)
        , test "keeps the size of a content-sized object" <|
            -- A barcode's width belongs to its data, not to the box the user
            -- drew, so snapping may move it but must not resize it.
            \_ ->
                onGrid 1 codeObject
                    |> (\o -> ( o.x, o.y, ( o.w, o.h ) ))
                    |> Expect.equal ( 8, 24, ( 101, 53 ) )
        , test "a size is never snapped away to nothing" <|
            \_ ->
                onGrid 5 (box "a" 0 0 3 3)
                    |> (\o -> ( o.w, o.h ))
                    |> Expect.equal ( 4, 4 )
        , test "puts the marks on the grid, not the box" <|
            -- The whole reason ink bounds exist. A barcode's box opens with a
            -- twenty dot quiet zone, so a box on a grid column leaves the first
            -- bar four dots off it.
            \_ ->
                let
                    object =
                        box "a" 16 16 154 40

                    sizes =
                        Dict.fromList [ ( "a", inkedSize 154 40 20 0 114 40 ) ]
                in
                Model.snapObject 1 203 (Model.inkBoundsOf sizes object) object
                    |> .x
                    -- ink was at 36; the nearest grid line is 40, so the box
                    -- moves four dots right to put the bars there.
                    |> Expect.equal 20
        , test "an object that drew nothing falls back to its box" <|
            \_ ->
                let
                    object =
                        box "a" 11 20 100 53

                    sizes =
                        Dict.fromList [ ( "a", inkedSize 100 53 0 0 0 0 ) ]
                in
                Model.snapObject 1 203 (Model.inkBoundsOf sizes object) object
                    |> .x
                    |> Expect.equal 8
        ]


codeObject : Object
codeObject =
    { id = "c"
    , name = ""
    , x = 11
    , y = 20
    , w = 101
    , h = 53
    , rotation = 0
    , locked = False
    , hidden = False
    , props =
        Barcode
            { symbology = Types.Code128
            , data = "1234"
            , moduleDots = 2
            , showText = False
            , font = "sans"
            , sizePt = 8
            }
    }


{-| Nudging moves by whole grid steps, which is what lets it be undone by
nudging back: anything that rounded on the way would not return.
-}
nudging : Test
nudging =
    describe "nudging with the arrow keys"
        [ test "moves one step" <|
            \_ ->
                Model.nudge 1 203 1 0 (box "a" 16 24 100 50)
                    |> (\o -> ( o.x, o.y ))
                    |> Expect.equal ( 24, 24 )
        , test "out and back returns exactly where it started" <|
            \_ ->
                let
                    start =
                        box "a" 13 27 100 50
                in
                start
                    |> Model.nudge 1 203 3 -2
                    |> Model.nudge 1 203 -3 2
                    |> Expect.equal start
        , test "shift-sized steps are five of them" <|
            \_ ->
                Model.nudge 1 203 0 5 (box "a" 16 24 100 50)
                    |> .y
                    |> Expect.equal (24 + 5 * 8)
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
                Model.boundsOf Dict.empty { turned | rotation = 90 }
                    |> Expect.equal { x = 10, y = 20, w = 50, h = 100 }
        , test "a half turn leaves the footprint alone" <|
            \_ ->
                let
                    turned =
                        box "a" 10 20 100 50
                in
                Model.boundsOf Dict.empty { turned | rotation = 180 }
                    |> Expect.equal { x = 10, y = 20, w = 100, h = 50 }
        , test "hit testing follows the rotated footprint" <|
            \_ ->
                let
                    turned =
                        box "a" 0 0 100 20

                    rotated =
                        { turned | rotation = 90 }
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
    Model.beginDrag Dict.empty object mode 50 40


{-| A drag on an object whose rendered footprint differs from its box, which is
the case for every barcode and QR code.
-}
dragFromRendered : Object -> Model.Size -> DragMode -> Drag
dragFromRendered object size mode =
    Model.beginDrag (Dict.fromList [ ( object.id, size ) ]) object mode 50 40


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
                        Dict.fromList [ ( "a", (renderedSize 240 60) ) ]
                in
                Model.boundsOf sizes (box "a" 10 20 1 60)
                    |> Expect.equal { x = 10, y = 20, w = 240, h = 60 }
        , test "hit testing follows the rendered size" <|
            \_ ->
                let
                    sizes =
                        Dict.fromList [ ( "a", (renderedSize 240 60) ) ]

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
                Model.boundsOf (Dict.fromList [ ( "other", (renderedSize 9 9) ) ]) (box "a" 10 20 100 50)
                    |> Expect.equal { x = 10, y = 20, w = 100, h = 50 }
        ]


{-| A QR code whose rendered footprint is 33 modules of 3 dots.
-}
qrObject : Object
qrObject =
    { id = "q"
    , name = ""
    , x = 10
    , y = 20
    , w = 99
    , h = 99
    , rotation = 0
    , locked = False
    , hidden = False
    , props = Types.Qr { content = Types.PlainText "hello", ecc = "M", moduleDots = 3 }
    }


moduleDotsOf : Object -> Int
moduleDotsOf object =
    case object.props of
        Types.Qr data ->
            data.moduleDots

        Types.Barcode data ->
            data.moduleDots

        _ ->
            0


contentResizing : Test
contentResizing =
    describe "resizing content-sized objects"
        [ test "a barcode and a QR code are content sized" <|
            \_ ->
                Expect.all
                    [ \_ -> Expect.equal True (Model.isContentSized qrObject)
                    , \_ -> Expect.equal False (Model.isContentSized (box "a" 0 0 10 10))
                    ]
                    ()
        , test "dragging a corner changes the module size" <|
            \_ ->
                -- The module count is fixed by the data, so the only thing a
                -- resize can change is how many dots each module takes.
                let
                    drag =
                        dragFromRendered qrObject (renderedSize 99 99) (Resizing SouthEast)

                    grown =
                        Model.applyDrag drag 116 106
                in
                -- 99 dots over 3 per module is 33 modules; 165 dots wide asks
                -- for 5 dots each.
                Expect.equal (moduleDotsOf grown) 5
        , test "the box follows the drag as well" <|
            -- Both have to move together. A code dragged larger gets a bigger
            -- module size, and if the box stayed where it was the symbol would
            -- overflow it and the renderer would shrink it straight back: the
            -- drag would look like it did nothing at all.
            \_ ->
                let
                    drag =
                        dragFromRendered qrObject (renderedSize 99 99) (Resizing SouthEast)

                    grown =
                        Model.applyDrag drag 116 106
                in
                Expect.equal ( grown.w, grown.h ) ( 165, 165 )
        , test "a square symbol is limited by the shorter side" <|
            -- A QR code cannot be 5 modules wide and 3 tall, so the module size
            -- is the one the height allows. The box follows the symbol rather
            -- than keeping the extra width: reserved space is something to ask
            -- for in the size fields, not something a sloppy drag leaves behind.
            \_ ->
                let
                    drag =
                        dragFromRendered qrObject (renderedSize 99 99) (Resizing SouthEast)

                    grown =
                        Model.applyDrag drag 300 106
                in
                Expect.equal ( moduleDotsOf grown, grown.w ) ( 5, 165 )
        , test "the selection hugs the marks rather than the box" <|
            -- A QR code's box opens with four clear modules, so an outline on
            -- the box floats twelve dots away from the symbol at a three dot
            -- module and the handles sit in white space.
            \_ ->
                let
                    sizes =
                        Dict.fromList [ ( "q", inkedSize 99 99 12 12 75 75 ) ]
                in
                Model.selectionBounds sizes qrObject
                    |> Expect.equal { x = 10 + 12, y = 20 + 12, w = 75, h = 75 }
        , test "the box ends up exactly the symbol, with no dead space" <|
            -- A box that kept the dragged width would sit up to a whole module
            -- wider than the symbol inside it, which for a linear barcode is
            -- over a centimetre.
            \_ ->
                let
                    sizes =
                        Dict.fromList [ ( "q", inkedSize 99 99 12 12 75 75 ) ]

                    drag =
                        Model.beginDrag sizes qrObject (Resizing SouthEast) 100 100

                    -- 99 dots of symbol over 3 per module is 33 modules. Out by
                    -- 40 dots asks for 139 // 33 = 4 dots each, and 33 modules
                    -- at 4 dots is 132.
                    grown =
                        Model.applyDrag drag 140 140
                in
                Expect.equal ( moduleDotsOf grown, grown.w, grown.h ) ( 4, 132, 132 )
        , test "pulling further out never gives a smaller code" <|
            -- Monotonic in the movement, which was not true of an earlier
            -- version: it solved for the marks and then snapped the box to the
            -- symbol, so a box carrying slack collapsed and pulling a corner
            -- outwards made the object jump inwards.
            --
            -- The first drag on a box that has slack does still take it up onto
            -- its symbol, because a box wider than its own symbol is dead space
            -- and one module of a linear barcode is over a centimetre of it.
            -- After that the drag is smooth.
            \_ ->
                let
                    -- A 99 dot symbol sitting in a 150 dot box: 51 dots slack.
                    slack =
                        { qrObject | w = 150, h = 150 }

                    sizes =
                        Dict.fromList
                            [ ( "q"
                              , { w = 150, h = 150, inkX = 30, inkY = 30, inkW = 75, inkH = 75, contentW = 99, contentH = 99, moduleDots = 3 }
                              )
                            ]

                    drag =
                        Model.beginDrag sizes slack (Resizing SouthEast) 100 100

                    widths =
                        List.range 0 60
                            |> List.map (\out -> (Model.applyDrag drag (100 + out) (100 + out)).w)
                in
                Expect.all
                    [ \_ -> Expect.equal widths (List.sort widths)
                    , -- 33 modules: 150 dots gives 4 each, 231 would give 7.
                      \_ -> Expect.equal ( List.head widths, List.head (List.reverse widths) ) ( Just 132, Just 198 )
                    ]
                    ()
        , test "shrinking reduces the module size" <|
            \_ ->
                let
                    drag =
                        dragFromRendered qrObject (renderedSize 99 99) (Resizing SouthEast)
                in
                Expect.equal (moduleDotsOf (Model.applyDrag drag 17 7)) 2
        , test "the module size never reaches zero" <|
            \_ ->
                -- A zero dot module is a symbol with no width at all, so the
                -- drag has to stop rather than pass through it.
                let
                    drag =
                        dragFromRendered qrObject (renderedSize 99 99) (Resizing SouthEast)
                in
                Expect.atLeast 1 (moduleDotsOf (Model.applyDrag drag -900 -900))
        , test "the module size is capped" <|
            \_ ->
                -- Ten dots is the widest module the printer's own barcode
                -- commands accept; wider spends label without scanning better.
                let
                    drag =
                        dragFromRendered qrObject (renderedSize 99 99) (Resizing SouthEast)
                in
                Expect.atMost 10 (moduleDotsOf (Model.applyDrag drag 5000 5000))
        , test "a north west drag moves the origin by the pointer delta" <|
            \_ ->
                -- The handle is grabbed wherever the pointer happened to be, so
                -- the corner follows the movement rather than jumping to the
                -- pointer.
                let
                    drag =
                        dragFromRendered qrObject (renderedSize 99 99) (Resizing NorthWest)

                    resized =
                        Model.applyDrag drag 20 30
                in
                Expect.equal ( resized.x, resized.y ) ( 10 - 30, 20 - 10 )
        , test "a north west drag also grows the symbol" <|
            \_ ->
                let
                    drag =
                        dragFromRendered qrObject (renderedSize 99 99) (Resizing NorthWest)
                in
                -- Out by 40 in both axes: 139 dots over 33 modules is 4 each.
                Expect.equal 4 (moduleDotsOf (Model.applyDrag drag 10 0))
        ]


cursors : Test
cursors =
    describe "cursors"
        [ test "over nothing" <|
            \_ ->
                Expect.equal "default" (Model.cursorFor (editorHovering Model.HoverNothing))
        , test "over an object" <|
            \_ ->
                Expect.equal "grab" (Model.cursorFor (editorHovering (Model.HoverObject "a")))
        , test "corner handles use the matching diagonal" <|
            \_ ->
                Expect.all
                    [ \_ -> Expect.equal "nwse-resize" (Model.cursorFor (editorHovering (Model.HoverHandle NorthWest)))
                    , \_ -> Expect.equal "nwse-resize" (Model.cursorFor (editorHovering (Model.HoverHandle SouthEast)))
                    , \_ -> Expect.equal "nesw-resize" (Model.cursorFor (editorHovering (Model.HoverHandle NorthEast)))
                    , \_ -> Expect.equal "nesw-resize" (Model.cursorFor (editorHovering (Model.HoverHandle SouthWest)))
                    ]
                    ()
        , test "a drag in progress beats whatever is under the pointer" <|
            \_ ->
                -- Once a move has started the cursor must not flicker as the
                -- pointer passes over other objects and handles.
                let
                    editor =
                        editorHovering (Model.HoverHandle NorthEast)
                in
                Expect.equal "grabbing"
                    (Model.cursorFor { editor | drag = Just (dragFrom (box "a" 0 0 10 10) Moving) })
        ]


editorHovering : Model.Hover -> Model.Editor
editorHovering hover =
    let
        base =
            Model.newEditor
                { id = "l"
                , name = ""
                , mediaId = ""
                , dpi = 203
                , widthDots = 400
                , heightDots = 320
                , objects = [ box "a" 0 0 100 100 ]
                , isTemplate = False
                , params = []
                }
    in
    { base | hover = hover, selected = Just "a" }


reordering : Test
reordering =
    let
        ids =
            List.map .id

        objects =
            [ box "a" 0 0 10 10, box "b" 0 0 10 10, box "c" 0 0 10 10 ]
    in
    describe "layer reordering"
        [ test "moves an object above another" <|
            \_ ->
                -- Objects paint in list order, so above means later.
                Model.moveAbove "a" "c" objects
                    |> ids
                    |> Expect.equal [ "b", "c", "a" ]
        , test "moves an object down the stack" <|
            \_ ->
                Model.moveAbove "c" "a" objects
                    |> ids
                    |> Expect.equal [ "a", "c", "b" ]
        , test "dropping an object on itself changes nothing" <|
            \_ ->
                Model.moveAbove "b" "b" objects
                    |> ids
                    |> Expect.equal [ "a", "b", "c" ]
        , test "an unknown target leaves the list alone" <|
            \_ ->
                -- A drop can be reported against a row that has just been
                -- deleted, and losing an object to that would be unforgivable.
                -- The object is lifted out and then never put back, which
                -- would lose it. Guard against that rather than assert the
                -- current shape.
                Model.moveAbove "a" "nope" objects
                    |> ids
                    |> List.sort
                    |> Expect.equal [ "a", "b", "c" ]
        , test "no object is lost or duplicated" <|
            \_ ->
                Model.moveAbove "a" "b" objects
                    |> ids
                    |> List.sort
                    |> Expect.equal [ "a", "b", "c" ]
        ]


{-| A text object at (10, 20) measuring 100 x 50.
-}
textObject : String -> Object
textObject id =
    { id = id
    , name = ""
    , x = 10
    , y = 20
    , w = 100
    , h = 50
    , rotation = 0
    , locked = False
    , hidden = False
    , props =
        Types.Text
            { content = "hello"
            , font = "liberation sans"
            , sizePt = 12
            , bold = False
            , italic = False
            , align = Types.AlignLeft
            , valign = Types.VAlignTop
            , lineSpacing = 0
            , wrap = True
            , fit = True
            , invert = False
            , smoothing = Types.NormalSmoothing
            }
    }


editorWith : List Object -> Model.Editor
editorWith objects =
    Model.newEditor
        { id = "l"
        , name = ""
        , mediaId = ""
        , dpi = 203
        , widthDots = 400
        , heightDots = 320
        , objects = objects
        , isTemplate = False
        , params = []
        }


inPlaceEditing : Test
inPlaceEditing =
    describe "editing text on the canvas"
        [ test "finds a text object under the pointer" <|
            \_ ->
                Model.textAt (editorWith [ textObject "t" ]) 50 40
                    |> Expect.equal (Just "t")
        , test "ignores an object that is not text" <|
            \_ ->
                -- There is nothing useful to type into a barcode that is not
                -- better done in a field with a symbology beside it.
                Model.textAt (editorWith [ qrObject ]) 50 40
                    |> Expect.equal Nothing
        , test "misses empty canvas" <|
            \_ ->
                Model.textAt (editorWith [ textObject "t" ]) 300 300
                    |> Expect.equal Nothing
        , test "picks the topmost text object" <|
            \_ ->
                Model.textAt (editorWith [ textObject "under", textObject "over" ]) 50 40
                    |> Expect.equal (Just "over")
        , test "editingText yields nothing when nothing is being edited" <|
            \_ ->
                Model.editingText (editorWith [ textObject "t" ])
                    |> Expect.equal Nothing
        , test "editingText yields the object and its text" <|
            \_ ->
                let
                    editor =
                        editorWith [ textObject "t" ]
                in
                Model.editingText { editor | editing = Just "t" }
                    |> Maybe.map (\( object, data ) -> ( object.id, data.content ))
                    |> Expect.equal (Just ( "t", "hello" ))
        , test "editingText refuses a non-text object" <|
            \_ ->
                -- The editing id can outlive the object it named, and opening a
                -- text box over a barcode would be worse than opening none.
                let
                    editor =
                        editorWith [ qrObject ]
                in
                Model.editingText { editor | editing = Just qrObject.id }
                    |> Expect.equal Nothing
        , test "editingText refuses an id that no longer exists" <|
            \_ ->
                let
                    editor =
                        editorWith [ textObject "t" ]
                in
                Model.editingText { editor | editing = Just "deleted" }
                    |> Expect.equal Nothing
        ]


viewRotation : Test
viewRotation =
    describe "view rotation"
        [ test "starts upright" <|
            \_ ->
                Expect.equal Rotate0 (editorWith [] |> .viewRotation)
        , test "steps through the four right angles and returns" <|
            \_ ->
                let
                    turn r =
                        Types.nextRotation r
                in
                Rotate0
                    |> turn
                    |> turn
                    |> turn
                    |> turn
                    |> Expect.equal Rotate0
        , test "does not touch the document" <|
            \_ ->
                -- The whole point is that this is a way of looking at the
                -- label, not a change to it. If it edited the document it
                -- would change what prints.
                let
                    editor =
                        editorWith [ textObject "t" ]

                    turned =
                        { editor | viewRotation = Rotate90 }
                in
                Expect.equal editor.label turned.label
        , test "object bounds are unaffected" <|
            \_ ->
                -- Pointer offsets stay in the stage's own coordinate space
                -- under a CSS transform, so hit testing needs no adjustment.
                -- Verified in a browser: a 400x200 stage turned a quarter
                -- reports the screen's top-left corner as local (0, 200).
                let
                    editor =
                        editorWith [ textObject "t" ]
                in
                Expect.equal
                    (Model.boundsOf editor.sizes (textObject "t"))
                    (Model.boundsOf { editor | viewRotation = Rotate90 }.sizes (textObject "t"))
        ]


{-| Snapping an object's centre onto the label's own middle and thirds.

The label below is 300 by 120, so its vertical guides fall at 100, 150 and 200,
and its horizontal ones at 40, 60 and 80.

-}
guides : Test
guides =
    describe "snapping to the label's guides"
        [ test "pulls a nearly centred object onto the middle" <|
            \_ ->
                let
                    -- Centre at 148, two dots left of the middle.
                    near =
                        box "a" 98 0 100 40
                in
                Model.snapToGuides 300 120 (Model.boundsOf Dict.empty near) near
                    |> Tuple.first
                    |> .x
                    |> Expect.equal 100
        , test "reports which guide it landed on" <|
            \_ ->
                let
                    near =
                        box "a" 98 38 100 40
                in
                Model.snapToGuides 300 120 (Model.boundsOf Dict.empty near) near
                    |> Tuple.second
                    |> Expect.equal { vertical = Just 150, horizontal = Just 60 }
        , test "leaves something well clear of a guide alone" <|
            \_ ->
                let
                    far =
                        box "a" 10 4 40 20
                in
                Model.snapToGuides 300 120 (Model.boundsOf Dict.empty far) far
                    |> Expect.equal ( far, Model.noGuides )
        , test "takes the nearer of two guides" <|
            \_ ->
                let
                    -- Centre at 102: within reach of the third at 100 and
                    -- nothing else.
                    near =
                        box "a" 52 0 100 40
                in
                Model.snapToGuides 300 120 (Model.boundsOf Dict.empty near) near
                    |> Tuple.second
                    |> .vertical
                    |> Expect.equal (Just 100)
        , test "moves by the difference, so a drawn box that is not the declared box still centres" <|
            -- A barcode's rendered width comes from its data, not from the
            -- rectangle the user dragged, so assigning a position rather than
            -- shifting one would centre the wrong rectangle.
            \_ ->
                let
                    code =
                        box "a" 90 0 20 40

                    rendered =
                        { x = 96, y = 0, w = 108, h = 40 }
                in
                Model.snapToGuides 300 120 rendered code
                    |> Tuple.first
                    |> .x
                    -- centre is 150 already, so nothing moves
                    |> Expect.equal 90
        ]


{-| What a preview stands in for a field, and what has to be filled before a
label can actually be printed.
-}
fieldValues : Test
fieldValues =
    let
        label =
            { id = "l"
            , name = "L"
            , mediaId = "m"
            , dpi = 203
            , widthDots = 400
            , heightDots = 200
            , objects = [ textBox "a" "{{sku}} {{made}} {{note}}" ]
            , isTemplate = True
            , params =
                [ { name = "made", label = "", default = "", kind = Types.ParamDate, format = "%Y-%m-%d", offsetDays = 0, digits = 0, decimals = 0 }
                , { name = "note", label = "", default = "see box", kind = Types.ParamText, format = "", offsetDays = 0, digits = 0, decimals = 0 }
                ]
            }
    in
    describe "field values"
        [ test "an empty field previews as its own name" <|
            -- Not as nothing: a barcode whose whole value is one field encodes
            -- to nothing, which the renderer rejects, taking every other object
            -- on the label down with it.
            \_ ->
                Types.previewValues label Dict.empty
                    |> Dict.get "sku"
                    |> Expect.equal (Just "sku")
        , test "a declared default beats the name" <|
            \_ ->
                Types.previewValues label Dict.empty
                    |> Dict.get "note"
                    |> Expect.equal (Just "see box")
        , test "a supplied value beats both" <|
            \_ ->
                Types.previewValues label (Dict.fromList [ ( "note", "handle with care" ) ])
                    |> Dict.get "note"
                    |> Expect.equal (Just "handle with care")
        , test "whitespace is not a value" <|
            \_ ->
                Types.previewValues label (Dict.fromList [ ( "sku", "   " ) ])
                    |> Dict.get "sku"
                    |> Expect.equal (Just "sku")
        , test "only the field with nothing behind it is missing" <|
            -- A date needs no value, and a field with a default already has one.
            \_ ->
                Types.missingValues label Dict.empty
                    |> Expect.equal [ "sku" ]
        , test "nothing is missing once it is filled in" <|
            \_ ->
                Types.missingValues label (Dict.fromList [ ( "sku", "AB-1" ) ])
                    |> Expect.equal []
        ]


textBox : String -> String -> Object
textBox id content =
    { id = id
    , name = ""
    , x = 0
    , y = 0
    , w = 100
    , h = 40
    , rotation = 0
    , locked = False
    , hidden = False
    , props =
        Text
            { content = content
            , font = "sans"
            , sizePt = 10
            , bold = False
            , italic = False
            , align = Types.AlignLeft
            , valign = Types.VAlignTop
            , lineSpacing = 0
            , wrap = True
            , fit = True
            , invert = False
            , smoothing = Types.NormalSmoothing
            }
    }
