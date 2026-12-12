module View.Components.AppBar exposing (view)

{-| The bar across the top of every screen.

It carries identity and navigation and nothing else. Whatever a screen needs at
the top — a document name, a save button — is passed in as trailing content, so
the left-hand half stays in exactly the same place as the user moves between
screens. A navigation bar that shifts under the pointer between pages is worse
than no navigation bar.

-}

import Html exposing (Html, a, div, span, text)
import Html.Attributes exposing (class, classList, href, title)
import Model exposing (Model)
import Route exposing (Route(..))
import Update exposing (Msg)


view : Model -> List (Html Msg) -> Html Msg
view model trailing =
    div [ class "appbar" ]
        -- The break does nothing on a wide screen. On a narrow one it puts
        -- whatever the screen adds — the label's name, save — on a row of
        -- its own under the navigation, instead of pushing it off the edge.
        (brand :: nav model :: div [ class "appbar-break" ] [] :: trailing)


brand : Html Msg
brand =
    div [ class "brand" ]
        [ span [ class "brand-mark" ] []
        , span [ class "brand-name" ] [ text "Label Designer" ]
        ]


{-| Labels, Editor, Settings.

The editor tab has somewhere to go only while a label is open. It stays in place
when it does not, greyed, rather than appearing and disappearing: a tab that
comes and goes makes the two neighbouring tabs move, and those are the ones
being aimed at.

-}
nav : Model -> Html Msg
nav model =
    div [ class "nav" ]
        [ item model Browse "Labels"
        , case openLabel model of
            Just id ->
                item model (Editor id) "Editor"

            Nothing ->
                span
                    [ class "nav-item is-disabled"
                    , title "Open a label to edit it."
                    ]
                    [ text "Editor" ]
        , item model Settings "Settings"
        ]


{-| The label a screen is working on, if any.

The print screen counts: it is looking at one label, so the editor tab has
somewhere to go and the two screens can be moved between.

-}
openLabel : Model -> Maybe String
openLabel model =
    case model.page of
        Model.Editing editor ->
            Just editor.label.id

        Model.Printing run ->
            Just run.label.id

        _ ->
            Nothing


item : Model -> Route -> String -> Html Msg
item model route name =
    a
        [ class "nav-item"
        , classList [ ( "is-active", isCurrent model route ) ]
        , href (Route.toPath route)
        ]
        [ text name ]


isCurrent : Model -> Route -> Bool
isCurrent model route =
    case ( model.page, route ) of
        ( Model.Browsing _, Browse ) ->
            True

        ( Model.Editing _, Editor _ ) ->
            True

        ( Model.Printing _, Print _ ) ->
            True

        ( Model.Settings _, Settings ) ->
            True

        _ ->
            False
