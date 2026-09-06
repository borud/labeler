module View.Pages.Editor exposing (view)

{-| The label editor.

The layout is fixed on purpose: toolbar, then a properties bar of constant
height, then the three columns. Nothing moves when the selection changes, so
comparing two objects does not turn into chasing controls around the page.

-}

import Html exposing (Html, button, div, input, option, select, span, text)
import Html.Attributes as Attr exposing (class, classList, disabled, selected, title, value)
import Html.Events exposing (onClick, onInput)
import Model exposing (Editor, Model)
import Svg exposing (Svg)
import Types exposing (Props(..))
import Update exposing (Msg(..))
import View.Canvas as Canvas
import View.Components.Icons as Icons
import View.Components.Layers as Layers
import View.Components.PrintPanel as PrintPanel
import View.Components.Properties as Properties


view : Model -> Editor -> Html Msg
view model editor =
    div [ class "editor" ]
        [ toolbar editor
        , Properties.view model editor
        , div [ class "editor-body" ]
            [ div [ class "editor-sidebar" ] [ Layers.view editor ]
            , Canvas.view editor
            , div [ class "editor-sidebar editor-print" ] [ PrintPanel.view model editor ]
            ]
        ]


toolbar : Editor -> Html Msg
toolbar editor =
    div [ class "toolbar" ]
        [ button [ class "button", onClick CloseEditor ] [ text "← Labels" ]
        , input
            [ class "label-name-input"
            , value editor.label.name
            , onInput SetLabelName
            , Attr.attribute "aria-label" "Label name"
            ]
            []
        , div [ class "toolbar-group" ] (List.map addButton newObjects)
        , div [ class "toolbar-sep" ] []
        , div [ class "toolbar-group" ]
            [ toolButton Icons.rotate "Rotate" RotateSelected (editor.selected == Nothing)
            , toolButton Icons.raise "Raise" RaiseSelected (editor.selected == Nothing)
            , toolButton Icons.lower "Lower" LowerSelected (editor.selected == Nothing)
            , dangerButton Icons.delete "Delete" DeleteSelected (editor.selected == Nothing)
            ]
        , div [ class "toolbar-sep" ] []
        , div [ class "toolbar-group" ]
            [ zoom editor
            , viewRotationButton editor
            ]
        , div [ class "toolbar-spacer" ] []
        , saveButton editor
        ]


{-| A toolbar button: an icon with its name underneath.

The name is not a tooltip. A tooltip only helps someone who already suspects
what the icon does, and these are drawn small enough that several of them are
guessable at best.

-}
toolButton : Svg Msg -> String -> Msg -> Bool -> Html Msg
toolButton glyph name msg isDisabled =
    button
        [ class "tool", onClick msg, disabled isDisabled, title name ]
        [ glyph, span [ class "tool-label" ] [ text name ] ]


dangerButton : Svg Msg -> String -> Msg -> Bool -> Html Msg
dangerButton glyph name msg isDisabled =
    button
        [ class "tool tool-danger", onClick msg, disabled isDisabled, title name ]
        [ glyph, span [ class "tool-label" ] [ text name ] ]


saveButton : Editor -> Html Msg
saveButton editor =
    button
        [ classList [ ( "tool", True ), ( "tool-primary", True ), ( "is-dirty", editor.dirty ) ]
        , onClick Save
        , disabled editor.saving
        ]
        [ Icons.save
        , span [ class "tool-label" ]
            [ text
                (if editor.saving then
                    "Saving…"

                 else if editor.dirty then
                    "Save •"

                 else
                    "Saved"
                )
            ]
        ]


{-| The palette of objects that can be added, with sensible starting values.
-}
newObjects : List ( String, Svg Msg, Props )
newObjects =
    [ ( "Text"
      , Icons.text
      , Text
            { content = "Text"
            , font = "liberation sans"
            , sizePt = 12
            , bold = False
            , italic = False
            , align = Types.AlignLeft
            , valign = Types.VAlignTop
            , lineSpacing = 0

            -- Both on by default. A text box that silently overflows when it
            -- is narrowed is the more surprising of the two behaviours, and
            -- between rewrapping and shrinking there is almost always a way to
            -- make the words fit the box the user drew.
            , wrap = True
            , fit = True
            , invert = False
            , smoothing = Types.NormalSmoothing
            }
      )
    , ( "Box", Icons.box, Rect { fill = False, thickness = 2, radius = 0 } )
    , ( "Line", Icons.line, Line { thickness = 2, direction = Types.TopLeftToBottomRight } )
    , ( "Ellipse", Icons.ellipse, Ellipse { fill = False, thickness = 2 } )
    , ( "Barcode"
      , Icons.barcode
      , Barcode
            { symbology = Types.Code128
            , data = "12345678"
            , moduleDots = 2
            , showText = True
            , font = "liberation sans"
            , sizePt = 8
            }
      )
    , ( "QR", Icons.qr, Qr { content = Types.WebAddress "example.com", ecc = "M", moduleDots = 3 } )
    ]


addButton : ( String, Svg Msg, Props ) -> Html Msg
addButton ( name, glyph, props ) =
    button
        [ class "tool", onClick (AddObject props), title ("Add " ++ name) ]
        [ glyph, span [ class "tool-label" ] [ text name ] ]


{-| Turn the canvas on screen without touching the label.

A long label is wide and short, and looking at it upright uses the screen far
better than looking at it the way it comes out of the printer. Nothing about the
document or the print changes, which is why this sits beside the zoom rather
than among the object controls.

-}
viewRotationButton : Editor -> Html Msg
viewRotationButton editor =
    button
        [ classList
            [ ( "tool", True )
            , ( "is-active", editor.viewRotation /= Types.Rotate0 )
            ]
        , onClick RotateView
        , title "Turn the view. The label and the print are unchanged."
        ]
        [ Icons.rotateView
        , span [ class "tool-label" ]
            [ text
                (if editor.viewRotation == Types.Rotate0 then
                    "View"

                 else
                    String.fromInt (Types.rotationToInt editor.viewRotation) ++ "°"
                )
            ]
        ]


zoom : Editor -> Html Msg
zoom editor =
    div [ class "zoom" ]
        [ select
            [ class "select"
            , Attr.attribute "aria-label" "Zoom"
            , onInput (\s -> SetScale (Maybe.withDefault 2 (String.toInt s)))
            ]
            (List.map (zoomOption editor.scale) [ 1, 2, 3, 4, 6 ])
        , span [ class "tool-label" ] [ text "Zoom" ]
        ]


zoomOption : Int -> Int -> Html Msg
zoomOption current scale =
    option
        [ value (String.fromInt scale), selected (scale == current) ]
        [ text (String.fromInt scale ++ "×") ]
