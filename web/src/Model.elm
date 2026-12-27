module Model exposing
    ( Bounds
    , Drag
    , Guides
    , DragMode(..)
    , Editor
    , Forms
    , Frame
    , Handle(..)
    , Hover(..)
    , Model
    , Notice
    , NoticeKind(..)
    , NewLabel
    , Page(..)
    , Quick
    , QuickSettings
    , QuickSheet(..)
    , defaultQuickSettings
    , newQuick
    , quickOf
    , mapQuick
    , quickPrinter
    , quickMediaId
    , quickRequest
    , canQuickPrint
    , Size
    , StockDraft
    , emptyStockDraft
    , mapNewLabel
    , mapStockDraft
    , newLabelOf
    , stockDraftOf
    , applyDrag
    , beginDrag
    , boundsOf
    , selectionBounds
    , contentBoundsOf
    , inkBoundsOf
    , guidesAlong
    , noGuides
    , cursorFor
    , editingText
    , editorOf
    , formsOf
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
    , Run
    , newEditor
    , newRun
    , runOf
    , mapRun
    , selectedObject
    , snapObject
    , snapToGuides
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

    -- Printers found on this machine right now, as opposed to the ones this
    -- installation is configured to use. Both the editor and the settings page
    -- want them, so they are discovered once and held here.
    , devices : RemoteData (List Api.Device)
    , fonts : RemoteData (List Api.FontName)
    , page : Page
    , notice : Maybe Notice

    -- What this phone last chose on the quick print screen. Held here as well
    -- as on the screen so that leaving and coming back starts from the same
    -- choices, and written to localStorage whenever it changes.
    , quickSettings : QuickSettings
    }


type Page
    = Browsing (Maybe NewLabel)
    | Editing Editor
    | Printing Run
    | Settings Forms
    | QuickPrinting Quick


{-| The choices on the quick print screen that a phone remembers.

The printer is remembered by id. One that has since been removed falls back to
the first printer, see quickPrinter.

-}
type alias QuickSettings =
    { printerId : String
    , font : String
    , bold : Bool
    , margin : Types.Margin
    , wrap : Bool
    }


defaultQuickSettings : QuickSettings
defaultQuickSettings =
    { printerId = ""
    , font = ""
    , bold = True
    , margin = Types.MarginNormal
    , wrap = True
    }


{-| The quick print screen: type some text, print it as large as it goes.

Nothing here is a label. The server fits the text to the sticker on every
request and keeps nothing.

`seq` numbers changes. Every change takes the next number, and a debounced
request only goes out if no later change has superseded it.

At most one preview request is in flight. A change made while one is out is
`queued` and sent the moment the reply arrives, numbered as the latest change.
Replies therefore come back in the order they were asked for, so every reply is
newer than the picture on screen and is shown, even if typing has moved on:
the sticker keeps up with the typing at the pace the server can draw it.

-}
type alias Quick =
    { text : String
    , settings : QuickSettings
    , rotate : Bool

    -- Stock chosen while there is no printer to save it on. With a printer,
    -- the printer's own loaded stock is what counts.
    , mediaId : String
    , sheet : QuickSheet
    , preview : RemoteData Api.QuickPreview
    , seq : Int

    -- The number of the last request sent, whether or not it has returned.
    , sent : Int
    , inFlight : Bool
    , queued : Bool
    , printing : Bool
    }


{-| The list sliding up over the quick print screen, if any.
-}
type QuickSheet
    = NoSheet
    | StockSheet
    | FontSheet
    | PrinterSheet


newQuick : QuickSettings -> Quick
newQuick settings =
    { text = ""
    , settings = settings
    , rotate = False
    , mediaId = ""
    , sheet = NoSheet
    , preview = NotAsked
    , seq = 0
    , sent = 0
    , inFlight = False
    , queued = False
    , printing = False
    }


quickOf : Model -> Maybe Quick
quickOf model =
    case model.page of
        QuickPrinting quick ->
            Just quick

        _ ->
            Nothing


mapQuick : (Quick -> Quick) -> Model -> Model
mapQuick f model =
    case model.page of
        QuickPrinting quick ->
            { model | page = QuickPrinting (f quick) }

        _ ->
            model


{-| The printer quick prints go to: the one this phone chose, or the first.
-}
quickPrinter : List Printer -> QuickSettings -> Maybe Printer
quickPrinter printers settings =
    case List.filter (\p -> p.id == settings.printerId && p.id /= "") printers of
        chosen :: _ ->
            Just chosen

        [] ->
            printers |> List.filter (\p -> p.id /= "") |> List.head


{-| The stock the text is fitted to: what the printer is loaded with, or, when
it has none set or there is no printer, what was picked on this screen.
-}
quickMediaId : Maybe Printer -> Quick -> String
quickMediaId printer quick =
    case printer of
        Just p ->
            if p.mediaId /= "" then
                p.mediaId

            else
                quick.mediaId

        Nothing ->
            quick.mediaId


{-| The request for the current state, or nothing while no stock is known.
-}
quickRequest : List Printer -> Quick -> Maybe Api.QuickRequest
quickRequest printers quick =
    let
        printer =
            quickPrinter printers quick.settings

        mediaId =
            quickMediaId printer quick
    in
    if mediaId == "" then
        Nothing

    else
        Just
            { text = quick.text
            , font = quick.settings.font
            , bold = quick.settings.bold
            , wrap = quick.settings.wrap
            , rotate = quick.rotate
            , margin = quick.settings.margin
            , mediaId = mediaId
            , printerId = printer |> Maybe.map .id |> Maybe.withDefault ""
            }


{-| Whether Print can be pressed: a printer with stock set, something to
print, and no job already on its way.
-}
canQuickPrint : List Printer -> Quick -> Bool
canQuickPrint printers quick =
    case quickPrinter printers quick.settings of
        Just printer ->
            printer.mediaId
                /= ""
                && String.trim quick.text
                /= ""
                && not quick.printing

        Nothing ->
            False


{-| A label about to be printed.

Separate from the editor because printing is a different job from designing: it
fills the label's fields in rather than changing them, and it must not be able
to alter the document on its way to the printer.

-}
type alias Run =
    { label : Label
    , values : Dict String String
    , destination : Maybe Api.Destination
    , copies : String
    , printing : Bool

    -- The render, rather than an image URL, because the reply carries the
    -- footprint the renderer settled on for every object as well as the
    -- picture. That is what the pre-flight checks are made of: whether a
    -- symbol had to shrink, and whether what it shrank to can still be
    -- scanned, are not things the browser can work out for itself.
    , preview : RemoteData Api.Preview
    , rendering : Bool
    , renderPending : Bool
    }


newRun : Label -> Run
newRun label =
    { label = label
    , values = defaultParams label
    , destination = Nothing
    , copies = "1"
    , printing = False
    , preview = Loading
    , rendering = False
    , renderPending = False
    }


type NoticeKind
    = Info
    | Problem


type alias Notice =
    { kind : NoticeKind
    , message : String
    }


{-| The new label dialog.

What a label is printed on has to be decided before anything can be drawn on
it, so starting one is a choice of size rather than a blank page resized later.

-}
type alias NewLabel =
    { name : String
    , mediaId : String

    -- A size being defined from inside the dialog. What the label needs is
    -- often exactly the roll that has not been entered yet, and sending someone
    -- to settings to add it would lose the label they were starting.
    , custom : Maybe StockDraft
    }


{-| A label size being defined, held as typed.

The name is optional: most stock is called after its dimensions, and making
someone write "80x60mm" beside a width of 80 and a height of 60 is asking for
the same thing twice.

-}
type alias StockDraft =
    { name : String
    , width : String
    , height : String
    , gap : String
    , kind : Types.MediaKind
    }


emptyStockDraft : StockDraft
emptyStockDraft =
    { name = ""
    , width = ""
    , height = ""
    , gap = "3"
    , kind = Types.MediaGap
    }


{-| Half-typed input for the settings forms.

Fields are kept as strings until the user submits. Parsing on every keystroke
would fight them as they clear a number to type a new one.

-}
type alias Forms =
    { stock : Maybe StockDraft
    }


emptyForms : Forms
emptyForms =
    { stock = Nothing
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

    -- Which of the label's own guide lines the drag is currently sitting on.
    -- Drawn while it holds, so a centred object is visibly centred rather than
    -- centred by coincidence.
    , guides : Guides
    , saving : Bool
    , dirty : Bool

    -- A print asked for while there were unsaved changes. The printer works
    -- from the stored label, so the save has to land first; remembering the
    -- intent is what turns two presses into one.
    , printAfterSave : Bool
    , destination : Maybe Api.Destination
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
    Api.Size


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
    , guides = noGuides
    , saving = False
    , dirty = False
    , printAfterSave = False
    , destination = Nothing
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


runOf : Model -> Maybe Run
runOf model =
    case model.page of
        Printing run ->
            Just run

        _ ->
            Nothing


mapRun : (Run -> Run) -> Model -> Model
mapRun f model =
    case model.page of
        Printing run ->
            { model | page = Printing (f run) }

        _ ->
            model


formsOf : Model -> Maybe Forms
formsOf model =
    case model.page of
        Settings forms ->
            Just forms

        _ ->
            Nothing


newLabelOf : Model -> Maybe NewLabel
newLabelOf model =
    case model.page of
        Browsing dialog ->
            dialog

        _ ->
            Nothing


mapNewLabel : (NewLabel -> NewLabel) -> Model -> Model
mapNewLabel f model =
    case model.page of
        Browsing dialog ->
            { model | page = Browsing (Maybe.map f dialog) }

        _ ->
            model


{-| The size being defined on whichever screen is showing.
-}
stockDraftOf : Model -> Maybe StockDraft
stockDraftOf model =
    case model.page of
        Browsing dialog ->
            dialog |> Maybe.andThen .custom

        Settings forms ->
            forms.stock

        _ ->
            Nothing


mapStockDraft : (Maybe StockDraft -> Maybe StockDraft) -> Model -> Model
mapStockDraft f model =
    case model.page of
        Browsing _ ->
            mapNewLabel (\dialog -> { dialog | custom = f dialog.custom }) model

        Settings forms ->
            { model | page = Settings { forms | stock = f forms.stock } }

        _ ->
            model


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
            if Types.quarterTurned object.rotation then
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

    -- The box as drawn when the drag started, which is what the handles were
    -- placed against.
    , originBounds : Bounds

    -- The symbol's own extent when the drag started. Only differs from the box
    -- for a barcode or QR code with a frame around it, and that is exactly the
    -- case where dividing the box by the module size would give a module count
    -- the data never had.
    , originContent : Bounds
    }


beginDrag : Dict String Size -> Object -> DragMode -> Int -> Int -> Drag
beginDrag sizes object mode x y =
    { objectId = object.id
    , mode = mode
    , startX = x
    , startY = y
    , origin = object
    , originBounds = boundsOf sizes object
    , originContent = contentBoundsOf sizes object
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


{-| The rectangle the selection is drawn and grabbed by.

For most objects that is the box, because the box is the thing the user set and
the thing that governs how the contents are laid out inside it.

A barcode and a QR code are different: their box opens with a quiet zone the
specification requires, so an outline on the box floats a visible distance away
from the symbol and the handles sit out in white space. The selection hugs the
marks instead — always, including when the box is larger still. A box that
happens to be a few dots wider than its symbol is the normal state of affairs
rather than a deliberate reservation, so making the outline depend on which it
was would mean it hugged the symbol only occasionally, which is worse than
never.

-}
selectionBounds : Dict String Size -> Object -> Bounds
selectionBounds sizes object =
    if isContentSized object then
        inkBoundsOf sizes object

    else
        boundsOf sizes object


handlePositions : Dict String Size -> Object -> List ( Handle, Int, Int )
handlePositions sizes object =
    let
        b =
            selectionBounds sizes object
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
                resizeContent origin drag target

            else
                resizeBox origin target


{-| The symbol's own extent, ignoring any box put around it.

Only a barcode and a QR code have one that differs from their box. Recovering a
barcode's module count means dividing a width by the module size, and that only
holds for the symbol: a frame wider than the bars would give a count that was
never in the data.

-}
contentBoundsOf : Dict String Size -> Object -> Bounds
contentBoundsOf sizes object =
    let
        box =
            boundsOf sizes object
    in
    case Dict.get object.id sizes of
        Just size ->
            if size.contentW <= 0 || size.contentH <= 0 then
                box

            else
                { box | w = size.contentW, h = size.contentH }

        Nothing ->
            box


{-| Where an object's marks actually are, in label coordinates.

Everything that lines things up works on this rather than on the box. A barcode
whose box starts on a grid column has its first bar twenty dots further in,
because the specification requires a quiet zone there; a QR code's is four
modules; a line of text sits below the leading above its ascenders. Snapping
boxes to a grid therefore leaves the visible marks scattered, which is exactly
what it looks like.

An object that has not been rendered yet, or one that drew nothing at all, has
no ink to speak of and falls back to its box.

-}
inkBoundsOf : Dict String Size -> Object -> Bounds
inkBoundsOf sizes object =
    let
        box =
            boundsOf sizes object
    in
    case Dict.get object.id sizes of
        Just size ->
            if size.inkW <= 0 || size.inkH <= 0 then
                box

            else
                { x = object.x + size.inkX
                , y = object.y + size.inkY
                , w = size.inkW
                , h = size.inkH
                }

        Nothing ->
            box


{-| The label's own lines: its middle, and its thirds, on each axis.

Thirds as well as the middle because a label is usually laid out as bands — a
name, a code, a date — and the eye reads even thirds as deliberate in a way that
almost-even ones do not.

-}
type alias Guides =
    { vertical : Maybe Int
    , horizontal : Maybe Int
    }


noGuides : Guides
noGuides =
    { vertical = Nothing, horizontal = Nothing }


{-| Where the guide lines fall along one axis of a given length.
-}
guidesAlong : Int -> List Int
guidesAlong extent =
    [ extent // 3, extent // 2, extent * 2 // 3 ]


{-| How close a centre has to be to a guide before it takes hold, in dots.

Wide enough that the guide can be reached deliberately, narrow enough that an
object placed near the middle on purpose is not dragged onto it. Half a
millimetre at 203 dpi.

-}
guideTolerance : Int
guideTolerance =
    4


{-| Pull an object's centre onto a guide line it is already near.

This runs after the grid snap and overrides it, because landing on the middle is
a stronger intention than landing on a grid line; a grid step that happens not
to divide the label would otherwise make the centre unreachable.

The object is moved by the difference rather than assigned a position, and the
rectangle it works on is the ink rather than the box, so a barcode ends up
centred on its bars rather than on its bars plus a quiet zone.

-}
snapToGuides : Int -> Int -> Bounds -> Object -> ( Object, Guides )
snapToGuides labelWidth labelHeight ink object =
    let
        nearest extent centre =
            guidesAlong extent
                |> List.filter (\guide -> abs (guide - centre) <= guideTolerance)
                |> List.sortBy (\guide -> abs (guide - centre))
                |> List.head

        centreX =
            ink.x + ink.w // 2

        centreY =
            ink.y + ink.h // 2

        vertical =
            nearest labelWidth centreX

        horizontal =
            nearest labelHeight centreY
    in
    ( { object
        | x = object.x + Maybe.withDefault centreX vertical - centreX
        , y = object.y + Maybe.withDefault centreY horizontal - centreY
      }
    , { vertical = vertical, horizontal = horizontal }
    )


{-| Round an object's box onto the grid.

Only the leading edge and the extent are snapped, and both to the same grid, so
two objects snapped to the same step line up exactly rather than nearly. A
content-sized object keeps its width and height, which belong to its data rather
than to the box the user drew.

The grid is in millimetres and the document is in dots, so the step is computed
once per call and never below one dot — a grid finer than the print resolution
would only pretend to place things it cannot.

-}
snapObject : Float -> Int -> Bounds -> Object -> Object
snapObject gridMm dpi ink object =
    let
        step =
            max 1 (round (gridMm * toFloat dpi / 25.4))

        to n =
            (n + step // 2) // step * step

        -- The grid is where the marks go, so the object moves by whatever it
        -- takes to put its ink there rather than its box.
        shiftX =
            to ink.x - ink.x

        shiftY =
            to ink.y - ink.y
    in
    if isContentSized object then
        { object | x = object.x + shiftX, y = object.y + shiftY }

    else
        { object
            | x = object.x + shiftX
            , y = object.y + shiftY
            , w = max minSize (to object.w)
            , h = max minSize (to object.h)
        }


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
    if Types.quarterTurned origin.rotation then
        { origin | x = target.x, y = target.y, w = target.h, h = target.w }

    else
        { origin | x = target.x, y = target.y, w = target.w, h = target.h }


{-| Apply a target rectangle to a barcode or QR code.

A symbol's extent is a whole number of modules — the quiet zone included, which
is why it scales with them — so the only thing a resize can change is how many
dots each module takes. Dividing the symbol's own rendered width by its module
size recovers the count, and the dragged width then gives the largest module
size that fits inside it.

The box comes out exactly equal to the symbol rather than to what was dragged.
Anything else leaves dead space: the module count is in the hundreds for a
linear barcode, so one module step is over a centimetre, and a box that kept the
dragged width would sit up to that much wider than the bars inside it. Reserved
space is something to ask for in the size fields, where it can be stated, rather
than something a drag leaves behind.

Rounding down keeps the drag monotonic. Dragging out never makes a code smaller
and dragging in never makes it larger, which sounds obvious but was not true of
an earlier version that solved for the marks and then snapped the box to the
symbol: a box carrying slack collapsed onto its symbol on the first drag, so
pulling a corner outwards made the object jump inwards.

-}
resizeContent : Object -> Drag -> Bounds -> Object
resizeContent origin drag target =
    let
        moduleDots =
            max 1 (moduleDotsOf origin.props)

        -- The module count, which the data fixes and no drag can change.
        modules =
            max 1 (drag.originContent.w // moduleDots)
    in
    case origin.props of
        Qr data ->
            -- A QR code is square, so the tighter of the two dimensions decides
            -- the module size and both sides come out equal.
            let
                fitted =
                    moduleDotsFor (min target.w target.h) modules

                extent =
                    modules * fitted
            in
            { origin
                | x = target.x
                , y = target.y
                , w = extent
                , h = extent
                , props = Qr { data | moduleDots = fitted }
            }

        Barcode data ->
            -- A linear barcode's height is a real input, so it follows the drag
            -- directly; only the width goes through the module size.
            let
                fitted =
                    moduleDotsFor target.w modules
            in
            { origin
                | x = target.x
                , y = target.y
                , w = modules * fitted
                , h = max minSize target.h
                , props = Barcode { data | moduleDots = fitted }
            }

        _ ->
            origin


{-| How many modules wide a symbol is, recovered from what it rendered as.

The quiet zone is included, because it is specified in modules and scales with
them, so dividing the whole rendered width by the module size gives a count that
the same arithmetic will turn back into the same width.

-}
moduleCount : Int -> Props -> Int
moduleCount renderedWidth props =
    max 1 (renderedWidth // max 1 (moduleDotsOf props))


moduleDotsOf : Props -> Int
moduleDotsOf props =
    case props of
        Qr data ->
            data.moduleDots

        Barcode data ->
            data.moduleDots

        _ ->
            1


{-| The largest module size that fits a target width.

Rounded down rather than to nearest. Overshooting means the symbol no longer
fits the box the same drag just set, and the renderer resolves that by shrinking
the module size again — so a drag that rounded up would oscillate between two
sizes as the pointer moved.

Capped at ten dots because that is the widest module the printer's own barcode
commands accept, and anything wider spends label area without becoming easier to
scan.

-}
moduleDotsFor : Int -> Int -> Int
moduleDotsFor targetWidth modules =
    clamp 1 10 (targetWidth // max 1 modules)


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
