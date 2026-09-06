module View.Pages.Settings exposing (view)

{-| Label stock and printer configuration.
-}

import Api exposing (RemoteData(..))
import Html exposing (Html, a, button, div, form, h1, h2, input, label, li, option, p, select, span, table, tbody, td, text, th, thead, tr, ul)
import Html.Attributes as Attr exposing (class, href, placeholder, type_, value)
import Html.Events exposing (onCheck, onClick, onInput, onSubmit)
import Model exposing (Forms, Model)
import Types exposing (Media, MediaKind(..), Printer)
import Update exposing (Msg(..))
import View.Components.AppBar as AppBar
import View.Components.Remote as Remote


view : Model -> Forms -> Html Msg
view model forms =
    div [ class "page" ]
        [ AppBar.view model []
        , div [ class "settings" ]
            [ h1 [] [ text "Settings" ]
            , section "Label stock"
                [ Remote.view model.media mediaTable
                , mediaForm forms
                ]
            , section "Printers"
                [ Remote.view model.printers printerTable
                , printerForm forms
                ]
            ]
        ]


section : String -> List (Html Msg) -> Html Msg
section title contents =
    div [ class "settings-section" ]
        (h2 [ class "section-title" ] [ text title ] :: contents)



-- MEDIA


mediaTable : List Media -> Html Msg
mediaTable media =
    if List.isEmpty media then
        p [ class "empty" ] [ text "No stock defined yet." ]

    else
        table [ class "table" ]
            [ thead []
                [ tr []
                    [ th [] [ text "Name" ]
                    , th [] [ text "Size" ]
                    , th [] [ text "Detection" ]
                    , th [] []
                    ]
                ]
            , tbody [] (List.map mediaRow media)
            ]


mediaRow : Media -> Html Msg
mediaRow media =
    tr []
        [ td [] [ text media.name ]
        , td [ class "numeric" ]
            [ text (String.fromFloat media.widthMm ++ " × " ++ String.fromFloat media.heightMm ++ " mm") ]
        , td [] [ text (mediaKindLabel media.kind) ]
        , td [ class "row-actions" ]
            [ button [ class "button button-danger", onClick (RemoveMedia media.id) ] [ text "Remove" ] ]
        ]


mediaKindLabel : MediaKind -> String
mediaKindLabel kind =
    case kind of
        MediaGap ->
            "Gap"

        MediaBLine ->
            "Black mark"

        MediaContinuous ->
            "Continuous"


mediaForm : Forms -> Html Msg
mediaForm forms =
    form [ class "inline-form", onSubmit SubmitMedia ]
        [ field "Name"
            [ input
                [ class "input"
                , value forms.mediaName
                , placeholder "50 × 40 mm"
                , onInput (\v -> SetForm (\f -> { f | mediaName = v }))
                ]
                []
            ]
        , field "Width (mm)"
            [ input
                [ class "input"
                , value forms.mediaWidth
                , onInput (\v -> SetForm (\f -> { f | mediaWidth = v }))
                ]
                []
            ]
        , field "Height (mm)"
            [ input
                [ class "input"
                , value forms.mediaHeight
                , onInput (\v -> SetForm (\f -> { f | mediaHeight = v }))
                ]
                []
            ]
        , field "Gap (mm)"
            [ input
                [ class "input"
                , value forms.mediaGap
                , onInput (\v -> SetForm (\f -> { f | mediaGap = v }))
                ]
                []
            ]
        , field "Detection"
            [ select
                [ class "select", onInput (\v -> SetForm (\f -> { f | mediaKind = mediaKindFrom v })) ]
                (List.map (mediaKindOption forms.mediaKind) [ MediaGap, MediaBLine, MediaContinuous ])
            ]
        , button [ class "button button-primary", type_ "submit" ] [ text "Add stock" ]
        ]


mediaKindFrom : String -> MediaKind
mediaKindFrom s =
    case s of
        "bline" ->
            MediaBLine

        "continuous" ->
            MediaContinuous

        _ ->
            MediaGap


mediaKindOption : MediaKind -> MediaKind -> Html Msg
mediaKindOption current kind =
    option
        [ value (mediaKindValue kind), Attr.selected (kind == current) ]
        [ text (mediaKindLabel kind) ]


mediaKindValue : MediaKind -> String
mediaKindValue kind =
    case kind of
        MediaGap ->
            "gap"

        MediaBLine ->
            "bline"

        MediaContinuous ->
            "continuous"



-- PRINTERS


printerTable : List Printer -> Html Msg
printerTable printers =
    if List.isEmpty printers then
        p [ class "empty" ] [ text "No printers configured yet." ]

    else
        table [ class "table" ]
            [ thead []
                [ tr []
                    [ th [] [ text "Name" ]
                    , th [] [ text "Transport" ]
                    , th [] [ text "Heat" ]
                    , th [] [ text "Speed" ]
                    , th [] [ text "Rotated" ]
                    , th [] []
                    ]
                ]
            , tbody [] (List.map printerRow printers)
            ]


printerRow : Printer -> Html Msg
printerRow printer =
    tr []
        [ td [] [ text printer.name ]
        , td [] [ span [ class "mono" ] [ text printer.transport ] ]
        , td [ class "numeric" ] [ text (String.fromInt printer.density) ]
        , td [ class "numeric" ] [ text (String.fromInt printer.speed) ]
        , td []
            [ text
                (if printer.rotate180 then
                    "180°"

                 else
                    "—"
                )
            ]
        , td [ class "row-actions" ]
            [ button [ class "button button-danger", onClick (RemovePrinter printer.id) ] [ text "Remove" ] ]
        ]


printerForm : Forms -> Html Msg
printerForm forms =
    div []
        [ form [ class "inline-form", onSubmit SubmitPrinter ]
            [ field "Name"
                [ input
                    [ class "input"
                    , value forms.printerName
                    , placeholder "XP-420B"
                    , onInput (\v -> SetForm (\f -> { f | printerName = v }))
                    ]
                    []
                ]
            , field "Transport"
                [ input
                    [ class "input mono"
                    , value forms.printerTransport
                    , onInput (\v -> SetForm (\f -> { f | printerTransport = v }))
                    ]
                    []
                ]
            , field "Heat (0–15)"
                [ input
                    [ class "input"
                    , type_ "number"
                    , value forms.printerDensity
                    , onInput (\v -> SetForm (\f -> { f | printerDensity = v }))
                    ]
                    []
                ]
            , field "Speed (ips)"
                [ input
                    [ class "input"
                    , type_ "number"
                    , value forms.printerSpeed
                    , onInput (\v -> SetForm (\f -> { f | printerSpeed = v }))
                    ]
                    []
                ]
            , field "Orientation"
                [ label [ class "checkbox" ]
                    [ input
                        [ type_ "checkbox"
                        , Attr.checked forms.printerRotate180
                        , onCheck (\v -> SetForm (\f -> { f | printerRotate180 = v }))
                        ]
                        []
                    , span [] [ text "Rotate 180°" ]
                    ]
                ]
            , button [ class "button button-primary", type_ "submit" ] [ text "Add printer" ]
            ]
        , transportHelp
        , p [ class "hint" ]
            [ text "Rotate 180° swaps which edge of the label leaves the printer first. Neither is more correct; it depends on how the printer is set up." ]
        ]


{-| The transports the server understands.

A printer is addressed by URL, which is not something anyone would guess, so the
options are spelled out next to the field rather than left in the documentation.

-}
transportHelp : Html Msg
transportHelp =
    ul [ class "help-list" ]
        [ helpItem "file:///dev/usb/lp0" "a printer attached to this machine, on Linux"
        , helpItem "tcp://printer.local:9100" "a printer on the network"
        , helpItem "file:///tmp/job.tspl" "write the job to a file instead of printing it"
        , helpItem "null://" "discard the job, for testing"
        ]


helpItem : String -> String -> Html Msg
helpItem scheme description =
    li []
        [ span [ class "mono" ] [ text scheme ]
        , text (" — " ++ description)
        ]


field : String -> List (Html Msg) -> Html Msg
field name controls =
    div [ class "inline-field" ]
        (label [ class "field-label" ] [ text name ] :: controls)
