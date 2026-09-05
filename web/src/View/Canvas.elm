module View.Canvas exposing (view)

{-| The editing surface.

Three layers sit on top of each other, all the same size:

1.  The preview, an `<img>` of the server's render. This is the authoritative
    picture — the same bitmap the printer receives — so it is never redrawn
    client-side and never approximated.
2.  An SVG overlay carrying the selection outline and resize handles. It is
    purely decorative and receives no pointer events.
3.  A transparent surface that receives every pointer event.

Putting all input on one element means there is a single coordinate system to
reason about. Hit-testing happens in Elm against the model, which is both
deterministic and testable, rather than relying on how a given browser reports
pointer offsets against nested SVG nodes.

-}

import Api
import Html exposing (Html, div, img)
import Html.Attributes as Attr exposing (class, style)
import Html.Events exposing (on)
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
    div [ class "canvas-scroll" ]
        [ div
            [ class "canvas-stage"
            , style "width" (px pixelWidth)
            , style "height" (px pixelHeight)
            ]
            [ img
                [ class "canvas-preview"
                , Attr.src (Api.previewUrl label.id editor.scale editor.previewNonce)
                , Attr.alt "Label preview"
                , Attr.width pixelWidth
                , Attr.height pixelHeight
                ]
                []
            , overlay editor
            , pointerSurface editor
            ]
        ]


{-| The selection outline and handles.

The overlay uses a viewBox in label dots, so everything in it is expressed in
the same units as the document and nothing has to be scaled by hand.

-}
overlay : Editor -> Svg Msg
overlay editor =
    Svg.svg
        [ SvgAttr.class "canvas-overlay"
        , SvgAttr.viewBox ("0 0 " ++ String.fromInt editor.label.widthDots ++ " " ++ String.fromInt editor.label.heightDots)
        , SvgAttr.preserveAspectRatio "none"
        ]
        (List.concatMap (objectDecoration editor) editor.label.objects)


objectDecoration : Editor -> Object -> List (Svg Msg)
objectDecoration editor object =
    let
        b =
            Model.boundsOf object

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
        outline :: List.map (handle editor) (Model.handlePositions object)

    else
        [ outline ]


handle : Editor -> ( Handle, Int, Int ) -> Svg Msg
handle editor ( _, x, y ) =
    let
        size =
            Model.handleSize
    in
    Svg.rect
        [ SvgAttr.class "object-handle"
        , SvgAttr.x (String.fromInt (x - size // 2))
        , SvgAttr.y (String.fromInt (y - size // 2))
        , SvgAttr.width (String.fromInt size)
        , SvgAttr.height (String.fromInt size)

        -- The stroke is in label dots like everything else in the viewBox, so
        -- it has to shrink as the view magnifies or it swamps the handle.
        , SvgAttr.strokeWidth (String.fromFloat (2 / toFloat editor.scale))
        ]
        []


{-| The transparent layer that receives pointer events.
-}
pointerSurface : Editor -> Html Msg
pointerSurface editor =
    div
        [ class "canvas-input"
        , on "mousedown" (pointerDecoder editor.scale PointerDown)
        , on "mousemove" (pointerDecoder editor.scale PointerMove)
        , on "mouseup" (D.succeed PointerUp)

        -- A drag that ends outside the canvas must still end. Without this the
        -- object would keep following the pointer after the button came up.
        , on "mouseleave" (D.succeed PointerUp)
        ]
        []


{-| Read a mouse position and convert it to label dots.

offsetX and offsetY are relative to this element's own padding box, and this
element covers exactly the label, so the conversion is one division. That is
the whole reason input lives on a single plain div rather than on the SVG.

-}
pointerDecoder : Int -> (Int -> Int -> Msg) -> D.Decoder Msg
pointerDecoder scale toMsg =
    D.map2 (\x y -> toMsg (x // scale) (y // scale))
        (D.map round (D.field "offsetX" D.float))
        (D.map round (D.field "offsetY" D.float))


px : Int -> String
px n =
    String.fromInt n ++ "px"
