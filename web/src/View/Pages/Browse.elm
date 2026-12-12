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
import Html exposing (Html, button, div, form, h1, h2, img, input, label, p, span, text)
import Html.Attributes as Attr exposing (class, id, placeholder, src, title, type_, value)
import Html.Events exposing (onClick, onInput, onSubmit, stopPropagationOn)
import Json.Decode as D
import Model exposing (Model, NewLabel)
import Types exposing (Label)
import Update exposing (Msg(..))
import View.Components.AppBar as AppBar
import View.Components.Icons as Icons
import View.Components.Remote as Remote
import View.Components.SizePicker as SizePicker


view : Model -> Maybe NewLabel -> Html Msg
view model dialog =
    div [ class "page" ]
        [ AppBar.view model []
        , div [ class "browse" ]
            [ div [ class "browse-header" ]
                [ h1 [] [ text "Labels" ]
                , button
                    [ class "button button-primary button-icon"
                    , onClick OpenNewLabel
                    , Attr.disabled (not (loaded model.media))
                    ]
                    [ Icons.plus, text "New label" ]
                ]
            , Remote.view model.labels (labelGrid model)
            ]
        , case dialog of
            Just d ->
                newLabelDialog model d

            Nothing ->
                text ""
        ]



-- MAKING ONE


loaded : RemoteData a -> Bool
loaded data =
    case data of
        Success _ ->
            True

        _ ->
            False


{-| Starting a label means choosing what it will be printed on.

A dialog rather than a row of buttons, because the choice is a picture: sizes
are told apart by their shape, and a size that is not there yet can be defined
without leaving. The stock loaded in the printer is already selected, so the
common case is still one press of Enter.

-}
newLabelDialog : Model -> NewLabel -> Html Msg
newLabelDialog model dialog =
    div [ class "modal-scrim", onClick CloseNewLabel ]
        [ form
            [ class "modal modal-wide"
            , Attr.attribute "role" "dialog"
            , Attr.attribute "aria-modal" "true"
            , Attr.attribute "aria-labelledby" "new-label-title"
            , onSubmit ConfirmNewLabel

            -- The scrim dismisses; the sheet on top of it must not.
            , stopPropagationOn "click" (D.succeed ( NoOp, True ))
            ]
            [ div [ class "modal-head" ]
                [ div [ class "modal-title", id "new-label-title" ] [ text "New label" ]
                , button
                    [ type_ "button"
                    , class "modal-close"
                    , onClick CloseNewLabel
                    , Attr.attribute "aria-label" "Close"
                    ]
                    [ text "×" ]
                ]
            , div [ class "modal-body" ]
                [ div [ class "modal-field" ]
                    [ label [ class "panel-label", Attr.for "new-label-name" ] [ text "Name" ]
                    , input
                        [ class "input"
                        , id "new-label-name"
                        , value dialog.name
                        , placeholder "Untitled"
                        , onInput SetNewLabelName
                        ]
                        []
                    ]
                , div [ class "modal-field" ]
                    [ span [ class "panel-label" ] [ text "Label size" ]
                    , SizePicker.view model (SizePicker.Choosing dialog.mediaId) dialog.custom
                    ]
                ]
            , div [ class "modal-foot" ]
                [ button [ type_ "button", class "button", onClick CloseNewLabel ] [ text "Cancel" ]
                , button
                    [ type_ "submit"
                    , class "button button-primary"
                    , Attr.disabled (dialog.mediaId == "" || dialog.custom /= Nothing)
                    ]
                    [ text "Create label" ]
                ]
            ]
        ]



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
