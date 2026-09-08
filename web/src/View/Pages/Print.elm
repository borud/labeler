module View.Pages.Print exposing (view)

{-| Filling a label in and sending it to the printer.

A separate screen from the editor because it is a separate job. Designing
changes what the label says; printing fills in the parts that were left to be
decided and commits paper to it. Keeping them apart means the run cannot alter
the document on its way out, and that the person doing the printing is not
looking at a canvas full of handles they have no reason to touch.

The preview is the label as it will actually print, values substituted, taken
from the same renderer that produces the bytes.

-}

import Api exposing (Destination(..), Device, RemoteData(..))
import Dict exposing (Dict)
import Html exposing (Html, button, div, img, input, label, optgroup, option, p, select, span, text)
import Html.Attributes as Attr exposing (class, disabled, placeholder, selected, src, title, type_, value)
import Html.Events exposing (onClick, onInput)
import Model exposing (Model, Run)
import Types exposing (Media, Printer)
import Update exposing (Msg(..))
import View.Components.AppBar as AppBar
import View.Components.Icons as Icons


view : Model -> Run -> Html Msg
view model run =
    div [ class "page" ]
        [ AppBar.view model
            [ span [ class "document-title" ] [ text run.label.name ]
            , span [ class "run-note" ] [ text "Printing" ]
            ]
        , div [ class "run" ]
            [ div [ class "run-preview" ]
                [ div [ class "section-title" ] [ text "What will print" ]
                , case run.preview of
                    Success preview ->
                        img [ class "run-image", src preview.png, Attr.alt run.label.name ] []

                    Failure err ->
                        p [ class "failure" ] [ text err ]

                    _ ->
                        p [ class "hint" ] [ text "Rendering…" ]
                , p [ class "hint" ] [ text (dimensions run.label) ]
                ]
            , div [ class "run-panel" ]
                [ fields model run
                , destination model run
                , scanCheck run
                , stockCheck model run
                , printButton model run
                ]
            ]
        ]


-- FIELDS


fields : Model -> Run -> Html Msg
fields model run =
    let
        slots =
            Types.slotsIn run.label
    in
    if List.isEmpty slots then
        div [ class "run-section" ]
            [ div [ class "section-title" ] [ text "Fields" ]
            , p [ class "hint" ] [ text "This label has none. It prints the same every time." ]
            ]

    else
        div [ class "run-section" ]
            [ div [ class "section-title" ] [ text "Fields" ]
            , missingNotice run
            , div [ class "field-cards" ] (List.map (fieldCard run) slots)
            ]


{-| Fields still to fill in.

The preview stands the field's own name in so the label is still drawable, which
means the picture cannot be trusted to show what is missing. Saying so, and
holding the print, is what keeps a placeholder off the paper.

-}
missingNotice : Run -> Html Msg
missingNotice run =
    case Types.missingValues run.label run.values of
        [] ->
            text ""

        [ one ] ->
            div [ class "run-check is-wrong" ] [ text (one ++ " needs a value.") ]

        missing ->
            div [ class "run-check is-wrong" ]
                [ text (String.fromInt (List.length missing) ++ " fields need a value.") ]


fieldCard : Run -> String -> Html Msg
fieldCard run name =
    div [ class "field-card" ]
        [ div [ class "field-card-head" ]
            [ span [ class "field-name mono" ] [ text ("{{" ++ name ++ "}}") ] ]
        , if (paramFor run name).kind == Types.ParamDate then
            p [ class "hint" ] [ text "Taken from the clock when it prints." ]

          else
            input
                [ class "input"
                , placeholder "Value"
                , value (Maybe.withDefault "" (Dict.get name run.values))
                , onInput (SetPrintValue name)
                , Attr.attribute "aria-label" ("Value for " ++ name)
                ]
                []
        ]


paramFor : Run -> String -> Types.ParamDef
paramFor run name =
    run.label.params
        |> List.filter (\p -> p.name == name)
        |> List.head
        |> Maybe.withDefault (Types.newParam name)


-- WHERE IT GOES


destination : Model -> Run -> Html Msg
destination model run =
    let
        configured =
            Api.withDefault [] model.printers

        found =
            Api.withDefault [] model.devices
    in
    div [ class "run-section" ]
        [ div [ class "section-title" ] [ text "Printer" ]
        , if List.isEmpty configured && List.isEmpty found then
            p [ class "hint" ] [ text "No printer found or configured." ]

          else
            div []
                [ select
                    [ class "select"
                    , onInput SetPrintDestination
                    , Attr.attribute "aria-label" "Printer"
                    ]
                    (option [ value "", selected (run.destination == Nothing) ] [ text "Choose a printer" ]
                        :: (group "Attached now" (List.map (deviceOption run) found)
                                ++ group "Configured" (List.map (printerOption run) configured)
                           )
                    )
                , div [ class "run-copies" ]
                    [ label [ class "panel-label" ] [ text "Copies" ]
                    , input
                        [ class "input input-number numeric"
                        , type_ "number"
                        , Attr.min "1"
                        , value run.copies
                        , onInput SetPrintCopies
                        ]
                        []
                    ]
                ]
        ]


group : String -> List (Html Msg) -> List (Html Msg)
group name options =
    if List.isEmpty options then
        []

    else
        [ optgroup [ Attr.attribute "label" name ] options ]


deviceOption : Run -> Device -> Html Msg
deviceOption run device =
    option
        [ value ("device:" ++ device.target)
        , selected (run.destination == Just (Discovered device.target))
        ]
        [ text (Api.deviceName device) ]


printerOption : Run -> Printer -> Html Msg
printerOption run printer =
    option
        [ value ("printer:" ++ printer.id)
        , selected (run.destination == Just (Configured printer.id))
        ]
        [ text printer.name ]



-- THE SCAN CHECK


{-| Codes whose modules came out too small to read.

This belongs here more than anywhere else in the application. A symbol too fine
to scan costs nothing on screen and nothing at the printer: it is discovered by
someone standing at a scanner with a box of finished labels, which is the most
expensive place to find out. The check is a rule of thumb rather than a
specification, so it warns and never refuses.

The measurement comes from the render rather than from the document, because the
module size in the document is a request. A code that had to shrink to fit its
box prints at whatever it shrank to, and that is the number that has to scan.

-}
scanCheck : Run -> Html Msg
scanCheck run =
    case run.preview of
        Success preview ->
            case unscannable run preview of
                [] ->
                    text ""

                offenders ->
                    div [ class "run-check is-wrong" ]
                        [ text (describeUnscannable run.label.dpi offenders) ]

        _ ->
            text ""


{-| Every code in the label whose printed module is below the threshold, with
the module size it printed at.
-}
unscannable : Run -> Api.Preview -> List ( String, Int )
unscannable run preview =
    run.label.objects
        |> List.filterMap
            (\object ->
                Dict.get object.id preview.sizes
                    |> Maybe.andThen
                        (\size ->
                            if size.moduleDots > 0 && not (Types.scannable size.moduleDots run.label.dpi) then
                                Just ( describeObject object, size.moduleDots )

                            else
                                Nothing
                        )
            )


describeUnscannable : Int -> List ( String, Int ) -> String
describeUnscannable dpi offenders =
    let
        measurement ( _, moduleDots ) =
            String.fromFloat (toFloat (round (Types.moduleWidthMm moduleDots dpi * 100)) / 100)
    in
    case offenders of
        [ ( name, moduleDots ) ] ->
            name
                ++ " prints at "
                ++ measurement ( name, moduleDots )
                ++ " mm per module, which may be too fine to scan."

        _ ->
            String.fromInt (List.length offenders)
                ++ " codes print at modules too fine to scan reliably."


{-| A code named the way the object list names it, so the warning points at
something findable rather than at an internal id.
-}
describeObject : Types.Object -> String
describeObject object =
    if object.name /= "" then
        object.name

    else
        case object.props of
            Types.Barcode data ->
                if data.data /= "" then
                    "The barcode " ++ data.data

                else
                    "The barcode"

            Types.Qr _ ->
                "The QR code"

            _ ->
                object.id



-- THE STOCK CHECK


{-| Whether the roll in the printer is the one this label was drawn for.

A label sized for other stock jams, prints off the edge, or wastes the run. The
check is only possible when someone has said what is loaded, so an unknown stays
quiet rather than warning about everything.

-}
stockCheck : Model -> Run -> Html Msg
stockCheck model run =
    case chosenPrinter model run of
        Just printer ->
            if printer.mediaId == "" then
                div [ class "run-check" ]
                    [ p [ class "hint" ]
                        [ text "Nobody has said what stock this printer is loaded with, so the size cannot be checked." ]
                    ]

            else if printer.mediaId == run.label.mediaId then
                div [ class "run-check is-ok" ]
                    [ text ("Loaded with " ++ mediaName model printer.mediaId ++ ", which is what this label is drawn for.") ]

            else
                div [ class "run-check is-wrong" ]
                    [ text
                        ("This label is drawn for "
                            ++ mediaName model run.label.mediaId
                            ++ ", and the printer is loaded with "
                            ++ mediaName model printer.mediaId
                            ++ "."
                        )
                    ]

        Nothing ->
            text ""


{-| A configured printer, if that is what was chosen.

A device picked straight from discovery has no stored settings, so there is
nothing to check against — printing to it is deliberately still allowed, because
plugging a printer in and pressing print is a thing people do.

-}
chosenPrinter : Model -> Run -> Maybe Printer
chosenPrinter model run =
    case run.destination of
        Just (Configured id) ->
            Api.withDefault [] model.printers
                |> List.filter (\p -> p.id == id)
                |> List.head

        _ ->
            Nothing


mediaName : Model -> String -> String
mediaName model id =
    case List.filter (\m -> m.id == id) (Api.withDefault [] model.media) of
        first :: _ ->
            first.name

        [] ->
            "unknown stock"


printButton : Model -> Run -> Html Msg
printButton model run =
    let
        wrongStock =
            case chosenPrinter model run of
                Just printer ->
                    printer.mediaId /= "" && printer.mediaId /= run.label.mediaId

                Nothing ->
                    False

        copies =
            max 1 (Maybe.withDefault 1 (String.toInt run.copies))

        unfilled =
            not (List.isEmpty (Types.missingValues run.label run.values))
    in
    div [ class "run-action" ]
        [ button
            [ class "button button-primary button-block button-icon"
            , onClick RunPrint
            , disabled (run.destination == Nothing || run.printing || wrongStock || unfilled)
            ]
            [ Icons.print
            , span []
                [ text
                    (if run.printing then
                        "Printing…"

                     else if copies == 1 then
                        "Print"

                     else
                        "Print " ++ String.fromInt copies ++ " labels"
                    )
                ]
            ]
        , if wrongStock then
            p [ class "hint" ] [ text "Change the loaded stock in settings, or choose another printer." ]

          else if unfilled then
            p [ class "hint" ] [ text "The preview stands the field's name in. That is not what should be printed." ]

          else
            text ""
        ]


dimensions : Types.Label -> String
dimensions label =
    let
        mm dots =
            String.fromFloat (toFloat (round (Types.dotsToMm dots label.dpi * 10)) / 10)
    in
    mm label.widthDots
        ++ " × "
        ++ mm label.heightDots
        ++ " mm · "
        ++ String.fromInt label.widthDots
        ++ " × "
        ++ String.fromInt label.heightDots
        ++ " dots"
