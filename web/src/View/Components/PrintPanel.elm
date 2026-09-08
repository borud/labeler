module View.Components.PrintPanel exposing (view)

{-| The right-hand panel: fields, and where the label goes.

Fields come first because they change what the preview shows, and the preview is
the thing being looked at. The destination comes second because it is chosen
once and then left alone.

A field is any `{{name}}` written into a text, barcode or QR value. There is no
step for adding one — typing the braces is the step — so this panel lists what
the label already refers to rather than offering a form for declaring things.

-}

import Api exposing (Destination(..), Device, RemoteData(..))
import Dict
import Html exposing (Html, a, button, div, input, label, option, optgroup, p, select, span, text)
import Html.Attributes as Attr exposing (class, classList, disabled, href, placeholder, selected, title, type_, value)
import Html.Events exposing (onClick, onInput)
import Model exposing (Editor, Model)
import Types exposing (Printer)
import Update exposing (Msg(..))
import View.Components.Icons as Icons


view : Model -> Editor -> Html Msg
view model editor =
    div [ class "print-panel" ]
        [ div [ class "panel-header" ]
            [ div [ class "panel-title" ] [ text "Print" ]
            , p [ class "panel-subtitle" ]
                [ text "The bitmap sent to the printer is the one in the preview." ]
            ]
        , div [ class "panel-body" ]
            [ fields editor
            , destination model editor
            ]
        , div [ class "panel-foot" ]
            [ printButton model editor
            , explanation model editor
            ]
        ]



-- FIELDS


fields : Editor -> Html Msg
fields editor =
    let
        slots =
            Types.slotsIn editor.label
    in
    if List.isEmpty slots then
        div [ class "panel-section" ]
            [ sectionTitle "Fields" (Just "none yet")
            , p [ class "hint" ]
                [ text "Write {{name}} into any text, barcode or QR value and it becomes a field." ]
            ]

    else
        div [ class "panel-section" ]
            [ sectionTitle "Fields" (Just "one object can hold several")
            , div [ class "field-cards" ] (List.map (fieldCard editor) slots)
            ]


{-| One field: what it is, and what it says unless told otherwise.

The value belongs to the label rather than to this session, so it is the same
value at the printer as it is on the canvas. Two boxes — one for the preview and
one for the print — would be two things to keep in step and one of them would be
a lie.

Leaving it empty is a real choice: the print screen then asks for a value and
will not print without one. That is what a field with no value means, so there
is nothing to declare and no bookkeeping to press a button about.

-}
fieldCard : Editor -> String -> Html Msg
fieldCard editor name =
    let
        param =
            paramFor editor name
    in
    div [ class "field-card" ]
        [ div [ class "field-card-head" ]
            [ span [ class "field-name mono" ] [ text ("{{" ++ name ++ "}}") ]
            , kindSelect param
            ]
        , kindFields param
        , case param.kind of
            Types.ParamDate ->
                -- A date has no value to give: it is whatever the clock says at
                -- the moment of printing, so the canvas already shows the real
                -- thing.
                p [ class "hint" ] [ text "Taken from the clock when it prints." ]

            _ ->
                input
                    [ class "input"
                    , placeholder "Value, or leave empty to fill in at print time"
                    , value param.default
                    , onInput (\v -> UpdateField name (\p -> { p | default = v }))
                    , Attr.attribute "aria-label" ("Value for " ++ name)
                    ]
                    []
        ]


{-| A field's declaration, or what it would be if it had one.

An undeclared field is text with no default, which is exactly what
`Types.newParam` describes, so the two cases need no separate handling
downstream.

-}
paramFor : Editor -> String -> Types.ParamDef
paramFor editor name =
    editor.label.params
        |> List.filter (\p -> p.name == name)
        |> List.head
        |> Maybe.withDefault (Types.newParam name)


kindSelect : Types.ParamDef -> Html Msg
kindSelect param =
    select
        [ class "select select-narrow"
        , Attr.attribute "aria-label" ("Type of " ++ param.name)
        , onInput (\v -> UpdateField param.name (\p -> { p | kind = Types.paramKindFrom v }))
        ]
        (List.map (kindOption param.kind) [ Types.ParamText, Types.ParamDate, Types.ParamNumber ])


kindOption : Types.ParamKind -> Types.ParamKind -> Html Msg
kindOption current kind =
    option [ value (Types.paramKindToString kind), Attr.selected (kind == current) ]
        [ text
            (case kind of
                Types.ParamText ->
                    "Text"

                Types.ParamDate ->
                    "Date"

                Types.ParamNumber ->
                    "Number"
            )
        ]


{-| The settings that only make sense for one type of field.
-}
kindFields : Types.ParamDef -> Html Msg
kindFields param =
    case param.kind of
        Types.ParamText ->
            text ""

        Types.ParamDate ->
            div [ class "field-settings" ]
                [ setting "Format"
                    [ input
                        [ class "input mono"
                        , value param.format
                        , Attr.placeholder "%Y-%m-%d"
                        , title "%Y year, %m month, %d day, %b Jan, %B January, %H:%M:%S time, %% a literal percent."
                        , onInput (\v -> UpdateField param.name (\p -> { p | format = v }))
                        ]
                        []
                    ]
                , setting "Offset (days)"
                    [ input
                        [ class "input input-number numeric"
                        , type_ "number"
                        , value (String.fromInt param.offsetDays)
                        , title "Added to today. An expiry date a year out is 365."
                        , onInput (\v -> UpdateField param.name (\p -> { p | offsetDays = Maybe.withDefault p.offsetDays (String.toInt v) }))
                        ]
                        []
                    ]
                ]

        Types.ParamNumber ->
            div [ class "field-settings" ]
                [ setting "Digits"
                    [ input
                        [ class "input input-number numeric"
                        , type_ "number"
                        , Attr.min "0"
                        , value (String.fromInt param.digits)
                        , title "Pad with leading zeroes to at least this many digits, counting the whole part only."
                        , onInput (\v -> UpdateField param.name (\p -> { p | digits = max 0 (Maybe.withDefault p.digits (String.toInt v)) }))
                        ]
                        []
                    ]
                , setting "Decimals"
                    [ input
                        [ class "input input-number numeric"
                        , type_ "number"
                        , Attr.min "0"
                        , value (String.fromInt param.decimals)
                        , onInput (\v -> UpdateField param.name (\p -> { p | decimals = max 0 (Maybe.withDefault p.decimals (String.toInt v)) }))
                        ]
                        []
                    ]
                ]


setting : String -> List (Html Msg) -> Html Msg
setting name controls =
    div [ class "field-setting" ]
        (label [ class "panel-label" ] [ text name ] :: controls)


-- WHERE IT GOES


destination : Model -> Editor -> Html Msg
destination model editor =
    let
        configured =
            Api.withDefault [] model.printers

        found =
            Api.withDefault [] model.devices
    in
    div [ class "panel-section" ]
        [ sectionTitle "Destination" Nothing
        , if List.isEmpty configured && List.isEmpty found then
            div [ class "panel-notice" ]
                [ p [ class "hint" ] [ text "No printer found or configured." ]
                , a [ class "button", href "/settings" ] [ text "Add one" ]
                ]

          else
            div []
                [ div [ class "panel-field" ]
                    [ label [ class "panel-label" ] [ text "Printer" ]
                    , select
                        [ class "select"
                        , onInput SelectDestination
                        , Attr.attribute "aria-label" "Printer"
                        ]
                        (group "Attached now" (List.map (deviceOption editor) found)
                            ++ group "Configured" (List.map (printerOption editor) configured)
                        )
                    ]
                , chosenDetail model editor
                , div [ class "panel-field" ]
                    [ label [ class "panel-label" ] [ text "Copies" ]
                    , input
                        [ class "input input-number numeric"
                        , type_ "number"
                        , Attr.min "1"
                        , value editor.copies
                        , onInput SetCopies
                        ]
                        []
                    ]
                ]
        ]


{-| Only label a group when there is something in it, and only when both kinds
are present — a single list of printers does not need a heading over it.
-}
group : String -> List (Html Msg) -> List (Html Msg)
group name options =
    if List.isEmpty options then
        []

    else
        [ optgroup [ Attr.attribute "label" name ] options ]


deviceOption : Editor -> Device -> Html Msg
deviceOption editor device =
    option
        [ value ("device:" ++ device.id)
        , selected (editor.destination == Just (Discovered device.id))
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
            Api.withDefault [] model.devices

        storedByID id =
            configured
                |> List.filter (\p -> p.id == id)
                |> List.head
                |> Maybe.map (\p -> ( p.name, p.transport ))

        byID id =
            found
                |> List.filter (\d -> d.id == id)
                |> List.head
                |> Maybe.map (\d -> ( Api.deviceName d, d.target ))
    in
    case editor.destination of
        Just (Configured id) ->
            storedByID id

        Just (Discovered id) ->
            byID id

        Nothing ->
            case ( configured, found ) of
                ( [ only ], _ ) ->
                    Just ( only.name, only.transport )

                ( [], [ only ] ) ->
                    Just ( Api.deviceName only, only.target )

                _ ->
                    Nothing


printButton : Model -> Editor -> Html Msg
printButton model editor =
    let
        unfilled =
            not (List.isEmpty (Types.missingValues editor.label Dict.empty))
    in
    button
        [ class "button button-primary button-block button-icon"
        , onClick Print

        -- Two things that used to stop this no longer do. A label with fields
        -- still to fill in goes to the screen where they are filled in, which
        -- is what the button is for. Unsaved changes get saved on the way,
        -- because the press already said what the user wanted and the printer
        -- works from the stored label. Only a printer that does not exist, and
        -- a save already in flight, hold it.
        , disabled (not unfilled && (chosen model editor == Nothing || editor.saving))
        ]
        [ Icons.print
        , span []
            [ text
                (if editor.saving then
                    "Saving…"

                 else if unfilled then
                    "Fill in and print…"

                 else if editor.dirty then
                    "Save and print"

                 else
                    "Print"
                )
            ]
        ]


{-| Why the print button is off.

The printer renders the saved label, not the working copy, so printing with
unsaved changes would produce something the user is not looking at. Saying so is
better than a disabled button with no explanation.

-}
explanation : Model -> Editor -> Html Msg
explanation model editor =
    if not (List.isEmpty (Types.missingValues editor.label Dict.empty)) then
        p [ class "hint" ] [ text "Some fields have no value yet." ]

    else if editor.dirty then
        p [ class "hint" ] [ text "The changes are saved on the way: the printer works from the stored label." ]

    else if chosen model editor == Nothing then
        text ""

    else
        p [ class "hint" ] [ text "Prints the label as shown." ]


sectionTitle : String -> Maybe String -> Html Msg
sectionTitle name aside =
    div [ class "section-title" ]
        [ text name
        , case aside of
            Just note ->
                span [ class "section-aside" ] [ text note ]

            Nothing ->
                text ""
        ]
