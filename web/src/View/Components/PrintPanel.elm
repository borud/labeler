module View.Components.PrintPanel exposing (view)

{-| Choosing a printer and sending the job.
-}

import Api exposing (RemoteData(..))
import Html exposing (Html, a, button, div, input, label, li, p, span, text, ul)
import Html.Attributes as Attr exposing (class, classList, disabled, href, title, type_, value)
import Html.Events exposing (onClick, onInput)
import Model exposing (Editor, Model)
import Types exposing (Printer)
import Update exposing (Msg(..))
import View.Components.Icons as Icons


view : Model -> Editor -> Html Msg
view model editor =
    div [ class "print-panel" ]
        [ div [ class "sidebar-title" ] [ text "Print" ]
        , printers model editor
        , copies editor
        , printButton model editor
        , dirtyWarning editor
        , div [ class "print-footer" ]
            [ a [ class "button", href (Api.tsplUrl editor.label.id) ] [ text "Download TSPL" ]
            , p [ class "hint" ] [ text "The exact bytes the printer would receive." ]
            ]
        ]


printers : Model -> Editor -> Html Msg
printers model editor =
    case model.printers of
        Success [] ->
            div [ class "print-empty" ]
                [ p [ class "hint" ] [ text "No printer configured." ]
                , a [ class "button", href "/settings" ] [ text "Add one" ]
                ]

        Success available ->
            ul [ class "printer-list" ] (List.map (printerRow model editor) available)

        Loading ->
            div [ class "hint" ] [ text "Looking for printers…" ]

        _ ->
            div [ class "hint" ] [ text "Could not list printers." ]


{-| One selectable printer.

A single configured printer is selected without the user saying so, which is the
common installation. Past that nothing is chosen for them, because printing on
the wrong one wastes a label.

-}
printerRow : Model -> Editor -> Printer -> Html Msg
printerRow model editor printer =
    let
        onlyOne =
            case model.printers of
                Success [ _ ] ->
                    True

                _ ->
                    False

        isChosen =
            editor.printer == Just printer.id || (editor.printer == Nothing && onlyOne)
    in
    li
        [ classList [ ( "printer-row", True ), ( "is-chosen", isChosen ) ]
        , onClick (SelectPrinter printer.id)
        ]
        [ span [ class "printer-name" ] [ text printer.name ]
        , span [ class "printer-transport mono", title printer.transport ] [ text printer.transport ]
        , span [ class "printer-settings" ]
            [ text ("heat " ++ String.fromInt printer.density ++ " · " ++ String.fromInt printer.speed ++ " ips") ]
        ]


copies : Editor -> Html Msg
copies editor =
    div [ class "field" ]
        [ label [ class "field-label" ] [ text "Copies" ]
        , div [ class "field-control" ]
            [ input
                [ class "input input-number"
                , type_ "number"
                , Attr.min "1"
                , value editor.copies
                , onInput SetCopies
                ]
                []
            ]
        ]


printButton : Model -> Editor -> Html Msg
printButton model editor =
    let
        havePrinter =
            case model.printers of
                Success [] ->
                    False

                Success _ ->
                    True

                _ ->
                    False
    in
    button
        [ class "button button-primary button-block button-icon"
        , onClick Print
        , disabled (not havePrinter || editor.dirty)
        ]
        [ Icons.print, span [] [ text "Print" ] ]


{-| Why the print button is off.

The printer renders the saved label, not the working copy, so printing with
unsaved changes would produce something the user is not looking at. Saying so is
better than a disabled button with no explanation.

-}
dirtyWarning : Editor -> Html Msg
dirtyWarning editor =
    if editor.dirty then
        p [ class "hint" ] [ text "Save first — the printer prints the saved label." ]

    else
        text ""
