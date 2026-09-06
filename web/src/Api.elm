module Api exposing
    ( Preview
    , RemoteData(..)
    , Size
    , createLabel
    , createMedia
    , createPrinter
    , deleteLabel
    , deleteMedia
    , deletePrinter
    , errorToString
    , fromResult
    , getLabel
    , listFonts
    , listLabels
    , listMedia
    , listPrinters
    , preview
    , previewUrl
    , printLabel
    , saveLabel
    , tsplUrl
    , withDefault
    )

{-| HTTP access to the label designer's API.
-}

import Dict exposing (Dict)
import Http
import Json.Decode as D
import Json.Encode as E
import Types exposing (Label, Media, Printer)
import Url.Builder as Url


{-| The lifecycle of something fetched over the network.

Modelling it as a type rather than a Maybe plus a Bool plus a String means the
view cannot render "loading" and an error at once, and cannot forget that data
might not have arrived yet.

-}
type RemoteData a
    = NotAsked
    | Loading
    | Success a
    | Failure String


fromResult : Result Http.Error a -> RemoteData a
fromResult result =
    case result of
        Ok value ->
            Success value

        Err err ->
            Failure (errorToString err)


withDefault : a -> RemoteData a -> a
withDefault fallback data =
    case data of
        Success value ->
            value

        _ ->
            fallback


errorToString : Http.Error -> String
errorToString error =
    case error of
        Http.BadUrl url ->
            "bad url: " ++ url

        Http.Timeout ->
            "the server took too long to respond"

        Http.NetworkError ->
            "could not reach the server"

        Http.BadStatus status ->
            "the server returned status " ++ String.fromInt status

        Http.BadBody message ->
            "unexpected response: " ++ message



-- REQUESTS


listLabels : (Result Http.Error (List Label) -> msg) -> Cmd msg
listLabels toMsg =
    Http.get
        { url = Url.absolute [ "api", "labels" ] []
        , expect = Http.expectJson toMsg (D.list Types.decodeLabel)
        }


getLabel : String -> (Result Http.Error Label -> msg) -> Cmd msg
getLabel id toMsg =
    Http.get
        { url = Url.absolute [ "api", "labels", id ] []
        , expect = Http.expectJson toMsg Types.decodeLabel
        }


createLabel : Label -> (Result Http.Error Label -> msg) -> Cmd msg
createLabel label toMsg =
    Http.post
        { url = Url.absolute [ "api", "labels" ] []
        , body = Http.jsonBody (Types.encodeLabel label)
        , expect = Http.expectJson toMsg Types.decodeLabel
        }


saveLabel : Label -> (Result Http.Error Label -> msg) -> Cmd msg
saveLabel label toMsg =
    request "PUT"
        (Url.absolute [ "api", "labels", label.id ] [])
        (Http.jsonBody (Types.encodeLabel label))
        (Http.expectJson toMsg Types.decodeLabel)


deleteLabel : String -> (Result Http.Error () -> msg) -> Cmd msg
deleteLabel id toMsg =
    request "DELETE"
        (Url.absolute [ "api", "labels", id ] [])
        Http.emptyBody
        (Http.expectWhatever toMsg)


listMedia : (Result Http.Error (List Media) -> msg) -> Cmd msg
listMedia toMsg =
    Http.get
        { url = Url.absolute [ "api", "media" ] []
        , expect = Http.expectJson toMsg (D.list Types.decodeMedia)
        }


createMedia : Media -> (Result Http.Error Media -> msg) -> Cmd msg
createMedia media toMsg =
    Http.post
        { url = Url.absolute [ "api", "media" ] []
        , body = Http.jsonBody (Types.encodeMedia media)
        , expect = Http.expectJson toMsg Types.decodeMedia
        }


deleteMedia : String -> (Result Http.Error () -> msg) -> Cmd msg
deleteMedia id toMsg =
    request "DELETE" (Url.absolute [ "api", "media", id ] []) Http.emptyBody (Http.expectWhatever toMsg)


createPrinter : Printer -> (Result Http.Error Printer -> msg) -> Cmd msg
createPrinter printer toMsg =
    Http.post
        { url = Url.absolute [ "api", "printers" ] []
        , body = Http.jsonBody (Types.encodePrinter printer)
        , expect = Http.expectJson toMsg Types.decodePrinter
        }


deletePrinter : String -> (Result Http.Error () -> msg) -> Cmd msg
deletePrinter id toMsg =
    request "DELETE" (Url.absolute [ "api", "printers", id ] []) Http.emptyBody (Http.expectWhatever toMsg)


listPrinters : (Result Http.Error (List Printer) -> msg) -> Cmd msg
listPrinters toMsg =
    Http.get
        { url = Url.absolute [ "api", "printers" ] []
        , expect = Http.expectJson toMsg (D.list Types.decodePrinter)
        }


listFonts : (Result Http.Error (List String) -> msg) -> Cmd msg
listFonts toMsg =
    Http.get
        { url = Url.absolute [ "api", "fonts" ] []
        , expect = Http.expectJson toMsg (D.list D.string)
        }


printLabel : String -> String -> Int -> Int -> Dict String String -> (Result Http.Error () -> msg) -> Cmd msg
printLabel labelId printerId sets copies params toMsg =
    Http.post
        { url = Url.absolute [ "api", "labels", labelId, "print" ] []
        , body =
            Http.jsonBody
                (E.object
                    [ ( "printerId", E.string printerId )
                    , ( "sets", E.int sets )
                    , ( "copies", E.int copies )
                    , ( "params", E.dict identity E.string params )
                    ]
                )
        , expect = Http.expectWhatever toMsg
        }


{-| A rendered label and the geometry the renderer settled on.
-}
type alias Preview =
    { png : String
    , sizes : Dict String Size
    }


type alias Size =
    { w : Int, h : Int }


{-| Render a label the editor is holding.

This posts the working copy rather than naming a stored label, because the
server has never seen it. Rendering the stored one would show a picture of the
last save: live-looking and wrong the moment anything is edited.

The image comes back as a data URL because an img element can only issue a GET,
and the document is far too large to put in a URL.

-}
preview : Label -> Int -> Dict String String -> (Result Http.Error Preview -> msg) -> Cmd msg
preview label scale params toMsg =
    Http.post
        { url = Url.absolute [ "api", "preview" ] []
        , body =
            Http.jsonBody
                (E.object
                    [ ( "label", Types.encodeLabel label )
                    , ( "scale", E.int scale )
                    , ( "params", E.dict identity E.string params )
                    ]
                )
        , expect = Http.expectJson toMsg decodePreview
        }


decodePreview : D.Decoder Preview
decodePreview =
    D.map2 Preview
        (D.field "png" D.string)
        (D.field "sizes" (D.dict decodeSize))


decodeSize : D.Decoder Size
decodeSize =
    D.map2 Size (D.field "w" D.int) (D.field "h" D.int)


{-| The URL of the authoritative preview.

The nonce is what makes an edit show up. The browser caches by URL, and the
label's address does not change when its contents do, so without something that
varies the preview would stay on the first render forever.

-}
previewUrl : String -> Int -> Int -> Dict String String -> String
previewUrl labelId scale nonce params =
    Url.absolute [ "api", "labels", labelId, "render.png" ]
        (Url.int "scale" scale
            :: Url.int "_v" nonce
            :: List.map (\( name, value ) -> Url.string name value) (Dict.toList params)
        )


tsplUrl : String -> String
tsplUrl labelId =
    Url.absolute [ "api", "labels", labelId, "tspl" ] []


{-| Http.get and Http.post cover two methods; the rest need building by hand.
-}
request : String -> String -> Http.Body -> Http.Expect msg -> Cmd msg
request method url body expect =
    Http.request
        { method = method
        , headers = []
        , url = url
        , body = body
        , expect = expect
        , timeout = Nothing
        , tracker = Nothing
        }
