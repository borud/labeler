module View.Pages.Settings exposing (view)

{-| Label sizes and printers.
-}

import Api exposing (Device, RemoteData(..))
import Html exposing (Html, button, div, h1, h2, input, label, option, p, select, span, text)
import Html.Attributes as Attr exposing (class, type_, value)
import Html.Events exposing (on, onClick, onInput, targetValue)
import Json.Decode as D
import Model exposing (Forms, Model)
import Types exposing (Media, Printer)
import Update exposing (Msg(..))
import View.Components.AppBar as AppBar
import View.Components.Remote as Remote
import View.Components.SizePicker as SizePicker


view : Model -> Forms -> Html Msg
view model forms =
    div [ class "page" ]
        [ AppBar.view model []
        , div [ class "settings" ]
            [ h1 [] [ text "Settings" ]
            , div [ class "settings-section" ]
                [ h2 [ class "section-title" ] [ text "Label sizes" ]
                , Remote.view model.media (\_ -> SizePicker.view model SizePicker.Managing forms.stock)
                ]
            , div [ class "settings-section" ]
                [ h2 [ class "section-title" ]
                    [ text "Printers"
                    , button [ class "link-button", onClick ScanPrinters ] [ text "Scan again" ]
                    ]
                , printers model
                ]
            ]
        ]



-- PRINTERS


{-| One printer as the page shows it: what the scan found, what has been set
for it, or both.
-}
type alias Row =
    { target : String
    , printer : Printer
    , connected : Bool
    , configured : Bool

    -- Whether the identifier names the unit or only the model. See
    -- `unstableNote`.
    , stable : Bool
    }


{-| Every USB label printer attached to this machine, and every one set up
before.

Printers are found, not typed in. The scan knows what is attached and how to
reach it, and an address written out from memory is only a way of getting it
wrong. A printer found but not set up says so and offers to add it; once added
its settings are there to change, and from then on it is the printer labels go
to, by that name, without being chosen again.

A printer set up earlier and not attached now is still listed, so its settings
are not lost to an unplugged cable, and it can be forgotten from here.

-}
printers : Model -> Html Msg
printers model =
    let
        rs =
            rows model
    in
    div [ class "printer-list" ]
        (List.map (printerCard model) rs ++ [ scanState model (List.isEmpty rs) ])


rows : Model -> List Row
rows model =
    let
        devices =
            Api.withDefault [] model.devices

        configured =
            Api.withDefault [] model.printers

        found device =
            let
                existing =
                    configured |> List.filter (\p -> p.transport == device.target) |> List.head
            in
            { target = device.target
            , printer = Maybe.withDefault (Api.printerFromDevice device) existing
            , connected = True
            , configured = existing /= Nothing
            , stable = device.stable
            }

        absent printer =
            { target = printer.transport
            , printer = printer
            , connected = False
            , configured = True
            , stable = True
            }

        seen p =
            List.any (\d -> d.target == p.transport) devices
    in
    List.map found devices
        ++ (configured |> List.filter (not << seen) |> List.map absent)


printerCard : Model -> Row -> Html Msg
printerCard model row =
    let
        printer =
            row.printer

        -- Created but not yet confirmed. Held until it is, so a second change
        -- does not create the printer twice.
        pending =
            row.configured && printer.id == ""
    in
    div [ Attr.classList [ ( "printer-card", True ), ( "is-absent", not row.connected ) ] ]
        [ div [ class "printer-card-head" ]
            [ span
                [ Attr.classList [ ( "printer-status", True ), ( "is-connected", row.connected ) ] ]
                [ text
                    (if row.connected then
                        "Attached"

                     else
                        "Not attached"
                    )
                ]
            , span [ class "device-target mono" ] [ text row.target ]
            , unstableNote row
            , if row.connected then
                text ""

              else
                button
                    [ class "link-button"
                    , onClick (RemovePrinter printer.id)
                    , Attr.disabled pending
                    ]
                    [ text "Forget" ]
            ]
        , if row.configured then
            settingsFields model printer pending

          else
            div [ class "printer-card-add" ]
                [ p [ class "hint" ] [ text ("Found " ++ printer.name ++ ". Add it to print on it.") ]
                , button [ class "button button-primary", onClick (SetPrinter printer) ] [ text "Add printer" ]
                ]
        ]


settingsFields : Model -> Printer -> Bool -> Html Msg
settingsFields model printer pending =
    div [ class "printer-card-fields" ]
        [ field "Name"
            [ input
                [ class "input printer-name-input"
                , Attr.disabled pending
                , value printer.name
                , committed
                    (\raw ->
                        if String.trim raw == "" then
                            Nothing

                        else
                            Just (SetPrinter { printer | name = String.trim raw })
                    )
                ]
                []
            ]
        , field "Label size"
            [ select
                [ class "select"
                , Attr.disabled pending
                , onInput (\v -> SetPrinter { printer | mediaId = v })
                ]
                (option [ value "", Attr.selected (printer.mediaId == "") ] [ text "Not set" ]
                    :: List.map (sizeOption printer.mediaId) (Types.bySize (Api.withDefault [] model.media))
                )
            ]
        , field "Rotation"
            [ select
                [ class "select"
                , Attr.disabled pending
                , Attr.title "Which edge of the label leaves the printer first. Neither is more correct; it depends on how the printer is set up."
                , onInput (\v -> SetPrinter { printer | rotate180 = v == "180" })
                ]
                [ option [ value "0", Attr.selected (not printer.rotate180) ] [ text "0°" ]
                , option [ value "180", Attr.selected printer.rotate180 ] [ text "180°" ]
                ]
            ]
        , field "Shift (mm)"
            [ input
                [ class "input input-number"
                , type_ "number"
                , Attr.step "0.5"
                , Attr.min "-10"
                , Attr.max "10"
                , Attr.disabled pending
                , Attr.title "Moves the print across the label. Positive moves it right as the label comes out, negative left. Use it when centred text comes out off centre."
                , value (String.fromFloat printer.offsetXMm)
                , committed
                    (\raw ->
                        String.toFloat (String.trim raw)
                            |> Maybe.map (\mm -> SetPrinter { printer | offsetXMm = clamp -10 10 mm })
                    )
                ]
                []
            ]
        , field "Heat (0–15)"
            [ number pending 0 15 printer.density (\n -> SetPrinter { printer | density = n }) ]
        , field "Speed (ips)"
            [ number pending 1 12 printer.speed (\n -> SetPrinter { printer | speed = n }) ]
        ]


{-| A number saved when it is committed rather than on every keystroke, so
clearing the field to type a new value does not send a heat of nothing.
Something that is not a number is ignored rather than becoming zero: a heat of
0 prints nothing at all.
-}
number : Bool -> Int -> Int -> Int -> (Int -> Msg) -> Html Msg
number disabled low high current toMsg =
    input
        [ class "input input-number"
        , type_ "number"
        , Attr.min (String.fromInt low)
        , Attr.max (String.fromInt high)
        , Attr.disabled disabled
        , value (String.fromInt current)
        , committed (String.trim >> String.toInt >> Maybe.map (clamp low high >> toMsg))
        ]
        []


{-| Fire when a field is committed — Enter or leaving it — with the value it
was committed with, or not at all if the value is not one to save.
-}
committed : (String -> Maybe Msg) -> Html.Attribute Msg
committed toMsg =
    on "change"
        (targetValue
            |> D.andThen
                (\raw ->
                    case toMsg raw of
                        Just msg ->
                            D.succeed msg

                        Nothing ->
                            D.fail "nothing to save"
                )
        )


sizeOption : String -> Media -> Html Msg
sizeOption current media =
    option [ value media.id, Attr.selected (media.id == current) ]
        [ text (String.fromFloat media.widthMm ++ " × " ++ String.fromFloat media.heightMm ++ " mm") ]


{-| What the scan is doing, when it has something to say.
-}
scanState : Model -> Bool -> Html Msg
scanState model empty =
    case model.devices of
        Loading ->
            p [ class "hint" ] [ text "Looking for printers…" ]

        Failure _ ->
            p [ class "hint" ] [ text "Could not look for attached printers." ]

        Success [] ->
            if empty then
                p [ class "hint" ] [ text "No USB printers attached. Plug one in and scan again." ]

            else
                text ""

        _ ->
            text ""


{-| An identifier that names the model rather than the unit.

With one printer of a kind it works and survives replugging. With two it would
find whichever the driver enumerates first, and that is worth saying before
someone sets up both.

-}
unstableNote : Row -> Html Msg
unstableNote row =
    if row.stable then
        text ""

    else
        span
            [ class "device-warning"
            , Attr.title "This printer reports no serial number, so it is identified by its model. Two of the same model cannot be told apart."
            ]
            [ text "no serial" ]


field : String -> List (Html Msg) -> Html Msg
field name controls =
    div [ class "inline-field" ]
        (label [ class "field-label" ] [ text name ] :: controls)
