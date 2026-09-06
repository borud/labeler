module View.Components.Layers exposing (view)

{-| The object list, ordered by what covers what.

Objects paint in list order, so the last one drawn sits on top. The list is
shown reversed, topmost first, because that is the order the eye reads them off
the label.

Reordering is by dragging a row onto another. This uses the browser's own drag
and drop rather than the pointer maths the canvas uses, because a list row is an
ordinary element and the browser already knows how to drag one; reimplementing
it would mean tracking the pointer outside the element the drag started in.

-}

import Html exposing (Html, div, li, span, text, ul)
import Html.Attributes as Attr exposing (class, classList, draggable)
import Html.Events exposing (custom, on, onClick)
import Json.Decode as D
import Model exposing (Editor)
import Types exposing (Object, Props(..))
import Update exposing (Msg(..))


view : Editor -> Html Msg
view editor =
    div [ class "layers" ]
        [ div [ class "sidebar-title" ] [ text "Objects" ]
        , ul [ class "object-list" ]
            (editor.label.objects
                |> List.reverse
                |> List.map (row editor)
            )
        , if List.isEmpty editor.label.objects then
            div [ class "hint" ] [ text "Add an object from the toolbar." ]

          else
            div [ class "hint" ] [ text "Drag a row to change what covers what." ]
        ]


row : Editor -> Object -> Html Msg
row editor object =
    li
        [ classList
            [ ( "object-row", True )
            , ( "is-selected", editor.selected == Just object.id )
            , ( "is-hidden", object.hidden )
            , ( "is-dragging", editor.dragLayer == Just object.id )
            , ( "is-drop-target", editor.dropBefore == Just object.id && editor.dragLayer /= Just object.id )
            ]
        , onClick (SelectObject (Just object.id))
        , draggable "true"
        , on "dragstart" (D.succeed (LayerDragStart object.id))
        , on "dragend" (D.succeed LayerDragEnd)

        -- A dragover handler that does not prevent the default is how a browser
        -- is told a target will not accept a drop, and the drop event then
        -- never fires.
        , preventDefaultOn "dragover" (LayerDragOver object.id)
        , preventDefaultOn "drop" LayerDrop
        ]
        [ span [ class "object-grip", Attr.attribute "aria-hidden" "true" ] [ text "⠿" ]
        , span [ class "object-kind" ] [ text (Types.kindOf object.props) ]
        , span [ class "object-label" ] [ text (describe object) ]
        ]


preventDefaultOn : String -> Msg -> Html.Attribute Msg
preventDefaultOn name msg =
    custom name (D.succeed { message = msg, stopPropagation = False, preventDefault = True })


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
                    Types.qrSummary data.content

                _ ->
                    ""

        trimmed =
            String.trim (String.replace "\n" " " content)
    in
    if object.name /= "" then
        object.name

    else if trimmed /= "" then
        String.left 28 trimmed

    else
        object.id
