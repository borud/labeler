module View.Components.StatusBar exposing (view)

{-| The strip under the canvas: how things land, and how big they look.

Snapping and zoom sit together because they are the two settings that change
what the canvas does without changing the label. Neither belongs in the
properties bar, which is about the selected object, nor in the bar at the top,
which is about the document.

-}

import Html exposing (Html, button, div, option, select, span, text)
import Html.Attributes as Attr exposing (class, classList, title, value)
import Html.Events exposing (onClick, onInput)
import Model exposing (Editor)
import Types
import Update exposing (Msg(..))


view : Editor -> Html Msg
view editor =
    div [ class "statusbar" ]
        [ snapToggle editor
        , gridChoice editor
        , pointerReadout editor
        , div [ class "statusbar-spacer" ] []
        , zoom editor
        ]


snapToggle : Editor -> Html Msg
snapToggle editor =
    button
        [ classList [ ( "snap-toggle", True ), ( "is-on", editor.snap ) ]
        , onClick ToggleSnap
        , title "Snap to the grid while dragging. Hold Alt to bypass it for one move."
        ]
        [ span [ class "snap-mark" ] [ text "#" ]
        , span []
            [ text
                (if editor.snap then
                    "On"

                 else
                    "Off"
                )
            ]
        ]


gridChoice : Editor -> Html Msg
gridChoice editor =
    div [ class "status-field" ]
        [ span [ class "status-label" ] [ text "Grid" ]
        , select
            [ class "select select-narrow"
            , Attr.attribute "aria-label" "Grid step"
            , onInput SetGrid
            ]
            (List.map (gridOption editor.gridMm) [ 0.5, 1, 2, 5 ])
        ]


gridOption : Float -> Float -> Html Msg
gridOption current mm =
    option
        [ value (String.fromFloat mm), Attr.selected (mm == current) ]
        [ text (String.fromFloat mm ++ " mm") ]


{-| Where the pointer is on the label.

Shown in millimetres to one decimal, which is finer than the eye places things
and coarser than the dot grid, so it reads as a position rather than as noise.
The space it takes is reserved whether or not the pointer is over the canvas,
because a readout that appears and disappears drags the zoom controls sideways.

-}
pointerReadout : Editor -> Html Msg
pointerReadout editor =
    let
        dpi =
            editor.label.dpi

        mm dots =
            String.fromFloat (toFloat (round (Types.dotsToMm dots dpi * 10)) / 10)
    in
    div [ class "status-readout numeric" ]
        [ case editor.pointer of
            Just ( x, y ) ->
                text ("X " ++ mm x ++ "  Y " ++ mm y ++ " mm")

            Nothing ->
                text ""
        ]


zoom : Editor -> Html Msg
zoom editor =
    div [ class "zoom" ]
        [ button
            [ class "zoom-step"
            , onClick (ZoomBy -1)
            , Attr.disabled (editor.scale <= 1)
            , title "Zoom out"
            ]
            [ text "−" ]
        , span [ class "zoom-level numeric" ] [ text (String.fromInt (editor.scale * 100) ++ "%") ]
        , button
            [ class "zoom-step"
            , onClick (ZoomBy 1)
            , Attr.disabled (editor.scale >= 16)
            , title "Zoom in"
            ]
            [ text "+" ]
        , button [ class "zoom-fit", onClick ZoomFit, title "Fit the label to the window" ] [ text "Fit" ]
        ]
