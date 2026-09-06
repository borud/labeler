module View.Pages.Browse exposing (view)

{-| The label list.
-}

import Api exposing (RemoteData(..))
import Html exposing (Html, a, button, div, h1, h2, li, p, span, text, ul)
import Html.Attributes exposing (class, href, title)
import Html.Events exposing (onClick)
import Model exposing (Model)
import Types exposing (Label, Media)
import Update exposing (Msg(..))
import View.Components.AppBar as AppBar
import View.Components.Remote as Remote


view : Model -> Html Msg
view model =
    div [ class "page" ]
        [ AppBar.view model []
        , div [ class "browse" ]
            [ div [ class "browse-header" ]
                [ h1 [] [ text "Labels" ]
                , newLabelControls model
                ]
            , Remote.view model.labels viewLabels
            ]
        ]


{-| Creating a label needs a stock to size it from.

Rather than let the user create a label with no dimensions and discover the
problem later, the buttons are the media: pick the stock and you get a label
that fits it.

-}
newLabelControls : Model -> Html Msg
newLabelControls model =
    case model.media of
        Success [] ->
            p [ class "hint" ] [ text "Define some label stock before creating a label." ]

        Success media ->
            div [ class "new-label" ]
                (span [ class "new-label-prompt" ] [ text "New label on" ]
                    :: List.map newLabelButton media
                )

        _ ->
            text ""


newLabelButton : Media -> Html Msg
newLabelButton media =
    button
        [ class "button"
        , onClick (CreateLabel media.id)
        , title (dimensions media)
        ]
        [ text media.name ]


dimensions : Media -> String
dimensions media =
    String.fromFloat media.widthMm ++ " x " ++ String.fromFloat media.heightMm ++ " mm"


viewLabels : List Label -> Html Msg
viewLabels labels =
    if List.isEmpty labels then
        p [ class "empty" ] [ text "No labels yet." ]

    else
        ul [ class "label-list" ] (List.map viewLabel labels)


millimetres : Label -> String
millimetres label =
    let
        mm dots =
            String.fromFloat (toFloat (round (Types.dotsToMm dots label.dpi * 10)) / 10)
    in
    mm label.widthDots ++ " × " ++ mm label.heightDots


viewLabel : Label -> Html Msg
viewLabel label =
    li [ class "label-list-item" ]
        [ div [ class "label-list-main", onClick (OpenLabel label.id) ]
            [ h2 [ class "label-name" ] [ text label.name ]
            , p [ class "label-meta" ]
                -- Millimetres first: that is the size someone recognises a
                -- label by. The dot count is the same fact at print resolution
                -- and belongs after it.
                [ text (millimetres label ++ " mm")
                , text " · "
                , text (String.fromInt label.widthDots ++ " × " ++ String.fromInt label.heightDots ++ " dots")
                , text " · "
                , text (String.fromInt (List.length label.objects) ++ " objects")
                , if label.isTemplate then
                    span [ class "badge" ] [ text "template" ]

                  else
                    text ""
                ]
            ]
        , button
            [ class "button button-danger"
            , onClick (DeleteLabel label.id)
            ]
            [ text "Delete" ]
        ]
