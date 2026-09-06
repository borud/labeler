module View.Components.PrintPanel exposing (view)

{-| Choosing a printer and sending the job.

Configured printers and printers discovered on the machine share one dropdown.
They answer different questions — what this installation is set up to print on,
versus what is plugged in right now — but at the moment of pressing print the
user only cares which piece of hardware the label comes out of.

-}

import Api exposing (Destination(..), Device, RemoteData(..))
import Html exposing (Html, a, button, div, input, label, option, optgroup, p, select, span, text)
import Html.Attributes as Attr exposing (class, disabled, href, selected, title, type_, value)
import Html.Events exposing (onClick, onInput)
import Model exposing (Editor, Model)
import Types exposing (Printer)
import Update exposing (Msg(..))
import View.Components.Icons as Icons


view : Model -> Editor -> Html Msg
view model editor =
    div [ class "print-panel" ]
        [ div [ class "sidebar-title" ] [ text "Print" ]
        , destinations model editor
        , chosenDetail model editor
        , copies editor
        , printButton model editor
        , dirtyWarning editor
        , div [ class "print-footer" ]
            [ a [ class "button", href (Api.tsplUrl editor.label.id) ] [ text "Download TSPL" ]
            , p [ class "hint" ] [ text "The exact bytes the printer would receive." ]
            ]
        ]


{-| The dropdown of everywhere this label can go.
-}
destinations : Model -> Editor -> Html Msg
destinations model editor =
    let
        configured =
            Api.withDefault [] model.printers

        found =
            Api.withDefault [] editor.devices
    in
    if List.isEmpty configured && List.isEmpty found then
        div [ class "print-empty" ]
            [ p [ class "hint" ] [ text "No printer found or configured." ]
            , a [ class "button", href "/settings" ] [ text "Add one" ]
            ]

    else
        div [ class "field" ]
            [ label [ class "field-label" ] [ text "Printer" ]
            , div [ class "field-control" ]
                [ select
                    [ class "select"
                    , onInput SelectDestination
                    , Attr.attribute "aria-label" "Printer"
                    ]
                    (groupOf "Attached now" (List.map (deviceOption editor) found)
                        ++ groupOf "Configured" (List.map (printerOption editor) configured)
                    )
                ]
            ]


{-| Only label a group when there is something in it, and only when both kinds
are present — a single list of printers does not need a heading over it.
-}
groupOf : String -> List (Html Msg) -> List (Html Msg)
groupOf name options =
    if List.isEmpty options then
        []

    else
        [ optgroup [ Attr.attribute "label" name ] options ]


deviceOption : Editor -> Device -> Html Msg
deviceOption editor device =
    option
        [ value ("device:" ++ device.target)
        , selected (editor.destination == Just (Discovered device.target))
        ]
        [ text (Api.deviceName device) ]


printerOption : Editor -> Printer -> Html Msg
printerOption editor printer =
    option
        [ value ("printer:" ++ printer.id)
        , selected (editor.destination == Just (Configured printer.id))
        ]
        [ text printer.name ]


{-| What the chosen destination actually is.

A printer named "XP-420B" tells you nothing about where the bytes go, and this
application can just as easily write them to a file. Showing the target means
nobody discovers by inspecting a stack of blank labels that they were printing
into /tmp.

-}
chosenDetail : Model -> Editor -> Html Msg
chosenDetail model editor =
    case chosen model editor of
        Just ( name, target ) ->
            div [ class "print-detail" ]
                [ span [ class "printer-name" ] [ text name ]
                , span [ class "printer-transport mono", title target ] [ text target ]
                ]

        Nothing ->
            p [ class "hint" ] [ text "Choose a printer." ]


{-| The name and target of the destination that would be used.

Nothing chosen falls back to the only candidate, which is the common
installation. The fallback lives here and in Update because the view has to show
the user what the button is about to do.

-}
chosen : Model -> Editor -> Maybe ( String, String )
chosen model editor =
    let
        configured =
            Api.withDefault [] model.printers

        found =
            Api.withDefault [] editor.devices

        byID id =
            configured
                |> List.filter (\p -> p.id == id)
                |> List.head
                |> Maybe.map (\p -> ( p.name, p.transport ))

        byTarget target =
            found
                |> List.filter (\d -> d.target == target)
                |> List.head
                |> Maybe.map (\d -> ( Api.deviceName d, d.target ))
    in
    case editor.destination of
        Just (Configured id) ->
            byID id

        Just (Discovered target) ->
            byTarget target

        Nothing ->
            case ( configured, found ) of
                ( [ only ], _ ) ->
                    Just ( only.name, only.transport )

                ( [], [ only ] ) ->
                    Just ( Api.deviceName only, only.target )

                _ ->
                    Nothing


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
    button
        [ class "button button-primary button-block button-icon"
        , onClick Print
        , disabled (chosen model editor == Nothing || editor.dirty)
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
