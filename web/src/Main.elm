module Main exposing (main)

{-| The label designer.
-}

import Browser
import Browser.Navigation as Nav
import Html exposing (Html)
import Json.Decode as D
import Model exposing (Model)
import Update exposing (Msg(..))
import View.Layout as Layout


main : Program D.Value Model Msg
main =
    Browser.application
        { init = Update.init
        , update = Update.update
        , view = view
        , subscriptions = subscriptions
        , onUrlRequest = LinkClicked
        , onUrlChange = UrlChanged
        }


view : Model -> Browser.Document Msg
view model =
    { title = title model
    , body = [ Layout.view model ]
    }


{-| The document title names the open label, so a browser tab is identifiable
when several are open.
-}
title : Model -> String
title model =
    case ( Model.editorOf model, Model.quickOf model ) of
        ( _, Just _ ) ->
            "Quick print — Label Designer"

        ( Just editor, _ ) ->
            editor.label.name ++ " — Label Designer"

        ( Nothing, Nothing ) ->
            "Label Designer"


{-| Only the keyboard.

Dragging is handled entirely by the pointer surface, which covers the canvas, so
there is no need to listen on the document for mouse moves the way a
handle-per-object design would. Arrow keys are different: the canvas has nothing
focusable in it, so nothing else would receive them.

-}
subscriptions : Model -> Sub Msg
subscriptions =
    Update.subscriptions
