module Route exposing (Route(..), fromUrl, toPath)

{-| URL routing.

Deep links matter here: a label is a document someone will want to bookmark and
paste to a colleague, and the back button should leave the editor rather than
the application.

-}

import Url exposing (Url)
import Url.Parser as Parser exposing ((</>), Parser, oneOf, s, string, top)


type Route
    = Browse
    | NewLabel
    | Editor String
    | Print String
    | Settings


fromUrl : Url -> Route
fromUrl url =
    Parser.parse parser url |> Maybe.withDefault Browse


parser : Parser (Route -> a) a
parser =
    oneOf
        [ Parser.map Browse top
        , Parser.map Settings (s "settings")
        , Parser.map Print (s "labels" </> string </> s "print")
        , Parser.map NewLabel (s "labels" </> s "new")
        , Parser.map Editor (s "labels" </> string)
        ]


toPath : Route -> String
toPath route =
    case route of
        Browse ->
            "/"

        NewLabel ->
            "/labels/new"

        Editor id ->
            "/labels/" ++ id

        Print id ->
            "/labels/" ++ id ++ "/print"

        Settings ->
            "/settings"
