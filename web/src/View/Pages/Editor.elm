module View.Pages.Editor exposing (view)

{-| The label editor: toolbar, canvas, object list and properties.
-}

import Api exposing (RemoteData(..))
import Html exposing (Html, a, button, div, h2, input, li, option, select, span, text, ul)
import Html.Attributes as Attr exposing (class, classList, disabled, href, selected, value)
import Html.Events exposing (onClick, onInput)
import Model exposing (Editor, Model)
import Types exposing (Label, Object, Printer, Props(..))
import Update exposing (Msg(..))
import View.Canvas as Canvas
import View.Components.Properties as Properties


view : Model -> Editor -> Html Msg
view model editor =
    div [ class "editor" ]
        [ toolbar model editor
        , div [ class "editor-body" ]
            [ div [ class "editor-sidebar" ] [ objectList editor ]
            , Canvas.view editor
            , div [ class "editor-sidebar editor-properties" ]
                [ Properties.view model editor ]
            ]
        ]


toolbar : Model -> Editor -> Html Msg
toolbar model editor =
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
        , div [ class "toolbar-group" ]
            [ button [ class "button", onClick RotateSelected, disabled (editor.selected == Nothing) ] [ text "Rotate" ]
            , button [ class "button", onClick RaiseSelected, disabled (editor.selected == Nothing) ] [ text "Raise" ]
            , button [ class "button", onClick LowerSelected, disabled (editor.selected == Nothing) ] [ text "Lower" ]
            , button [ class "button button-danger", onClick DeleteSelected, disabled (editor.selected == Nothing) ] [ text "Delete" ]
            ]
        , div [ class "toolbar-group" ] [ zoom editor ]
        , div [ class "toolbar-spacer" ] []
        , printControls model editor
        , a [ class "button", href (Api.tsplUrl editor.label.id) ] [ text "TSPL" ]
        , button
            [ classList [ ( "button", True ), ( "button-primary", True ), ( "is-dirty", editor.dirty ) ]
            , onClick Save
            , disabled editor.saving
            ]
            [ text
                (if editor.saving then
                    "Saving…"

                 else if editor.dirty then
                    "Save •"

                 else
                    "Save"
                )
            ]
        ]


{-| The palette of objects that can be added, with sensible starting values.
-}
newObjects : List ( String, Props )
newObjects =
    [ ( "Text"
      , Text
            { content = "Text"
            , font = "sans"
            , sizePt = 12
            , bold = False
            , italic = False
            , align = Types.AlignLeft
            , valign = Types.VAlignTop
            , lineSpacing = 0
            , wrap = True
            , fit = False
            , invert = False
            }
      )
    , ( "Box", Rect { fill = False, thickness = 2, radius = 0 } )
    , ( "Line", Line { thickness = 2, direction = Types.TopLeftToBottomRight } )
    , ( "Ellipse", Ellipse { fill = False, thickness = 2 } )
    , ( "Barcode"
      , Barcode
            { symbology = Types.Code128
            , data = "12345678"
            , moduleDots = 2
            , showText = True
            , font = "sans"
            , sizePt = 8
            }
      )
    , ( "QR", Qr { data = "https://example.com", ecc = "M", moduleDots = 3 } )
    ]


addButton : ( String, Props ) -> Html Msg
addButton ( name, props ) =
    button [ class "button", onClick (AddObject props) ] [ text ("+ " ++ name) ]


zoom : Editor -> Html Msg
zoom editor =
    select
        [ class "select"
        , Attr.attribute "aria-label" "Zoom"
        , onInput (\s -> SetScale (Maybe.withDefault 2 (String.toInt s)))
        ]
        (List.map (zoomOption editor.scale) [ 1, 2, 3, 4, 6 ])


zoomOption : Int -> Int -> Html Msg
zoomOption current scale =
    option
        [ value (String.fromInt scale), selected (scale == current) ]
        [ text (String.fromInt scale ++ "×") ]


printControls : Model -> Editor -> Html Msg
printControls model editor =
    case model.printers of
        Success [] ->
            span [ class "hint" ] [ text "No printer configured" ]

        Success printers ->
            div [ class "toolbar-group" ] (List.map (printButton editor) printers)

        _ ->
            text ""


printButton : Editor -> Printer -> Html Msg
printButton editor printer =
    button
        [ class "button"
        , onClick (Print printer.id)
        , disabled editor.dirty
        , Attr.title
            (if editor.dirty then
                "Save before printing: the printer renders the saved label, not the one on screen"

             else
                printer.transport
            )
        ]
        [ text ("Print · " ++ printer.name) ]


{-| The object list, in paint order.

Later objects paint over earlier ones, so the list is shown bottom-up to match
what the eye sees on the canvas.

-}
objectList : Editor -> Html Msg
objectList editor =
    div []
        [ h2 [ class "sidebar-title" ] [ text "Objects" ]
        , ul [ class "object-list" ]
            (editor.label.objects
                |> List.reverse
                |> List.map (objectRow editor)
            )
        ]


objectRow : Editor -> Object -> Html Msg
objectRow editor object =
    li
        [ classList
            [ ( "object-row", True )
            , ( "is-selected", editor.selected == Just object.id )
            , ( "is-hidden", object.hidden )
            ]
        , onClick (SelectObject (Just object.id))
        ]
        [ span [ class "object-kind" ] [ text (Types.kindOf object.props) ]
        , span [ class "object-label" ] [ text (describe object) ]
        ]


{-| A short description of an object, taken from its content where it has any.

A list of seven rows all reading "text" is no use for finding the one you want.

-}
describe : Object -> String
describe object =
    let
        content =
            case object.props of
                Text data ->
                    data.content

                Barcode data ->
                    data.data

                Qr data ->
                    data.data

                _ ->
                    ""

        trimmed =
            String.trim content
    in
    if object.name /= "" then
        object.name

    else if trimmed /= "" then
        String.left 24 trimmed

    else
        object.id
