module View.Components.Rail exposing (view)

{-| The left rail: what can be added, and what is already there.

The two halves belong together because they are the same question asked twice.
Putting the palette here rather than in a toolbar also means adding an object and
finding it afterwards happen in the same column, a few centimetres apart.

Objects paint in list order, so the last one drawn sits on top. The list is shown
reversed, topmost first, because that is the order the eye reads them off the
label.

Reordering is by dragging a row onto another. This uses the browser's own drag
and drop rather than the pointer maths the canvas uses, because a list row is an
ordinary element and the browser already knows how to drag one; reimplementing it
would mean tracking the pointer outside the element the drag started in.

-}

import Html exposing (Html, button, div, li, span, text, ul)
import Html.Attributes as Attr exposing (class, classList, draggable, title)
import Html.Events exposing (custom, on, onClick, stopPropagationOn)
import Json.Decode as D
import Model exposing (Editor)
import Svg exposing (Svg)
import Types exposing (Object, Props(..))
import Update exposing (Msg(..))
import View.Components.Icons as Icons


view : Editor -> Html Msg
view editor =
    div [ class "rail" ]
        [ div [ class "rail-section" ]
            [ div [ class "section-title" ] [ text "Add object" ]
            , div [ class "tile-grid" ] (List.map tile palette)
            ]
        , div [ class "rail-section rail-objects" ]
            [ div [ class "section-title" ]
                [ text "Objects"
                , span [ class "section-count" ] [ text (String.fromInt (List.length editor.label.objects)) ]
                ]
            , if List.isEmpty editor.label.objects then
                div [ class "rail-empty" ] [ text "Nothing on the label yet." ]

              else
                ul [ class "object-list" ]
                    (editor.label.objects
                        |> List.reverse
                        |> List.map (row editor)
                    )
            ]
        ]



-- THE PALETTE


{-| What can be added, with starting values that render as something.

An object that appears empty is indistinguishable from one that failed to
appear, so every kind arrives carrying visible content.

-}
palette : List ( String, Svg Msg, Msg )
palette =
    [ ( "Text", Icons.text, AddObject newText )
    , ( "Barcode", Icons.barcode, AddObject newBarcode )
    , ( "QR", Icons.qr, AddObject newQr )
    , ( "Image", Icons.image, ChooseImage )
    , ( "Box", Icons.box, AddObject (Rect { fill = False, thickness = 2, radius = 0 }) )
    , ( "Line", Icons.line, AddObject (Line { thickness = 2, direction = Types.TopLeftToBottomRight }) )
    , ( "Ellipse", Icons.ellipse, AddObject (Ellipse { fill = False, thickness = 2 }) )
    ]


newText : Props
newText =
    Text
        { content = "Text"
        , font = "liberation sans"
        , sizePt = 12
        , bold = False
        , italic = False
        , align = Types.AlignLeft
        , valign = Types.VAlignTop
        , lineSpacing = 0

        -- Both on by default. A text box that silently overflows when it is
        -- narrowed is the more surprising of the two behaviours, and between
        -- rewrapping and shrinking there is almost always a way to make the
        -- words fit the box the user drew.
        , wrap = True
        , fit = True
        , invert = False
        , smoothing = Types.NormalSmoothing
        }


newBarcode : Props
newBarcode =
    Barcode
        { symbology = Types.Code128
        , data = "12345678"
        , moduleDots = 2
        , showText = True
        , font = "liberation sans"
        , sizePt = 8
        }


newQr : Props
newQr =
    Qr { content = Types.WebAddress "example.com", ecc = "M", moduleDots = 3 }


tile : ( String, Svg Msg, Msg ) -> Html Msg
tile ( name, glyph, msg ) =
    button
        [ class "tile", onClick msg, title ("Add " ++ name) ]
        [ glyph, span [ class "tile-label" ] [ text name ] ]



-- THE OBJECT LIST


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
        -- is told a target will not accept a drop, and the drop event then never
        -- fires.
        , preventDefaultOn "dragover" (LayerDragOver object.id)
        , preventDefaultOn "drop" LayerDrop
        ]
        [ span [ class "object-kind" ] [ text (kindLabel object) ]
        , span [ class "object-label" ] [ text (describe object) ]
        , slotMark object
        , button
            [ class "object-eye"

            -- The row underneath selects, and selecting an object the user
            -- meant to hide would follow the click with a properties bar full
            -- of an object they are no longer looking at.
            , stopPropagationOn "click" (D.succeed ( ToggleHidden object.id, True ))
            , title
                (if object.hidden then
                    "Not drawn. Show it."

                 else
                    "Drawn. Hide it."
                )
            ]
            [ if object.hidden then
                Icons.eyeOff

              else
                Icons.eye
            ]
        , button
            [ class "object-delete"
            , stopPropagationOn "click" (D.succeed ( DeleteObject object.id, True ))
            , title "Delete"
            , Attr.attribute "aria-label" ("Delete " ++ describe object)
            ]
            [ Icons.delete ]
        ]


{-| A mark on rows whose content carries a {{slot}}, so the objects that change
between prints can be picked out of the list without opening each one.
-}
slotMark : Object -> Html Msg
slotMark object =
    if Types.hasSlot object then
        span [ class "object-slot", title "Contains a field" ] [ text "{{}}" ]

    else
        text ""


{-| Three or four letters, so the kind column stays one width.
-}
kindLabel : Object -> String
kindLabel object =
    case object.props of
        Barcode _ ->
            "bar"

        Ellipse _ ->
            "oval"

        _ ->
            Types.kindOf object.props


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
