module View.Pages.Settings exposing (view)

{-| Label stock and printer configuration.
-}

import Api exposing (Device, RemoteData(..))
import Html exposing (Html, a, button, div, form, h1, h2, input, label, li, option, p, select, span, table, tbody, td, text, th, thead, tr, ul)
import Html.Attributes as Attr exposing (class, href, placeholder, type_, value)
import Html.Events exposing (custom, onCheck, onClick, onInput, onSubmit, stopPropagationOn)
import Json.Decode as D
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
                [ Remote.view model.printers (printerTable model)
                , detected model
                , printerForm model forms
                ]
            ]
        , printerModal model forms
        ]




-- THE PRINTER MODAL
--
-- A printer is a physical thing with settings that have to match how it is set
-- up, and getting one wrong wastes labels rather than pixels. That is worth
-- blocking for, which is what a modal is for. Nothing else in this application
-- uses one.


printerModal : Model -> Forms -> Html Msg
printerModal model forms =
    case forms.editing of
        Nothing ->
            text ""

        Just draft ->
            div [ class "modal-scrim", onClick CloseModal ]
                [ div
                    -- The scrim dismisses; the sheet on top of it must not, or
                    -- every click inside the form would close the form.
                    [ class "modal", stopPropagationOn "click" (D.succeed ( NoOp, True )) ]
                    [ div [ class "modal-head" ]
                        [ div [ class "modal-title" ] [ text draft.name ]
                        , button [ class "modal-close", onClick CloseModal, Attr.attribute "aria-label" "Close" ]
                            [ text "×" ]
                        ]
                    , div [ class "modal-body" ]
                        [ modalField "Name"
                            [ input
                                [ class "input"
                                , value draft.name
                                , onInput (\v -> SetDraft (\d -> { d | name = v }))
                                ]
                                []
                            ]
                        , modalField "Transport"
                            [ input
                                [ class "input mono"
                                , value draft.transport
                                , onInput (\v -> SetDraft (\d -> { d | transport = v }))
                                ]
                                []
                            ]
                        , loadedStock model draft
                        , div [ class "modal-row" ]
                            [ modalField "Heat (0–15)"
                                [ input
                                    [ class "input numeric"
                                    , type_ "number"
                                    , Attr.min "0"
                                    , Attr.max "15"
                                    , value draft.density
                                    , onInput (\v -> SetDraft (\d -> { d | density = v }))
                                    ]
                                    []
                                ]
                            , modalField "Speed (ips)"
                                [ input
                                    [ class "input numeric"
                                    , type_ "number"
                                    , Attr.min "1"
                                    , value draft.speed
                                    , onInput (\v -> SetDraft (\d -> { d | speed = v }))
                                    ]
                                    []
                                ]
                            ]
                        , modalField "Orientation"
                            [ label [ class "checkbox" ]
                                [ input
                                    [ type_ "checkbox"
                                    , Attr.checked draft.rotate180
                                    , onCheck (\v -> SetDraft (\d -> { d | rotate180 = v }))
                                    ]
                                    []
                                , span [] [ text "Rotate 180°" ]
                                ]
                            , p [ class "hint" ]
                                [ text "Swaps which edge of the label leaves the printer first. Neither is more correct; it depends on how the printer is set up." ]
                            ]
                        ]
                    , div [ class "modal-foot" ]
                        [ button [ class "button", onClick CloseModal ] [ text "Cancel" ]
                        , button
                            [ class "button button-primary"
                            , onClick SavePrinter
                            , Attr.disabled draft.saving
                            ]
                            [ text
                                (if draft.saving then
                                    "Saving…"

                                 else
                                    "Save"
                                )
                            ]
                        ]
                    ]
                ]


{-| Which roll is in the machine.

Everything about a job depends on it — the size of a new label, whether an
existing one fits, how the printer finds the gap — and the answer is only ever
known by someone standing next to the printer. So it is asked here, and the
stock can be defined here too: sending someone to another part of the page to
define a roll and back again to select it is three navigations to answer one
question.

-}
loadedStock : Model -> Model.PrinterDraft -> Html Msg
loadedStock model draft =
    let
        stock =
            Api.withDefault [] model.media
    in
    div [ class "modal-field" ]
        [ label [ class "panel-label" ] [ text "Loaded with" ]
        , if draft.addingMedia then
            text ""

          else
            div [ class "modal-row" ]
                [ select
                    [ class "select"
                    , Attr.attribute "aria-label" "Loaded stock"
                    , onInput
                        (\v ->
                            if v == addStockValue then
                                SetDraft (\d -> { d | addingMedia = True })

                            else
                                SetDraft (\d -> { d | mediaId = v })
                        )
                    ]
                    (option [ value "", Attr.selected (draft.mediaId == "") ] [ text "Not set" ]
                        :: List.map (stockOption draft.mediaId) stock
                        ++ [ option [ value addStockValue ] [ text "Add stock…" ] ]
                    )
                ]
        , if draft.addingMedia then
            newStock model

          else
            text ""
        ]


dimensions : Media -> String
dimensions media =
    String.fromFloat media.widthMm ++ " × " ++ String.fromFloat media.heightMm ++ " mm"


addStockValue : String
addStockValue =
    "\u{0000}add"


stockOption : String -> Media -> Html Msg
stockOption current media =
    option [ value media.id, Attr.selected (media.id == current) ]
        [ text (media.name ++ " — " ++ dimensions media) ]


{-| Defining a roll from inside the modal.

This is the same form as the one on the page, bound to the same fields, so there
is one definition of what a stock is. When it is submitted the new stock becomes
this printer's, which is the only reason anyone opened it from here.

-}
newStock : Model -> Html Msg
newStock model =
    div [ class "modal-substep" ]
        [ div [ class "section-title" ] [ text "New stock" ]
        , mediaForm (Maybe.withDefault Model.emptyForms (Model.formsOf model))
        , button
            [ class "link-button"
            , onClick (SetDraft (\d -> { d | addingMedia = False }))
            ]
            [ text "Cancel and pick from the list" ]
        ]


modalField : String -> List (Html Msg) -> Html Msg
modalField name controls =
    div [ class "modal-field" ]
        (label [ class "panel-label" ] [ text name ] :: controls)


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


printerTable : Model -> List Printer -> Html Msg
printerTable model printers =
    if List.isEmpty printers then
        p [ class "empty" ] [ text "No printers configured yet." ]

    else
        table [ class "table" ]
            [ thead []
                [ tr []
                    [ th [] [ text "Name" ]
                    , th [] [ text "Transport" ]
                    , th [] [ text "Loaded with" ]
                    , th [] [ text "Heat" ]
                    , th [] [ text "Speed" ]
                    , th [] [ text "Rotated" ]
                    , th [] []
                    ]
                ]
            , tbody [] (List.map (printerRow model) printers)
            ]


{-| The whole row opens the printer, because everything in it is editable and
picking one cell to be the handle would be arbitrary.
-}
printerRow : Model -> Printer -> Html Msg
printerRow model printer =
    tr [ class "clickable-row", onClick (EditPrinter printer) ]
        [ td [] [ text printer.name ]
        , td [] [ span [ class "mono" ] [ text printer.transport ] ]
        , td [] [ loadedWith model printer ]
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
            [ button
                [ class "button button-danger"
                , stopPropagationOn "click" (D.succeed ( RemovePrinter printer.id, True ))
                ]
                [ text "Remove" ]
            ]
        ]


{-| What stock this printer is loaded with.

Unknown is a real state and is shown as one. A printer nobody has told us about
is not a printer loaded with nothing, and pretending otherwise would put a
warning on every job.

-}
loadedWith : Model -> Printer -> Html Msg
loadedWith model printer =
    case mediaNamed model printer.mediaId of
        Just media ->
            text media.name

        Nothing ->
            span [ class "unset" ] [ text "not set" ]


mediaNamed : Model -> String -> Maybe Media
mediaNamed model id =
    Api.withDefault [] model.media
        |> List.filter (\m -> m.id == id)
        |> List.head


{-| Printers plugged into this machine.

Adding one by hand means writing out a transport URL, which nobody knows from
memory and which is easy to get subtly wrong. The server can already see what is
attached — the editor's print panel has been using the same discovery all
along — so the add form offers what it found and fills itself in.

What gets stored is the printer's identifier rather than the port it is on
today, so unplugging it and putting it in another socket does not orphan the
configuration.

-}
detected : Model -> Html Msg
detected model =
    div [ class "detected" ]
        [ div [ class "section-title" ]
            [ text "Attached now"
            , button [ class "link-button", onClick ScanPrinters ] [ text "Scan again" ]
            ]
        , case model.devices of
            Loading ->
                p [ class "hint" ] [ text "Looking…" ]

            Failure _ ->
                p [ class "hint" ]
                    [ text "Could not look for attached printers. Add one by transport below." ]

            Success [] ->
                p [ class "hint" ]
                    [ text "Nothing attached, or this build cannot see USB printers. Add one by transport below." ]

            Success devices ->
                div [ class "device-list" ] (List.map (deviceRow model) devices)

            NotAsked ->
                text ""
        ]


deviceRow : Model -> Device -> Html Msg
deviceRow model device =
    let
        target =
            Api.deviceTarget device
    in
    div [ class "device-row" ]
        [ div [ class "device-main" ]
            [ span [ class "device-name" ] [ text (Api.deviceName device) ]
            , span [ class "device-target mono" ] [ text target ]
            ]
        , unstableNote device
        , if alreadyConfigured model target then
            span [ class "device-added" ] [ text "Added" ]

          else
            button [ class "button", onClick (UseDevice device) ] [ text "Use this" ]
        ]


{-| An identifier that names the model rather than the unit.

With one printer of a kind it works and survives replugging, which is what makes
it worth storing anyway. With two it would find whichever the driver enumerates
first, and that is worth saying before someone configures both.

-}
unstableNote : Device -> Html Msg
unstableNote device =
    if device.stable then
        text ""

    else
        span
            [ class "device-warning"
            , Attr.title "This printer reports no serial number, so the identifier names its model. Two of the same model cannot be told apart."
            ]
            [ text "no serial" ]


alreadyConfigured : Model -> String -> Bool
alreadyConfigured model target =
    Api.withDefault [] model.printers
        |> List.any (\p -> p.transport == target)


printerForm : Model -> Forms -> Html Msg
printerForm model forms =
    let
        stock =
            Api.withDefault [] model.media
    in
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
            , field "Loaded with"
                [ select
                    [ class "select"
                    , Attr.attribute "aria-label" "Loaded stock"
                    , onInput (\v -> SetForm (\f -> { f | printerMediaId = v }))
                    ]
                    (option [ value "" ] [ text "Not set" ]
                        :: List.map (stockOption forms.printerMediaId) stock
                    )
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
        -- The driver's own transports, and only those. This list advertised a
        -- null:// that discards the job, which the library does not have: it
        -- was accepted here, stored, and then failed at the moment of printing
        -- with "no null transport in this build".
        [ helpItem "usb://" "a printer attached to this machine, found by discovery"
        , helpItem "file:///dev/usb/lp0" "a printer attached to this machine, by device"
        , helpItem "tcp://printer.local:9100" "a printer on the network"
        , helpItem "file:///tmp/job.tspl" "write the job to a file instead of printing it"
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
