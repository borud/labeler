module Model exposing
    ( Drag
    , DragMode(..)
    , Editor
    , Handle(..)
    , Model
    , Notice
    , NoticeKind(..)
    , Forms
    , Page(..)
    , applyDrag
    , boundsOf
    , editorOf
    , emptyForms
    , handleAt
    , handlePositions
    , handleScreenSize
    , handleSize
    , hitTest
    , mapEditor
    , mapForms
    , newEditor
    , selectedObject
    )

{-| Application state.
-}

import Api exposing (RemoteData(..))
import Browser.Navigation as Nav
import Dict exposing (Dict)
import Types exposing (Label, Media, Object, ObjectId, Printer)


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
    }


type NoticeKind
    = Info
    | Problem


type alias Notice =
    { kind : NoticeKind
    , message : String
    }


{-| The state of one open label.

The label held here is the working copy. The server's copy is only updated when
the user saves, so a drag that goes wrong costs nothing.

-}
type alias Editor =
    { label : Label
    , selected : Maybe ObjectId
    , drag : Maybe Drag
    , scale : Int
    , previewNonce : Int
    , saving : Bool
    , dirty : Bool
    , previewParams : Dict String String
    }


newEditor : Label -> Editor
newEditor label =
    { label = label
    , selected = Nothing
    , drag = Nothing
    , scale = 2
    , previewNonce = 0
    , saving = False
    , dirty = False
    , previewParams = defaultParams label
    }


{-| Start a template preview from its declared defaults, so an unfilled template
still renders something recognisable rather than a label full of gaps.
-}
defaultParams : Label -> Dict String String
defaultParams label =
    label.params
        |> List.map (\p -> ( p.name, p.default ))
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


selectedObject : Editor -> Maybe Object
selectedObject editor =
    editor.selected
        |> Maybe.andThen (\id -> find (\o -> o.id == id) editor.label.objects)



-- DRAGGING


{-| Which corner or edge a resize is anchored to.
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

-}
type alias Drag =
    { objectId : ObjectId
    , mode : DragMode
    , startX : Int
    , startY : Int
    , origin : Object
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


{-| The footprint an object occupies on the label.

An object's declared width and height are in its own coordinate space, so a
quarter turn swaps them. The renderer does the same, which is what keeps the
selection outline over the ink rather than beside it.

-}
boundsOf : Object -> { x : Int, y : Int, w : Int, h : Int }
boundsOf object =
    if Types.swapsAxes object.rotation then
        { x = object.x, y = object.y, w = object.h, h = object.w }

    else
        { x = object.x, y = object.y, w = object.w, h = object.h }


handlePositions : Object -> List ( Handle, Int, Int )
handlePositions object =
    let
        b =
            boundsOf object
    in
    [ ( NorthWest, b.x, b.y )
    , ( NorthEast, b.x + b.w, b.y )
    , ( SouthWest, b.x, b.y + b.h )
    , ( SouthEast, b.x + b.w, b.y + b.h )
    ]


{-| The handle under a point, if any.
-}
handleAt : Int -> Object -> Int -> Int -> Maybe Handle
handleAt scale object x y =
    let
        reach =
            handleSize scale // 2 + 1

        near ( _, hx, hy ) =
            abs (x - hx) <= reach && abs (y - hy) <= reach
    in
    handlePositions object
        |> find near
        |> Maybe.map (\( handle, _, _ ) -> handle)


{-| The topmost object at a point.

Later objects paint over earlier ones, so the last match is the one the user
sees and therefore the one they mean.

-}
hitTest : List Object -> Int -> Int -> Maybe Object
hitTest objects x y =
    objects
        |> List.filter (\o -> not o.hidden && not o.locked && contains o x y)
        |> List.reverse
        |> List.head


contains : Object -> Int -> Int -> Bool
contains object x y =
    let
        b =
            boundsOf object
    in
    x >= b.x && y >= b.y && x < b.x + b.w && y < b.y + b.h


{-| Apply a pointer position to a drag, returning the updated object.

Sizes are clamped to a minimum rather than allowed through zero, because an
object dragged inside out would come back with a negative extent that nothing
downstream can render.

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
            resize origin handle dx dy


minSize : Int
minSize =
    4


resize : Object -> Handle -> Int -> Int -> Object
resize origin handle dx dy =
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


find : (a -> Bool) -> List a -> Maybe a
find predicate list =
    list |> List.filter predicate |> List.head
