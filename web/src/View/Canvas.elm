module View.Canvas exposing (view)

{-| The editing surface.

Three layers sit on top of each other, all the same size:

1.  The preview: a stack of `<img>` frames of the server's render. This is the
    authoritative picture — the same bitmap the printer receives — so it is
    never redrawn client-side and never approximated. Frames stack rather than
    swap so the previous one stays visible until its replacement has decoded.
2.  An SVG overlay carrying the selection outline and resize handles. It is
    purely decorative and receives no pointer events.
3.  A transparent surface that receives every pointer event.
4.  While a text object is being edited, a textarea over that object.

Putting all input on one element means there is a single coordinate system to
reason about. Hit-testing happens in Elm against the model, which is both
deterministic and testable, rather than relying on how a given browser reports
pointer offsets against nested SVG nodes.

-}

import Html exposing (Html, div, img, text, textarea)
import Html.Attributes as Attr exposing (class, classList, style)
import Html.Events exposing (on, onInput)
import Html.Keyed as Keyed
import Dict
import Json.Decode as D
import Model exposing (Editor, Handle(..))
import Svg exposing (Svg)
import Svg.Attributes as SvgAttr
import Types exposing (Object)
import Update exposing (Msg(..))


view : Editor -> Html Msg
view editor =
    let
        label =
            editor.label

        pixelWidth =
            label.widthDots * editor.scale

        pixelHeight =
            label.heightDots * editor.scale
    in
    div [ class "canvas-scroll", Attr.id Update.canvasViewportId ]
        [ div
            -- The rotated stage occupies a different box than it draws in, so
            -- a wrapper of the turned size holds the space and keeps the
            -- scroll area honest.
            [ class "canvas-rotator"
            , style "width" (px (viewedWidth editor pixelWidth pixelHeight))
            , style "height" (px (viewedHeight editor pixelWidth pixelHeight))
            ]
            [ div
                [ class "canvas-stage"
                , style "width" (px pixelWidth)
                , style "height" (px pixelHeight)
                , style "transform" (stageTransform editor pixelWidth pixelHeight)
                ]
                [ frames editor
                , overlay editor
                , pointerSurface editor
                , inlineEditor editor
                ]
            ]
        ]


{-| The box the turned stage occupies.
-}
viewedWidth : Editor -> Int -> Int -> Int
viewedWidth editor w h =
    if Types.swapsAxes editor.viewRotation then
        h

    else
        w


viewedHeight : Editor -> Int -> Int -> Int
viewedHeight editor w h =
    if Types.swapsAxes editor.viewRotation then
        w

    else
        h


{-| Turn the stage about its own top-left, then push it back into place.

Rotating about the centre would be simpler to write and harder to reason about,
because the offset then depends on the aspect ratio. This way the translation is
just the size of the side that ended up leading.

-}
stageTransform : Editor -> Int -> Int -> String
stageTransform editor w h =
    let
        rotate =
            "rotate(" ++ String.fromInt (Types.rotationToInt editor.viewRotation) ++ "deg)"
    in
    case editor.viewRotation of
        Types.Rotate0 ->
            "none"

        Types.Rotate90 ->
            "translate(" ++ px h ++ ", 0) " ++ rotate

        Types.Rotate180 ->
            "translate(" ++ px w ++ ", " ++ px h ++ ") " ++ rotate

        Types.Rotate270 ->
            "translate(0, " ++ px w ++ ") " ++ rotate


{-| The rendered frames, oldest first.

Keyed by image so the virtual DOM keeps each element rather than reusing one and
retargeting its source, which would defeat the whole point: the old picture has
to stay on screen until the new one has decoded.

-}
frames : Editor -> Html Msg
frames editor =
    Keyed.node "div"
        [ class "canvas-frames" ]
        (List.map frame editor.frames)


frame : Model.Frame -> ( String, Html Msg )
frame f =
    ( f.png
    , img
        [ classList [ ( "canvas-preview", True ), ( "is-loading", not f.loaded ) ]
        , Attr.src f.png
        , Attr.alt "Label preview"
        , on "load" (D.succeed (FrameLoaded f.png))
        ]
        []
    )


{-| The selection outline and handles.

The overlay uses a viewBox in label dots, so everything in it is expressed in
the same units as the document and nothing has to be scaled by hand.

-}
overlay : Editor -> Svg Msg
overlay editor =
    Svg.svg
        [ SvgAttr.class
            (if editor.drag == Nothing then
                "canvas-overlay"

             else
                "canvas-overlay is-placing"
            )
        , SvgAttr.viewBox ("0 0 " ++ String.fromInt editor.label.widthDots ++ " " ++ String.fromInt editor.label.heightDots)
        , SvgAttr.preserveAspectRatio "none"
        ]
        (grid editor
            ++ List.concatMap (objectDecoration editor) editor.label.objects
            ++ activeGuides editor
        )


{-| The layer that says where things will land.

Three weights, because they are three different promises. The dots are the grid
a drag rounds onto. The pale lines are the label's own thirds and middle, which
a centre snaps to when it comes near. The accent line only appears while a drag
is actually sitting on one, which is the difference between "you could centre
this here" and "this is centred".

The whole layer sits on top of the artwork, because the artwork is an opaque
white bitmap and there is no under to be on. So it stays faint until a drag
starts and then comes forward: while something is being placed the grid is the
information, and the rest of the time it is dots on somebody's label.

The dots are one tiled pattern rather than a few thousand circles: a 50 by 40
millimetre label at a one millimetre grid has two thousand of them, and drawing
that many elements on every pointer move is felt.

-}
grid : Editor -> List (Svg Msg)
grid editor =
    if not editor.snap then
        []

    else
        let
            step =
                max 1 (round (editor.gridMm * toFloat editor.label.dpi / 25.4))

            label =
                editor.label
        in
        [ Svg.defs []
            [ Svg.pattern
                [ SvgAttr.id gridPatternId
                , SvgAttr.width (String.fromInt step)
                , SvgAttr.height (String.fromInt step)
                , SvgAttr.patternUnits "userSpaceOnUse"
                ]
                [ Svg.circle
                    [ SvgAttr.class "grid-dot"
                    , SvgAttr.cx "0"
                    , SvgAttr.cy "0"
                    , SvgAttr.r (String.fromFloat (gridDotRadius editor))
                    ]
                    []
                ]
            ]
        , Svg.rect
            [ SvgAttr.x "0"
            , SvgAttr.y "0"
            , SvgAttr.width (String.fromInt label.widthDots)
            , SvgAttr.height (String.fromInt label.heightDots)
            , SvgAttr.fill ("url(#" ++ gridPatternId ++ ")")
            ]
            []
        ]
            ++ List.map (guideLine "guide-line" Vertical label.heightDots) (Model.guidesAlong label.widthDots)
            ++ List.map (guideLine "guide-line" Horizontal label.widthDots) (Model.guidesAlong label.heightDots)


{-| A dot has to stay visible without becoming a blob.

The overlay's coordinates are printer dots stretched to the zoom, so a fixed
radius grows with the magnification. Dividing it back out keeps the dot about
the same size on screen at every zoom, which is what makes the grid readable at
2x and not a field of discs at 8x.

-}
gridDotRadius : Editor -> Float
gridDotRadius editor =
    max 0.35 (1.1 / toFloat editor.scale)


gridPatternId : String
gridPatternId =
    "snap-grid"


type Axis
    = Vertical
    | Horizontal


guideLine : String -> Axis -> Int -> Int -> Svg Msg
guideLine className axis extent at =
    let
        ( x1, y1, ( x2, y2 ) ) =
            case axis of
                Vertical ->
                    ( at, 0, ( at, extent ) )

                Horizontal ->
                    ( 0, at, ( extent, at ) )
    in
    Svg.line
        [ SvgAttr.class className
        , SvgAttr.x1 (String.fromInt x1)
        , SvgAttr.y1 (String.fromInt y1)
        , SvgAttr.x2 (String.fromInt x2)
        , SvgAttr.y2 (String.fromInt y2)
        ]
        []


{-| The guide the drag is on right now, drawn over everything else.
-}
activeGuides : Editor -> List (Svg Msg)
activeGuides editor =
    let
        label =
            editor.label
    in
    List.filterMap identity
        [ Maybe.map (guideLine "guide-line guide-active" Vertical label.heightDots) editor.guides.vertical
        , Maybe.map (guideLine "guide-line guide-active" Horizontal label.widthDots) editor.guides.horizontal
        ]


objectDecoration : Editor -> Object -> List (Svg Msg)
objectDecoration editor object =
    let
        b =
            Model.selectionBounds editor.sizes object

        isSelected =
            editor.selected == Just object.id

        outline =
            Svg.rect
                [ SvgAttr.class
                    (if isSelected then
                        "object-outline object-outline-selected"

                     else
                        "object-outline"
                    )
                , SvgAttr.x (String.fromInt b.x)
                , SvgAttr.y (String.fromInt b.y)
                , SvgAttr.width (String.fromInt b.w)
                , SvgAttr.height (String.fromInt b.h)
                ]
                []
    in
    if object.hidden then
        []

    else if isSelected then
        reservedBox editor object
            ++ (outline :: List.map (handle editor) (Model.handlePositions editor.sizes object))

    else
        [ outline ]


{-| The space a code has been given, when that is more than it needs.

The selection hugs the symbol, which is what someone is looking at and aiming
for. But a code with a box larger than itself has that space reserved on
purpose — it is the room kept for a longer value at print time — and reserved
space that cannot be seen is reserved space nobody remembers setting. So it is
drawn behind the selection, fainter, as the outline the object actually occupies.

-}
reservedBox : Editor -> Object -> List (Svg Msg)
reservedBox editor object =
    let
        box =
            Model.boundsOf editor.sizes object
    in
    if box == Model.selectionBounds editor.sizes object then
        []

    else
        [ Svg.rect
            [ SvgAttr.class "object-reserved"
            , SvgAttr.x (String.fromInt box.x)
            , SvgAttr.y (String.fromInt box.y)
            , SvgAttr.width (String.fromInt box.w)
            , SvgAttr.height (String.fromInt box.h)
            ]
            []
        ]


handle : Editor -> ( Handle, Int, Int ) -> Svg Msg
handle editor ( _, x, y ) =
    let
        size =
            Model.handleSize editor.scale
    in
    Svg.rect
        [ SvgAttr.class "object-handle"
        , SvgAttr.x (String.fromInt (x - size // 2))
        , SvgAttr.y (String.fromInt (y - size // 2))
        , SvgAttr.width (String.fromInt size)
        , SvgAttr.height (String.fromInt size)
        ]
        []


{-| The transparent layer that receives pointer events.
-}
pointerSurface : Editor -> Html Msg
pointerSurface editor =
    div
        [ class "canvas-input"

        -- The cursor is set from the same hit test the press will use, so it
        -- never promises an operation that a click would not perform.
        , style "cursor" (Model.cursorFor editor)
        -- Pointer events rather than mouse events, so a finger drags an
        -- object on a phone the same way a mouse does on a desk. Mouse events
        -- alone let a tap select and nothing else.
        , on "pointerdown" (pointerDecoder editor.scale PointerDown)
        , on "pointermove" (movePointerDecoder editor.scale)
        , on "pointerup" (D.succeed PointerUp)

        -- A drag that ends outside the canvas must still end. Without this the
        -- object would keep following the pointer after the button came up.
        -- A touch the browser takes over, to scroll or zoom, is cancelled
        -- rather than ended, and is the same thing here.
        , on "pointerleave" (D.succeed PointerLeave)
        , on "pointercancel" (D.succeed PointerLeave)

        -- Double click rather than single: a single click has to stay
        -- available for selecting and for starting a drag.
        , on "dblclick" (pointerDecoder editor.scale (\x y -> EditTextAt x y))
        ]
        []


{-| A text box positioned over the object being edited.

The box shows the text in an approximation of the real face, because the browser
cannot render the printer's own output. That is acceptable here: the label
underneath keeps re-rendering as the user types, so the authoritative picture is
never more than a moment behind and appears in full the instant the box closes.

-}
inlineEditor : Editor -> Html Msg
inlineEditor editor =
    case Model.editingText editor of
        Nothing ->
            text ""

        Just ( object, data ) ->
            let
                b =
                    Model.boundsOf editor.sizes object

                scale =
                    toFloat editor.scale

                -- The size the renderer settled on, not the one asked for:
                -- with shrink-to-fit those differ, and setting the box at the
                -- requested size overflows a box the label has no trouble with.
                metrics =
                    Dict.get object.id editor.textMetrics

                sizePt =
                    metrics |> Maybe.map .sizePt |> Maybe.withDefault data.sizePt

                -- Points to dots at the label's resolution, then dots to pixels.
                fontPx =
                    sizePt * toFloat editor.label.dpi / 72 * scale

                lineHeightPx =
                    metrics
                        |> Maybe.map (\m -> toFloat m.lineHeightDots * scale)
                        |> Maybe.withDefault (fontPx * 1.2)
            in
            textarea
                [ class "canvas-editor"
                , Attr.id inlineEditorId
                , Attr.value data.content
                , Attr.attribute "autofocus" ""
                , style "left" (px (round (toFloat b.x * scale)))
                , style "top" (px (round (toFloat b.y * scale)))
                , style "width" (px (round (toFloat b.w * scale)))
                , style "height" (px (round (toFloat b.h * scale)))
                , style "font-size" (String.fromFloat fontPx ++ "px")
                , style "line-height" (String.fromFloat lineHeightPx ++ "px")
                , style "font-family" (browserFont data.font)
                , style "font-weight"
                    (if data.bold then
                        "700"

                     else
                        "400"
                    )
                , style "font-style"
                    (if data.italic then
                        "italic"

                     else
                        "normal"
                    )
                , style "text-align" (Types.alignToString data.align)
                , onInput SetEditingText
                , on "blur" (D.succeed StopEditing)

                -- Escape leaves the box. The text is already committed, so
                -- this closes rather than reverts.
                , on "keydown" (D.map escapeToStop (D.field "key" D.string))
                ]
                []


{-| The label's own font, as the browser now has it.

The server serves every face it can render as a web font, so the edit box is
set in the same family, weight and size the renderer will use. The two will
never look identical — the browser antialiases and the printer has one bit per
dot — but they share metrics, so a line wraps in the same place and text that
fits the box on screen fits it on the label.

The generic fallback only matters for the moment before the font arrives, and
for a label referring to a family this build no longer has.

-}
browserFont : String -> String
browserFont family =
    "\"" ++ family ++ "\", " ++ fallbackFor family


fallbackFor : String -> String
fallbackFor family =
    if String.contains "mono" family || String.contains "code" family || String.contains "ocr" family then
        "ui-monospace, monospace"

    else if String.contains "serif" family || String.contains "baskerville" family || String.contains "tinos" family then
        "serif"

    else
        "system-ui, sans-serif"


inlineEditorId : String
inlineEditorId =
    "canvas-text-editor"


escapeToStop : String -> Msg
escapeToStop key =
    if key == "Escape" then
        StopEditing

    else
        NoOp


{-| Read a pointer position and convert it to label dots.

offsetX and offsetY are relative to this element's own padding box, and this
element covers exactly the label, so the conversion is one division. That is
the whole reason input lives on a single plain div rather than on the SVG.

-}
pointerDecoder : Int -> (Int -> Int -> Msg) -> D.Decoder Msg
pointerDecoder scale toMsg =
    D.map2 (\x y -> toMsg (x // scale) (y // scale))
        (D.map round (D.field "offsetX" D.float))
        (D.map round (D.field "offsetY" D.float))


{-| Movement also carries the Alt key, which suppresses snapping while held.
-}
movePointerDecoder : Int -> D.Decoder Msg
movePointerDecoder scale =
    D.map3 (\x y alt -> PointerMove (x // scale) (y // scale) alt)
        (D.map round (D.field "offsetX" D.float))
        (D.map round (D.field "offsetY" D.float))
        (D.field "altKey" D.bool)


px : Int -> String
px n =
    String.fromInt n ++ "px"
