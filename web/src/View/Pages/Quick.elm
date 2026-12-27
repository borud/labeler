module View.Pages.Quick exposing
    ( view
    , layout
    , Caret
    , caret
    , orderFonts
    )

{-| Quick print: type on the sticker, press Print, get the text as large as it
fits.

The sticker is the text field. A transparent text area lies over the preview,
so tapping the sticker brings up the keyboard and the letters appear on the
sticker itself, drawn by the server exactly as they will print. The browser's
own caret would sit in the invisible text area, so a caret is drawn on the
sticker instead, after the last line the server reports.

Every part of the screen is a section function with the same signature, so a
different arrangement is a different `layout` and nothing else.

-}

import Api exposing (RemoteData(..))
import Html exposing (Html, a, button, div, h2, header, img, label, nav, p, section, span, text, textarea)
import Html.Attributes as Attr exposing (class, classList, disabled, href, id, src, value)
import Html.Events exposing (onClick, onInput, preventDefaultOn)
import Json.Decode as D
import Model exposing (Model, Quick, QuickSheet(..))
import Route
import Svg
import Svg.Attributes as SA
import Types exposing (Media, Printer)
import Update exposing (Msg(..))


type alias Section =
    Model -> Quick -> Html Msg


view : Model -> Quick -> Html Msg
view model quick =
    layout model quick


{-| The sticker fills the screen above a row of style toggles and the Print
bar. The keyboard, when it is up, takes its room from the sticker alone.
-}
layout : Model -> Quick -> Html Msg
layout model quick =
    div [ class "quick" ]
        [ stage model quick
        , tools model quick
        , actions model quick
        , sheet model quick
        ]



-- SECTIONS


stage : Section
stage model quick =
    section [ class "quick-stage", Attr.attribute "aria-label" "Sticker" ]
        [ div [ class "quick-cap" ] [ stockChip model quick, printerChip model quick ]
        , div [ class "quick-top" ] [ a [ class "quick-designer", href Route.fullDesignerPath ] [ text "Designer" ] ]
        , sticker model quick
        ]


{-| The sticker and everything laid on it.

The children are the same five in every state, so the text area is never
rebuilt and never loses the keyboard when the picture behind it changes.

-}
sticker : Section
sticker _ quick =
    div [ class "quick-sticker", classList [ ( "is-blank", not (hasPicture quick) ) ] ]
        [ picture quick
        , caretLayer quick
        , span [ class "quick-hint", Attr.hidden (quick.text /= "" || not (hasPicture quick)) ] [ text "Tap to type" ]
        , label [ class "quick-vh", Attr.for Update.quickTextId ] [ text "Sticker text" ]
        , textarea
            [ id Update.quickTextId
            , class "quick-ghost"
            , value quick.text
            , onInput QuickSetText
            , Attr.attribute "autocapitalize" "characters"
            , Attr.attribute "autocomplete" "off"
            , Attr.spellcheck False
            , Attr.hidden (quick.preview == NotAsked)
            ]
            []
        , button
            [ class "quick-clear"
            , keepFocus
            , onClick QuickClear
            , Attr.hidden (quick.text == "")
            , Attr.attribute "aria-label" "Clear text"
            ]
            [ icon "x" ]
        ]


hasPicture : Quick -> Bool
hasPicture quick =
    case quick.preview of
        Success _ ->
            True

        _ ->
            False


{-| The sticker as it will print, or what stands in for it.

The last picture stays up until the next one replaces it, with nothing dimmed
in between, so the sticker does not flicker while someone types.

-}
picture : Quick -> Html Msg
picture quick =
    case quick.preview of
        Success preview ->
            img
                [ class "quick-image"
                , src preview.png
                , Attr.width (preview.widthDots * Api.quickPreviewScale)
                , Attr.height (preview.heightDots * Api.quickPreviewScale)
                , Attr.alt (String.join " " preview.lines)
                ]
                []

        Failure err ->
            p [ class "quick-placeholder failure" ] [ text err ]

        Loading ->
            p [ class "quick-placeholder" ] [ text "Drawing the sticker…" ]

        NotAsked ->
            button [ class "quick-placeholder quick-placeholder-action", onClick (QuickOpenSheet StockSheet) ]
                [ text "Choose the sticker size to start" ]


{-| The caret, drawn in sticker dots over the picture. Shown only while the
text area has focus, which the stylesheet knows without asking Elm.
-}
caretLayer : Quick -> Html Msg
caretLayer quick =
    case quick.preview of
        Success preview ->
            let
                c =
                    caret quick.rotate preview
            in
            Svg.svg
                [ SA.class "quick-caret-layer"
                , SA.viewBox ("0 0 " ++ String.fromInt preview.widthDots ++ " " ++ String.fromInt preview.heightDots)
                , SA.preserveAspectRatio "none"
                , Attr.attribute "aria-hidden" "true"
                ]
                [ Svg.line
                    [ SA.class "quick-caret"
                    , SA.x1 (String.fromFloat c.x1)
                    , SA.y1 (String.fromFloat c.y1)
                    , SA.x2 (String.fromFloat c.x2)
                    , SA.y2 (String.fromFloat c.y2)
                    ]
                    []
                ]

        _ ->
            text ""


{-| A caret from (x1, y1) to (x2, y2) in sticker dots.
-}
type alias Caret =
    { x1 : Float
    , y1 : Float
    , x2 : Float
    , y2 : Float
    }


{-| Where the caret goes: just past the end of the last line.

Upright, that is a vertical bar to the right of the last line's ink. Turned a
quarter clockwise the text runs down the sticker, so the end of a line is its
bottom and the caret is a horizontal bar under it. With no text the caret
stands in the middle, where the first letter will appear.

A line of only small marks, such as a full stop, has hardly any ink, so the
caret is never shorter than about half the tallest line.

-}
caret : Bool -> Api.QuickPreview -> Caret
caret rotate preview =
    let
        w =
            toFloat preview.widthDots

        h =
            toFloat preview.heightDots
    in
    case List.reverse preview.lineBoxes of
        [] ->
            if rotate then
                { x1 = w * 0.3, y1 = h / 2, x2 = w * 0.7, y2 = h / 2 }

            else
                { x1 = w / 2, y1 = h * 0.3, x2 = w / 2, y2 = h * 0.7 }

        last :: _ ->
            let
                across =
                    if rotate then
                        .w

                    else
                        .h

                biggest =
                    preview.lineBoxes |> List.map (across >> toFloat) |> List.maximum |> Maybe.withDefault 0

                len =
                    max (toFloat (across last)) (biggest * 0.6)

                gap =
                    max 3 (biggest * 0.08)
            in
            if rotate then
                let
                    mid =
                        toFloat last.x + toFloat last.w / 2

                    y =
                        toFloat (last.y + last.h) + gap
                in
                { x1 = mid - len / 2, y1 = y, x2 = mid + len / 2, y2 = y }

            else
                let
                    mid =
                        toFloat last.y + toFloat last.h / 2

                    x =
                        toFloat (last.x + last.w) + gap
                in
                { x1 = x, y1 = mid - len / 2, x2 = x, y2 = mid + len / 2 }


{-| The sticker in the printer. Tapping it lists the others; picking one
changes what the printer is recorded as loaded with.
-}
stockChip : Section
stockChip model quick =
    let
        current =
            Model.quickMediaId (chosenPrinter model quick) quick
    in
    button
        [ class "quick-chip"
        , classList [ ( "is-missing", current == "" ) ]
        , onClick (QuickOpenSheet StockSheet)
        , Attr.attribute "aria-label" "Sticker size"
        ]
        [ icon "label"
        , span [ class "quick-chip-value" ]
            [ text
                (case List.filter (\m -> m.id == current) (Api.withDefault [] model.media) of
                    m :: _ ->
                        shortSize m

                    [] ->
                        if current == "" then
                            "Size"

                        else
                            current
                )
            ]
        ]


{-| Which printer, shown only when there is a choice.
-}
printerChip : Section
printerChip model quick =
    if List.length (configuredPrinters model) < 2 then
        text ""

    else
        button
            [ class "quick-chip"
            , onClick (QuickOpenSheet PrinterSheet)
            , Attr.attribute "aria-label" "Printer"
            ]
            [ icon "printer"
            , span [ class "quick-chip-label" ]
                [ text (chosenPrinter model quick |> Maybe.map .name |> Maybe.withDefault "") ]
            ]


{-| How the text is set. Everything but the font list keeps the keyboard up, so
someone typing can try a margin or a turn and carry on.
-}
tools : Section
tools _ quick =
    nav [ class "quick-tools", Attr.attribute "aria-label" "Text style" ]
        [ button
            [ class "quick-tool"
            , onClick (QuickOpenSheet FontSheet)
            , Attr.attribute "aria-label" "Font"
            ]
            [ span [ class "quick-tool-aa" ] [ text "Aa" ] ]
        , toggle "Bold" quick.settings.bold QuickToggleBold [ span [ class "quick-tool-b" ] [ text "B" ] ]
        , button
            [ class "quick-tool quick-tool-margin"
            , keepFocus
            , onClick QuickCycleMargin
            , Attr.attribute "aria-label" ("Margin " ++ Types.marginLabel quick.settings.margin ++ ", tap to change")
            ]
            [ icon "margin", span [] [ text (Types.marginLabel quick.settings.margin) ] ]
        , toggle "Wrap between words" quick.settings.wrap QuickToggleWrap [ icon "wrap" ]
        , toggle "Turn text a quarter" quick.rotate QuickRotate [ icon "rotate" ]
        ]


actions : Section
actions model quick =
    div [ class "quick-actions" ]
        [ if List.isEmpty (configuredPrinters model) then
            noPrinter model

          else
            printButton model quick
        ]


printButton : Section
printButton model quick =
    button
        [ class "quick-print"
        , classList [ ( "is-busy", quick.printing ) ]
        , keepFocus
        , onClick QuickPrint
        , disabled (not (Model.canQuickPrint (Api.withDefault [] model.printers) quick))
        ]
        [ icon "printer"
        , text
            (if quick.printing then
                "Printing…"

             else
                "Print"
            )
        ]


{-| No printer set up: the printers plugged in, one tap each to use.
-}
noPrinter : Model -> Html Msg
noPrinter model =
    case ( model.printers, Api.withDefault [] model.devices ) of
        ( Loading, _ ) ->
            text ""

        ( _, [] ) ->
            if model.devices == Loading then
                p [ class "quick-no-printer" ] [ text "Looking for printers…" ]

            else
                p [ class "quick-no-printer" ]
                    [ text "No label printer is attached. "
                    , a [ href "/settings" ] [ text "Printer settings" ]
                    ]

        ( _, devices ) ->
            div [ class "quick-no-printer" ]
                (List.map
                    (\device ->
                        button [ class "quick-print", onClick (SetPrinter (Api.printerFromDevice device)) ]
                            [ text ("Use " ++ Api.deviceName device) ]
                    )
                    devices
                )



-- SHEETS


sheet : Section
sheet model quick =
    case quick.sheet of
        NoSheet ->
            text ""

        StockSheet ->
            sheetFrame "Sticker size" (stockSheet model quick)

        FontSheet ->
            sheetFrame "Font" (fontSheet model quick)

        PrinterSheet ->
            sheetFrame "Printer" (printerSheet model quick)


sheetFrame : String -> List (Html Msg) -> Html Msg
sheetFrame title body =
    div [ class "quick-sheet-host" ]
        [ button [ class "quick-scrim", onClick QuickCloseSheet, Attr.attribute "aria-label" "Close" ] []
        , section [ class "quick-sheet", Attr.attribute "role" "dialog", Attr.attribute "aria-label" title ]
            (header [ class "quick-sheet-header" ]
                [ h2 [] [ text title ]
                , button [ class "quick-sheet-close", onClick QuickCloseSheet, Attr.attribute "aria-label" "Close" ] [ icon "x" ]
                ]
                :: body
            )
        ]


stockSheet : Model -> Quick -> List (Html Msg)
stockSheet model quick =
    let
        printer =
            chosenPrinter model quick

        current =
            Model.quickMediaId printer quick
    in
    [ case printer of
        Just pr ->
            p [ class "quick-sheet-note" ] [ text ("Saved on the " ++ pr.name ++ " printer, so every phone uses the same stock.") ]

        Nothing ->
            text ""
    , div [ class "quick-list" ]
        (List.map
            (\m ->
                choice (m.id == current)
                    (QuickSetStock m.id)
                    [ miniSticker m, span [ class "quick-list-name" ] [ text m.name ] ]
            )
            (Types.bySize (Api.withDefault [] model.media))
        )
    ]


{-| The fonts, the ones the server recommends for stickers first.

There are dozens, so each name is shown in its own face only once it scrolls
into view (the stylesheet skips drawing rows off screen), rather than
downloading every font the moment the list opens.

-}
fontSheet : Model -> Quick -> List (Html Msg)
fontSheet model quick =
    let
        ( recommended, rest ) =
            orderFonts (Api.withDefault [] model.fonts)

        current =
            if quick.settings.font == "" then
                defaultFont

            else
                String.toLower quick.settings.font

        weight =
            if quick.settings.bold then
                "700"

            else
                "400"

        row f =
            choice (String.toLower f.family == current)
                (QuickSetFont f.family)
                [ span
                    [ class "quick-font-name"
                    , Attr.style "font-family" ("\"" ++ f.family ++ "\"")
                    , Attr.style "font-weight" weight
                    ]
                    [ text f.name ]
                ]

        group title fonts =
            if List.isEmpty fonts then
                []

            else
                [ h2 [ class "quick-group" ] [ text title ], div [ class "quick-list" ] (List.map row fonts) ]
    in
    group "Recommended" recommended ++ group "All fonts" rest


{-| The face quick print uses when none is chosen; the server's default.
-}
defaultFont : String
defaultFont =
    "barlow condensed"


{-| The sticker fonts in the order they are recommended, then every font by
name. Sticker fonts the order does not mention follow the ones it does.
-}
orderFonts : List Api.FontName -> ( List Api.FontName, List Api.FontName )
orderFonts fonts =
    let
        rank f =
            case List.filter (\( _, family ) -> family == String.toLower f.family) (List.indexedMap Tuple.pair recommendedOrder) of
                ( i, _ ) :: _ ->
                    ( i, String.toLower f.name )

                [] ->
                    ( List.length recommendedOrder, String.toLower f.name )
    in
    ( fonts |> List.filter .sticker |> List.sortBy rank
    , fonts |> List.sortBy (.name >> String.toLower)
    )


recommendedOrder : List String
recommendedOrder =
    [ "barlow condensed"
    , "roboto condensed"
    , "ibm plex sans condensed"
    , "fira sans condensed"
    , "archivo narrow"
    , "oswald"
    , "dejavu sans condensed"
    , "atkinson hyperlegible"
    , "liberation sans"
    , "overpass"
    ]


printerSheet : Model -> Quick -> List (Html Msg)
printerSheet model quick =
    let
        current =
            chosenPrinter model quick |> Maybe.map .id
    in
    [ p [ class "quick-sheet-note" ] [ text "Remembered on this phone." ]
    , div [ class "quick-list" ]
        (List.map
            (\pr -> choice (current == Just pr.id) (QuickPickPrinter pr.id) [ span [ class "quick-list-name" ] [ text pr.name ] ])
            (configuredPrinters model)
        )
    ]


choice : Bool -> Msg -> List (Html Msg) -> Html Msg
choice on msg content =
    button
        [ class "quick-choice"
        , Attr.attribute "aria-pressed" (boolString on)
        , onClick msg
        ]
        (content ++ [ icon "check" ])


{-| A sticker's shape, drawn to scale in a small square.
-}
miniSticker : Media -> Html Msg
miniSticker m =
    Svg.svg
        [ SA.class "quick-mini"
        , SA.viewBox ("-1 -1 " ++ String.fromFloat (m.widthMm + 2) ++ " " ++ String.fromFloat (m.heightMm + 2))
        , Attr.attribute "aria-hidden" "true"
        ]
        [ Svg.rect
            [ SA.width (String.fromFloat m.widthMm)
            , SA.height (String.fromFloat m.heightMm)
            , SA.rx "1"
            ]
            []
        ]



-- HELPERS


{-| Keep the focus where it is when pressed.

A button takes the focus on press, which takes it from the text area and
puts the phone's keyboard away. Cancelling the press stops that; the tap still
arrives as a click.

-}
keepFocus : Html.Attribute Msg
keepFocus =
    preventDefaultOn "mousedown" (D.succeed ( NoOp, True ))


toggle : String -> Bool -> Msg -> List (Html Msg) -> Html Msg
toggle name on msg content =
    button
        [ class "quick-tool"
        , keepFocus
        , Attr.attribute "aria-pressed" (boolString on)
        , Attr.attribute "aria-label" name
        , onClick msg
        ]
        content


boolString : Bool -> String
boolString b =
    if b then
        "true"

    else
        "false"


configuredPrinters : Model -> List Printer
configuredPrinters model =
    List.filter (\pr -> pr.id /= "") (Api.withDefault [] model.printers)


chosenPrinter : Model -> Quick -> Maybe Printer
chosenPrinter model quick =
    Model.quickPrinter (Api.withDefault [] model.printers) quick.settings


shortSize : Media -> String
shortSize m =
    String.fromFloat m.widthMm ++ "×" ++ String.fromFloat m.heightMm


icon : String -> Html msg
icon name =
    Svg.svg [ SA.class "quick-icon", SA.viewBox "0 0 24 24", Attr.attribute "aria-hidden" "true" ]
        (case name of
            "x" ->
                [ path "M6 6l12 12M18 6L6 18" ]

            "check" ->
                [ path "M5 12.5l4.5 4.5L19 7.5" ]

            "rotate" ->
                [ path "M20 12a8 8 0 1 1-2.6-5.9", path "M20 4v5h-5" ]

            "wrap" ->
                [ path "M4 6h16M4 12h13a3 3 0 0 1 0 6h-5", path "M14 15.5L11.5 18l2.5 2.5", path "M4 18h4" ]

            "margin" ->
                [ Svg.rect [ SA.x "3", SA.y "4", SA.width "18", SA.height "16", SA.rx "1" ] []
                , Svg.rect [ SA.x "7", SA.y "8", SA.width "10", SA.height "8", SA.strokeDasharray "2 2" ] []
                ]

            "printer" ->
                [ path "M7 9V4h10v5"
                , path "M7 17H5a2 2 0 0 1-2-2v-4a2 2 0 0 1 2-2h14a2 2 0 0 1 2 2v4a2 2 0 0 1-2 2h-2"
                , path "M7 14h10v6H7z"
                ]

            "label" ->
                [ Svg.rect [ SA.x "3", SA.y "6", SA.width "18", SA.height "12", SA.rx "2" ] []
                , path "M7 10h10M7 14h6"
                ]

            _ ->
                []
        )


path : String -> Svg.Svg msg
path d =
    Svg.path [ SA.d d ] []
