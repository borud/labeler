module Route exposing (Route(..), fromUrl, fullDesignerPath, narrowWidth, redirectOnStart, toPath)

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
    | Quick


fromUrl : Url -> Route
fromUrl url =
    Parser.parse parser url |> Maybe.withDefault Browse


parser : Parser (Route -> a) a
parser =
    oneOf
        [ Parser.map Browse top
        , Parser.map Settings (s "settings")
        , Parser.map Quick (s "quick")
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

        Quick ->
            "/quick"


{-| The widest screen sent to quick print on arrival, in CSS pixels.
-}
narrowWidth : Int
narrowWidth =
    600


{-| The designer, asked for by name.

The query is what stops a narrow screen being sent straight back to quick
print, including when the page is reloaded.

-}
fullDesignerPath : String
fullDesignerPath =
    "/?full"


{-| Where to send a screen that has just opened the application.

Only a narrow screen opening the library at `/`, and only on arrival: moving
around inside the application never redirects, so following a link to the
designer stays there. `/?full` opts out on arrival as well.

A width of zero or less means it is not known, and nothing is redirected.

-}
redirectOnStart : Int -> Url -> Maybe Route
redirectOnStart width url =
    if width > 0 && width <= narrowWidth && url.path == "/" && not (asksForFull url) then
        Just Quick

    else
        Nothing


asksForFull : Url -> Bool
asksForFull url =
    url.query
        |> Maybe.map (String.split "&" >> List.any (\part -> part == "full" || String.startsWith "full=" part))
        |> Maybe.withDefault False
