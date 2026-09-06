module View.Pages.Browse exposing (view)

{-| The label library.

Cards rather than rows, and each card carries the label itself rendered small.
A list of names is no use for finding a label: people recognise the one they
want by looking at it, and the renderer that draws the preview is the same one
that drives the printer, so the picture is not an approximation of the label —
it is the label.

-}

import Api exposing (RemoteData(..))
import Dict
import Html exposing (Html, button, div, h1, h2, img, p, span, text)
import Html.Attributes as Attr exposing (class, src, title)
import Html.Events exposing (onClick)
import Model exposing (Model)
import Types exposing (Label, Media, Printer)
import Update exposing (Msg(..))
import View.Components.AppBar as AppBar
import View.Components.Icons as Icons
import View.Components.Remote as Remote


view : Model -> Html Msg
view model =
    div [ class "page" ]
        [ AppBar.view model []
        , div [ class "browse" ]
            [ div [ class "browse-header" ]
                [ h1 [] [ text "Labels" ]
                , newLabel model
                ]
            , Remote.view model.labels (labelGrid model)
            ]
        ]



-- MAKING ONE


{-| Starting a label means choosing what it will be printed on.

The stock loaded in a printer is offered first and on its own, because it is
almost always the answer: someone making a label is usually making it for the
roll that is in the machine. Everything else defined is behind "another size",
which keeps the common case one press and the rest available.

-}
newLabel : Model -> Html Msg
newLabel model =
    case model.media of
        Success [] ->
            p [ class "hint" ] [ text "Define some label stock before creating a label." ]

        Success stock ->
            div [ class "new-label" ]
                (case loadedStock model stock of
                    Just ( media, printer ) ->
                        button
                            [ class "button button-primary"
                            , onClick (CreateLabel media.id)
                            , title ("The stock loaded in " ++ printer.name ++ ".")
                            ]
                            [ text ("New label on " ++ media.name) ]
                            :: span [ class "new-label-prompt" ] [ text "or" ]
                            :: List.map (otherStock media) stock

                    Nothing ->
                        span [ class "new-label-prompt" ] [ text "New label on" ]
                            :: List.map (otherStock emptyMedia) stock
                )

        _ ->
            text ""


{-| The stock in the machine, if exactly one printer says what it is loaded
with.

Two printers loaded with different rolls have no single answer, so nothing is
offered rather than one of them being guessed at. Two loaded with the same roll
do have an answer, and it is the same either way.

-}
loadedStock : Model -> List Media -> Maybe ( Media, Printer )
loadedStock model stock =
    let
        loaded =
            Api.withDefault [] model.printers
                |> List.filter (\p -> p.mediaId /= "")

        distinct =
            loaded |> List.map .mediaId |> unique
    in
    case ( distinct, loaded ) of
        ( [ only ], first :: _ ) ->
            stock
                |> List.filter (\m -> m.id == only)
                |> List.head
                |> Maybe.map (\media -> ( media, first ))

        _ ->
            Nothing


unique : List String -> List String
unique =
    List.foldl
        (\name acc ->
            if List.member name acc then
                acc

            else
                acc ++ [ name ]
        )
        []


otherStock : Media -> Media -> Html Msg
otherStock loaded media =
    if media.id == loaded.id then
        text ""

    else
        button
            [ class "button"
            , onClick (CreateLabel media.id)
            , title (dimensions media)
            ]
            [ text media.name ]


emptyMedia : Media
emptyMedia =
    { id = "", name = "", widthMm = 0, heightMm = 0, gapMm = 0, offsetMm = 0, kind = Types.MediaGap }


dimensions : Media -> String
dimensions media =
    String.fromFloat media.widthMm ++ " × " ++ String.fromFloat media.heightMm ++ " mm"



-- THE LIBRARY


labelGrid : Model -> List Label -> Html Msg
labelGrid model labels =
    if List.isEmpty labels then
        p [ class "empty" ] [ text "No labels yet." ]

    else
        div [ class "label-grid" ] (List.map (card model) labels)


card : Model -> Label -> Html Msg
card model label =
    div [ class "label-card" ]
        [ div
            [ class "label-thumb", onClick (OpenLabel label.id), title "Open in the editor" ]
            [ img
                [ class "label-thumb-image"
                -- Stand-in values, so a template still draws. Without them a
                -- barcode made entirely of one field encodes to nothing and
                -- the whole thumbnail 400s.
                , src (Api.previewUrl label.id 1 0 (Types.previewValues label Dict.empty))
                , Attr.alt label.name
                , Attr.attribute "loading" "lazy"
                ]
                []
            ]
        , div [ class "label-card-body" ]
            [ div [ class "label-card-head" ]
                [ h2 [ class "label-name", onClick (OpenLabel label.id) ] [ text label.name ]
                , if label.isTemplate then
                    span [ class "badge" ] [ text "template" ]

                  else
                    text ""
                ]
            , p [ class "label-meta" ] [ text (meta model label) ]
            ]
        , div [ class "label-card-foot" ]
            [ button
                [ class "icon-button"
                , onClick (OpenPrint label.id)
                , title "Print this label"
                , Attr.attribute "aria-label" ("Print " ++ label.name)
                ]
                [ Icons.print ]
            , div [ class "label-card-spacer" ] []
            , button
                [ class "button button-danger"
                , onClick (DeleteLabel label.id)
                , title ("Delete " ++ label.name)
                ]
                [ text "Delete" ]
            ]
        ]


{-| Size first, in millimetres, because that is what a label is recognised by.
The number of fields is next, because a label with fields is a different kind of
thing to print.
-}
meta : Model -> Label -> String
meta model label =
    let
        mm dots =
            String.fromFloat (toFloat (round (Types.dotsToMm dots label.dpi * 10)) / 10)

        size =
            mm label.widthDots ++ " × " ++ mm label.heightDots ++ " mm"

        -- Stock is named only when the name says something the size did not.
        -- Most stock is named after its dimensions.
        stock =
            case List.filter (\m -> m.id == label.mediaId) (Api.withDefault [] model.media) of
                first :: _ ->
                    if String.replace " " "" first.name == String.replace " " "" size then
                        ""

                    else
                        " · " ++ first.name

                [] ->
                    ""

        fields =
            case List.length (Types.slotsIn label) of
                0 ->
                    ""

                1 ->
                    " · 1 field"

                n ->
                    " · " ++ String.fromInt n ++ " fields"
    in
    size ++ stock ++ fields
