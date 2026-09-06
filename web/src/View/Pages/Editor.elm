module View.Pages.Editor exposing (view)

{-| The label editor.

Five zones, and none of them move:

    app bar          identity, navigation, the document's name and its state
    properties bar   the selected object, at a fixed height
    rail             what can be added, and what is already there
    canvas           the label, with a status strip under it
    print panel      where it goes

The fixed height of the properties bar is the load-bearing decision. Selecting a
different object changes what is in it and never how tall it is, so the canvas
underneath stays exactly where it was and clicking one object after another does
not turn into aiming at a moving target.

-}

import Html exposing (Html, div, input, span, text)
import Html.Attributes as Attr exposing (class, classList, title, value)
import Html.Events exposing (onClick, onInput)
import Model exposing (Editor, Model)
import Types
import Update exposing (Msg(..))
import View.Canvas as Canvas
import View.Components.AppBar as AppBar
import View.Components.Icons as Icons
import View.Components.PrintPanel as PrintPanel
import View.Components.Properties as Properties
import View.Components.Rail as Rail
import View.Components.StatusBar as StatusBar


view : Model -> Editor -> Html Msg
view model editor =
    div [ class "editor" ]
        [ AppBar.view model (documentBar editor)
        , Properties.view model editor
        , div [ class "editor-body" ]
            [ div [ class "zone-rail" ] [ Rail.view editor ]
            , div [ class "zone-canvas" ]
                [ caption editor
                , Canvas.view editor
                , StatusBar.view editor
                ]
            , div [ class "zone-panel" ] [ PrintPanel.view model editor ]
            ]
        ]



-- THE DOCUMENT'S HALF OF THE APP BAR


documentBar : Editor -> List (Html Msg)
documentBar editor =
    [ input
        [ class "document-name"
        , value editor.label.name
        , onInput SetLabelName
        , Attr.attribute "aria-label" "Label name"
        ]
        []
    , templateBadge editor
    , savedState editor
    , div [ class "appbar-spacer" ] []
    , viewRotationButton editor
    , saveButton editor
    ]


{-| A label with declared fields prints differently every time, which is worth
saying on the label's own name rather than three panels away.
-}
templateBadge : Editor -> Html Msg
templateBadge editor =
    if editor.label.isTemplate then
        span [ class "badge", title "This label has fields that are filled in at print time." ]
            [ text "Template" ]

    else
        text ""


{-| Whether what is on screen is what is stored.

The dot carries the state and the words explain it. Colour alone would not:
saved and unsaved are the two states someone checks at a glance before closing
the tab.

-}
savedState : Editor -> Html Msg
savedState editor =
    div [ classList [ ( "saved-state", True ), ( "is-dirty", editor.dirty ) ] ]
        [ span [ class "saved-dot" ] []
        , text
            (if editor.saving then
                "Saving…"

             else if editor.dirty then
                "Unsaved changes"

             else
                "Saved"
            )
        ]


saveButton : Editor -> Html Msg
saveButton editor =
    Html.button
        [ classList [ ( "button", True ), ( "button-primary", editor.dirty ) ]
        , onClick Save
        , Attr.disabled (editor.saving || not editor.dirty)
        ]
        [ text "Save" ]


{-| Turn the canvas on screen without touching the label.

A long label is wide and short, and looking at it upright uses the screen far
better than looking at it the way it comes out of the printer. Nothing about the
document or the print changes, which is why this is next to the view controls
and not among the object ones.

-}
viewRotationButton : Editor -> Html Msg
viewRotationButton editor =
    Html.button
        [ classList
            [ ( "icon-button", True )
            , ( "is-active", editor.viewRotation /= Types.Rotate0 )
            ]
        , onClick RotateView
        , title "Turn the view. The label and the print are unchanged."
        , Attr.attribute "aria-label" "Turn the view"
        ]
        [ Icons.rotateView ]



-- OVER THE CANVAS


{-| What is being printed on, and at what resolution.

Both halves answer questions that come up while laying a label out — whether
there is room, and whether a detail will survive the dot grid — and neither is
worth a panel of its own.

-}
caption : Editor -> Html Msg
caption editor =
    let
        label =
            editor.label

        mm dots =
            String.fromFloat (toFloat (round (Types.dotsToMm dots label.dpi * 10)) / 10)
    in
    div [ class "canvas-caption" ]
        [ span [] [ text (mm label.widthDots ++ " × " ++ mm label.heightDots ++ " mm") ]
        , span [ class "numeric" ]
            [ text
                (String.fromInt label.widthDots
                    ++ " × "
                    ++ String.fromInt label.heightDots
                    ++ " dots · "
                    ++ String.fromInt label.dpi
                    ++ " dpi"
                )
            ]
        ]
