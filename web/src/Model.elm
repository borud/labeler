module Model exposing
    ( Bounds
    , Drag
    , DragMode(..)
    , Editor
    , Forms
    , Frame
    , Handle(..)
    , Hover(..)
    , Model
    , Notice
    , NoticeKind(..)
    , Page(..)
    , Size
    , applyDrag
    , beginDrag
    , boundsOf
    , cursorFor
    , editingText
    , editorOf
    , emptyForms
    , handleAt
    , handlePositions
    , handleScreenSize
    , handleSize
    , hitTest
    , hoverAt
    , isContentSized
    , mapEditor
    , mapForms
    , moveAbove
    , nudge
    , newEditor
    , previewValues
    , selectedObject
    , snapObject
    , textAt
    )

{-| Application state.
-}

import Api exposing (RemoteData(..))
import Browser.Navigation as Nav
import Dict exposing (Dict)
import Types exposing (Label, Media, Object, ObjectId, Printer, Props(..))


type alias Model =
    { key : Nav.Key
    , labels : RemoteData (List Label)
    , media : RemoteData (List Media)
    , printers : RemoteData (List Printer)
    , fonts : RemoteData (List String)
    , page : Page
    , notice : Maybe Notice
    }


type Page
    = Browsing
    | Editing Editor
    | Settings Forms


type NoticeKind
    = Info
    | Problem


type alias Notice =
    { kind : NoticeKind
    , message : String
    }


{-| Half-typed input for the settings forms.

Fields are kept as strings until the user submits. Parsing on every keystroke
would fight them as they clear a number to type a new one.

-}
type alias Forms =
    { mediaName : String
    , mediaWidth : String
    , mediaHeight : String
    , mediaGap : String
    , mediaKind : Types.MediaKind
    , printerName : String
    , printerTransport : String
    , printerDensity : String
    , printerSpeed : String
    , printerRotate180 : Bool
    }


emptyForms : Forms
emptyForms =
    { mediaName = ""
    , mediaWidth = ""
    , mediaHeight = ""
    , mediaGap = "3"
    , mediaKind = Types.MediaGap
    , printerName = ""
    , printerTransport = "file:///dev/usb/lp0"
    , printerDensity = "8"
    , printerSpeed = "4"
    , printerRotate180 = False
    }


{-| The state of one open label.

The label held here is the working copy. The server's copy is only updated when
the user saves, so a drag that goes wrong costs nothing.

-}
type alias Editor =
    { label : Label
    , selected : Maybe ObjectId
    , drag : Maybe Drag
    , hover : Hover
    , scale : Int
    -- viewRotation turns the canvas on screen only. A long label is wide and
    -- short, and looking at it upright uses the screen far better than looking
    -- at it the way it comes out of the printer. Nothing about the document or
    -- the print changes.
    , viewRotation : Types.Rotation

    -- Laying out. The grid is in millimetres because that is what the ruler on
    -- the desk is in; snapping converts to dots at the point of use.
    , snap : Bool
    , gridMm : Float
    , pointer : Maybe ( Int, Int )
    , saving : Bool
    , dirty : Bool
    , previewParams : Dict String String
    , destination : Maybe Api.Destination
    , devices : RemoteData (List Api.Device)
    , copies : String

    -- Rendering state. See requestRender in Update for how these interact.
    , frames : List Frame
    , rendering : Bool
    , renderPending : Bool
    , sizes : Dict String Size
    , textMetrics : Dict String Api.TextMetrics

    -- Layer reordering.
    , dragLayer : Maybe ObjectId
    , dropBefore : Maybe ObjectId

    -- The text object being edited directly on the canvas, if any.
    , editing : Maybe ObjectId
    }


{-| One rendered image.

Frames are kept in a list rather than swapped in place so that the previous one
stays on screen until its replacement has decoded. Pointing an img at a new
source tears down the old picture immediately, which at any frame rate reads as
a flash on every keystroke.

-}
type alias Frame =
    { png : String
    , loaded : Bool
    }


{-| The footprint the renderer settled on for an object.

A barcode or QR code sizes itself from its data, so the only way to know what
was really drawn is to be told.

-}
type alias Size =
    { w : Int, h : Int }


type alias Bounds =
    { x : Int, y : Int, w : Int, h : Int }


newEditor : Label -> Editor
newEditor label =
    { label = label
    , selected = Nothing
    , drag = Nothing
    , hover = HoverNothing
    , scale = 2
    , viewRotation = Types.Rotate0
    , snap = True
    , gridMm = 1
    , pointer = Nothing
    , saving = False
    , dirty = False
    , previewParams = defaultParams label
    , destination = Nothing
    , devices = NotAsked
    , copies = "1"
    , frames = []
    , rendering = False
    , renderPending = False
    , sizes = Dict.empty
    , textMetrics = Dict.empty
    , dragLayer = Nothing
    , dropBefore = Nothing
    , editing = Nothing
    }


{-| Start a template preview from its declared defaults, so an unfilled template
still renders something recognisable rather than a label full of gaps.
-}
defaultParams : Label -> Dict String String
defaultParams label =
    label.params
        |> List.map (\p -> ( p.name, p.default ))
        |> Dict.fromList


{-| What the preview substitutes for each field.

A field with nothing in it falls back to its own name. Emptiness is not a
harmless placeholder here: a barcode whose entire value is one field encodes to
nothing, and nothing is not a barcode, so the renderer rejects it and the whole
label — every other object included — fails to draw. Standing the name in keeps
the label renderable, and reads as a placeholder rather than as a value, which
an empty box does not.

-}
previewValues : Editor -> Dict String String
previewValues editor =
    Types.slotsIn editor.label
        |> List.map
            (\name ->
                ( name
                , case Dict.get name editor.previewParams of
                    Just value ->
                        if String.trim value == "" then
                            name

                        else
                            value

                    Nothing ->
                        name
                )
            )
        |> Dict.fromList


editorOf : Model -> Maybe Editor
editorOf model =
    case model.page of
        Editing editor ->
            Just editor

        _ ->
            Nothing


mapEditor : (Editor -> Editor) -> Model -> Model
mapEditor f model =
    case model.page of
        Editing editor ->
            { model | page = Editing (f editor) }

        _ ->
            model


mapForms : (Forms -> Forms) -> Model -> Model
mapForms f model =
    case model.page of
        Settings forms ->
            { model | page = Settings (f forms) }

        _ ->
            model


{-| The text object being edited on the canvas.

Only text can be edited in place; there is nothing to type into a barcode that
is not better done in a field with a symbology beside it.

-}
editingText : Editor -> Maybe ( Object, Types.TextData )
editingText editor =
    editor.editing
        |> Maybe.andThen (\id -> find (\o -> o.id == id) editor.label.objects)
        |> Maybe.andThen
            (\object ->
                case object.props of
                    Text data ->
                        Just ( object, data )

                    _ ->
                        Nothing
            )


{-| The text object at a point, if there is one.
-}
textAt : Editor -> Int -> Int -> Maybe ObjectId
textAt editor x y =
    hitTest editor.sizes editor.label.objects x y
        |> Maybe.andThen
            (\object ->
                case object.props of
                    Text _ ->
                        Just object.id

                    _ ->
                        Nothing
            )


selectedObject : Editor -> Maybe Object
selectedObject editor =
    editor.selected
        |> Maybe.andThen (\id -> find (\o -> o.id == id) editor.label.objects)



-- GEOMETRY


{-| The footprint an object occupies on the label.

An object's declared width and height are in its own coordinate space, so a
quarter turn swaps them. The renderer does the same, which is what keeps the
selection outline over the ink rather than beside it.

The rendered sizes take precedence where they exist. For a barcode or QR code
the declared size is only a request, and outlining the request rather than the
result would draw a box that does not match what printed.

-}
boundsOf : Dict String Size -> Object -> Bounds
boundsOf sizes object =
    case Dict.get object.id sizes of
        Just size ->
            { x = object.x, y = object.y, w = size.w, h = size.h }

        Nothing ->
            if Types.swapsAxes object.rotation then
                { x = object.x, y = object.y, w = object.h, h = object.w }

            else
                { x = object.x, y = object.y, w = object.w, h = object.h }


{-| Whether an object's size follows from its content rather than its box.

A barcode and a QR code are built from modules of a whole number of dots, so
their extent is decided by the data and the module size. Dragging a corner has
to change the module size; stretching the box would only move an outline around
an unchanged symbol.

-}
isContentSized : Object -> Bool
isContentSized object =
    case object.props of
        Barcode _ ->
            True

        Qr _ ->
            True

        _ ->
            False



-- POINTER


type Hover
    = HoverNothing
    | HoverObject ObjectId
    | HoverHandle Handle


{-| What is under the pointer.

Handles are checked before objects, because a handle sits on its object's own
edge and would otherwise always lose.

-}
hoverAt : Editor -> Int -> Int -> Hover
hoverAt editor x y =
    case selectedObject editor |> Maybe.andThen (\o -> handleAt editor.sizes editor.scale o x y) of
        Just handle ->
            HoverHandle handle

        Nothing ->
            case hitTest editor.sizes editor.label.objects x y of
                Just object ->
                    HoverObject object.id

                Nothing ->
                    HoverNothing


{-| The cursor for the current pointer state.

The cursor is the only thing telling the user what a press will do before they
commit to it, so it comes from the same hit test the press will use rather than
from a separate approximation that can disagree with it.

-}
cursorFor : Editor -> String
cursorFor editor =
    case editor.drag of
        Just drag ->
            case drag.mode of
                Moving ->
                    "grabbing"

                Resizing handle ->
                    handleCursor handle

        Nothing ->
            case editor.hover of
                HoverHandle handle ->
                    handleCursor handle

                HoverObject _ ->
                    "grab"

                HoverNothing ->
                    "default"


handleCursor : Handle -> String
handleCursor handle =
    case handle of
        NorthWest ->
            "nwse-resize"

        SouthEast ->
            "nwse-resize"

        NorthEast ->
            "nesw-resize"

        SouthWest ->
            "nesw-resize"



-- DRAGGING


{-| Which corner a resize is anchored to.
-}
type Handle
    = NorthWest
    | NorthEast
    | SouthWest
    | SouthEast


type DragMode
    = Moving
    | Resizing Handle


{-| A drag in progress.

The object is captured as it was when the drag began and every mouse move is
applied to that original rather than to the previous frame. Accumulating deltas
instead would let rounding drift over a long drag, and would make clamping at
the label edge sticky: the object would stop, but the pointer would keep going
and the two would never line up again.

The footprint is captured too, because a barcode's rendered size is not its
declared one and a resize has to work from what the user can see.

-}
type alias Drag =
    { objectId : ObjectId
    , mode : DragMode
    , startX : Int
    , startY : Int
    , origin : Object
    , originBounds : Bounds
    }


beginDrag : Dict String Size -> Object -> DragMode -> Int -> Int -> Drag
beginDrag sizes object mode x y =
    { objectId = object.id
    , mode = mode
    , startX = x
    , startY = y
    , origin = object
    , originBounds = boundsOf sizes object
    }


{-| The size of a resize handle on screen, in pixels.

A handle is a screen affordance, not part of the label, so its size is fixed in
pixels rather than in dots. Sizing it in dots would make it grow with the zoom
until it swallowed the object it belongs to.

-}
handleScreenSize : Int
handleScreenSize =
    12


{-| The handle size in label dots at a given magnification.

Both the drawing and the hit test go through this, so what the user sees and
what they can grab are the same thing by construction. The floor keeps a handle
grabbable at high zoom, where a pixel is a fraction of a dot.

-}
handleSize : Int -> Int
handleSize scale =
    max 3 (handleScreenSize // max 1 scale)


handlePositions : Dict String Size -> Object -> List ( Handle, Int, Int )
handlePositions sizes object =
    let
        b =
            boundsOf sizes object
    in
    [ ( NorthWest, b.x, b.y )
    , ( NorthEast, b.x + b.w, b.y )
    , ( SouthWest, b.x, b.y + b.h )
    , ( SouthEast, b.x + b.w, b.y + b.h )
    ]


{-| The handle under a point, if any.
-}
handleAt : Dict String Size -> Int -> Object -> Int -> Int -> Maybe Handle
handleAt sizes scale object x y =
    let
        reach =
            handleSize scale // 2 + 1

        near ( _, hx, hy ) =
            abs (x - hx) <= reach && abs (y - hy) <= reach
    in
    handlePositions sizes object
        |> find near
        |> Maybe.map (\( handle, _, _ ) -> handle)


{-| The topmost object at a point.

Later objects paint over earlier ones, so the last match is the one the user
sees and therefore the one they mean.

-}
hitTest : Dict String Size -> List Object -> Int -> Int -> Maybe Object
hitTest sizes objects x y =
    objects
        |> List.filter (\o -> not o.hidden && not o.locked && contains sizes o x y)
        |> List.reverse
        |> List.head


contains : Dict String Size -> Object -> Int -> Int -> Bool
contains sizes object x y =
    let
        b =
            boundsOf sizes object
    in
    x >= b.x && y >= b.y && x < b.x + b.w && y < b.y + b.h


{-| Apply a pointer position to a drag, returning the updated object.
-}
applyDrag : Drag -> Int -> Int -> Object
applyDrag drag x y =
    let
        dx =
            x - drag.startX

        dy =
            y - drag.startY

        origin =
            drag.origin
    in
    case drag.mode of
        Moving ->
            { origin | x = origin.x + dx, y = origin.y + dy }

        Resizing handle ->
            let
                target =
                    resizeBounds drag.originBounds handle dx dy
            in
            if isContentSized origin then
                resizeContent origin drag.originBounds target

            else
                resizeBox origin target


{-| Round an object's box onto the grid.

Only the leading edge and the extent are snapped, and both to the same grid, so
two objects snapped to the same step line up exactly rather than nearly. A
content-sized object keeps its width and height, which belong to its data rather
than to the box the user drew.

The grid is in millimetres and the document is in dots, so the step is computed
once per call and never below one dot — a grid finer than the print resolution
would only pretend to place things it cannot.

-}
snapObject : Float -> Int -> Object -> Object
snapObject gridMm dpi object =
    let
        step =
            max 1 (round (gridMm * toFloat dpi / 25.4))

        to n =
            (n + step // 2) // step * step
    in
    if isContentSized object then
        { object | x = to object.x, y = to object.y }

    else
        { object | x = to object.x, y = to object.y, w = max minSize (to object.w), h = max minSize (to object.h) }


{-| Move an object by whole grid steps.

Nudging is defined in steps rather than in dots so that a nudge and a snapped
drag agree: an object moved four steps right and four steps back is exactly
where it started, which is not true of anything that rounds on the way.

-}
nudge : Float -> Int -> Int -> Int -> Object -> Object
nudge gridMm dpi stepsX stepsY object =
    let
        step =
            max 1 (round (gridMm * toFloat dpi / 25.4))
    in
    { object | x = object.x + stepsX * step, y = object.y + stepsY * step }


minSize : Int
minSize =
    4


{-| The rectangle a resize drag is asking for, in the coordinates the user sees.

Sizes are clamped to a minimum rather than allowed through zero, because an
object dragged inside out would come back with a negative extent that nothing
downstream can render.

-}
resizeBounds : Bounds -> Handle -> Int -> Int -> Bounds
resizeBounds origin handle dx dy =
    case handle of
        SouthEast ->
            { origin | w = max minSize (origin.w + dx), h = max minSize (origin.h + dy) }

        SouthWest ->
            let
                w =
                    max minSize (origin.w - dx)
            in
            { origin | x = origin.x + origin.w - w, w = w, h = max minSize (origin.h + dy) }

        NorthEast ->
            let
                h =
                    max minSize (origin.h - dy)
            in
            { origin | y = origin.y + origin.h - h, w = max minSize (origin.w + dx), h = h }

        NorthWest ->
            let
                w =
                    max minSize (origin.w - dx)

                h =
                    max minSize (origin.h - dy)
            in
            { origin | x = origin.x + origin.w - w, y = origin.y + origin.h - h, w = w, h = h }


{-| Apply a target rectangle to an ordinary object.

The target is in label coordinates but width and height are stored in the
object's own space, so a quarter turn swaps them back on the way in.

-}
resizeBox : Object -> Bounds -> Object
resizeBox origin target =
    if Types.swapsAxes origin.rotation then
        { origin | x = target.x, y = target.y, w = target.h, h = target.w }

    else
        { origin | x = target.x, y = target.y, w = target.w, h = target.h }


{-| Apply a target rectangle to a barcode or QR code by changing its modules.

The module count is fixed by the data, so the only thing a resize can change is
how many dots each module takes. Dividing the rendered width by the module size
recovers that count — quiet zone included, which scales with it — and the target
width then gives the new module size directly.

-}
resizeContent : Object -> Bounds -> Bounds -> Object
resizeContent origin originBounds target =
    case origin.props of
        Qr data ->
            { origin
                | x = target.x
                , y = target.y
                , props = Qr { data | moduleDots = moduleDotsFor target.w (moduleCount originBounds.w data.moduleDots) }
            }

        Barcode data ->
            -- A linear barcode's height is a real input, so it follows the drag
            -- directly; only the width goes through the module size.
            { origin
                | x = target.x
                , y = target.y
                , h = max minSize target.h
                , props = Barcode { data | moduleDots = moduleDotsFor target.w (moduleCount originBounds.w data.moduleDots) }
            }

        _ ->
            origin


moduleCount : Int -> Int -> Int
moduleCount renderedWidth moduleDots =
    max 1 (renderedWidth // max 1 moduleDots)


{-| The module size that gets closest to a target width.

Capped at ten dots because that is the widest module the printer's own barcode
commands accept, and anything wider spends label area without becoming easier to
scan.

-}
moduleDotsFor : Int -> Int -> Int
moduleDotsFor targetWidth modules =
    clamp 1 10 (round (toFloat targetWidth / toFloat modules))


{-| Reorder so that one object sits immediately above another.

Objects paint in list order, so "above" means later in the list. The layers
panel shows the list reversed, topmost first, and dropping a row onto another
puts it on top of that one — which is the same operation seen from the other
end.

-}
moveAbove : ObjectId -> ObjectId -> List Object -> List Object
moveAbove moved target objects =
    let
        knows id =
            List.any (\o -> o.id == id) objects
    in
    -- Lifting the object out and then failing to find the target would drop it
    -- from the label entirely. A drop can be reported against a row that has
    -- just been deleted, so an unknown end of the operation means do nothing.
    if moved == target || not (knows moved) || not (knows target) then
        objects

    else
        let
            moving =
                List.filter (\o -> o.id == moved) objects
        in
        objects
            |> List.filter (\o -> o.id /= moved)
            |> List.concatMap
                (\o ->
                    if o.id == target then
                        o :: moving

                    else
                        [ o ]
                )


find : (a -> Bool) -> List a -> Maybe a
find predicate list =
    list |> List.filter predicate |> List.head
