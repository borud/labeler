module View.Components.Remote exposing (view)

{-| Rendering for data that may not have arrived.
-}

import Api exposing (RemoteData(..))
import Html exposing (Html, div, p, text)
import Html.Attributes exposing (class)


{-| Render remote data, showing the state it is actually in.

Handling every case in one place is what stops each call site inventing its own
answer to "what does an empty screen mean" — nothing requested, still loading,
and failed all look the same to the user otherwise.

-}
view : RemoteData a -> (a -> Html msg) -> Html msg
view data toHtml =
    case data of
        NotAsked ->
            text ""

        Loading ->
            div [ class "loading" ] [ text "Loading…" ]

        Failure message ->
            div [ class "failure" ] [ p [] [ text message ] ]

        Success value ->
            toHtml value
