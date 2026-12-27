module View.Layout exposing (view)

{-| The page shell: which screen is showing, and the notice bar.
-}

import Api exposing (RemoteData(..))
import Html exposing (Html, button, div, text)
import Html.Attributes exposing (class)
import Html.Events exposing (onClick)
import Model exposing (Model, NoticeKind(..), Page(..))
import Update exposing (Msg(..))
import View.Pages.Browse as Browse
import View.Pages.Editor as EditorPage
import View.Pages.Print as PrintPage
import View.Pages.Quick as QuickPage
import View.Pages.Settings as SettingsPage


view : Model -> Html Msg
view model =
    div [ class "app" ]
        [ viewNotice model
        , case model.page of
            Browsing dialog ->
                Browse.view model dialog

            Editing editor ->
                EditorPage.view model editor

            Printing run ->
                PrintPage.view model run

            Settings forms ->
                SettingsPage.view model forms

            QuickPrinting quick ->
                QuickPage.view model quick
        ]


viewNotice : Model -> Html Msg
viewNotice model =
    case model.notice of
        Nothing ->
            text ""

        Just notice ->
            div
                [ class
                    (case notice.kind of
                        Info ->
                            "notice notice-info"

                        Problem ->
                            "notice notice-problem"
                    )
                ]
                [ text notice.message
                , button [ class "notice-dismiss", onClick DismissNotice ] [ text "×" ]
                ]
