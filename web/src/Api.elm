module Api exposing
    ( Destination(..)
    , Device
    , FontName
    , Preview
    , RemoteData(..)
    , Size
    , TextMetrics
    , createLabel
    , createMedia
    , createPrinter
    , deleteLabel
    , deleteMedia
    , deletePrinter
    , deviceName
    , deviceTarget
    , printerFromDevice
    , prepareImage
    , discoverPrinters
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
    , QuickPreview
    , QuickRequest
    , Box
    , quickPreviewScale
    , quickPreview
    , quickPrint
    , saveLabel
    , tsplUrl
    , updatePrinter
    , withDefault
    )

{-| HTTP access to the label designer's API.
-}

import Dict exposing (Dict)
import File exposing (File)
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

        -- Either the server's own explanation, which is the most useful thing
        -- to show, or a note that its reply could not be read. See expectJson.
        Http.BadBody message ->
            message


{-| Http.expectJson, except that a failure carries the server's reason.

The server answers every error with `{"error": "..."}` — "printer is not ready:
media=paper empty", "decode image: unknown format". The standard expectation
throws that body away and keeps only the status code, which turned every one of
them into "the server returned status 502". The reason travels as a BadBody so
that the rest of the application keeps handling plain Http.Error.

-}
expectJson : (Result Http.Error a -> msg) -> D.Decoder a -> Http.Expect msg
expectJson toMsg decoder =
    Http.expectStringResponse toMsg
        (\response ->
            case response of
                Http.GoodStatus_ _ body ->
                    D.decodeString decoder body
                        |> Result.mapError (\err -> Http.BadBody ("unexpected response: " ++ D.errorToString err))

                _ ->
                    Err (failure response)
        )


{-| Http.expectWhatever, with the server's reason on failure like expectJson.
-}
expectWhatever : (Result Http.Error () -> msg) -> Http.Expect msg
expectWhatever toMsg =
    Http.expectStringResponse toMsg
        (\response ->
            case response of
                Http.GoodStatus_ _ _ ->
                    Ok ()

                _ ->
                    Err (failure response)
        )


failure : Http.Response String -> Http.Error
failure response =
    case response of
        Http.BadUrl_ url ->
            Http.BadUrl url

        Http.Timeout_ ->
            Http.Timeout

        Http.NetworkError_ ->
            Http.NetworkError

        Http.BadStatus_ metadata body ->
            case D.decodeString (D.field "error" D.string) body of
                Ok reason ->
                    Http.BadBody reason

                Err _ ->
                    Http.BadStatus metadata.statusCode

        Http.GoodStatus_ _ _ ->
            Http.BadBody "unexpected response"



-- REQUESTS


listLabels : (Result Http.Error (List Label) -> msg) -> Cmd msg
listLabels toMsg =
    Http.get
        { url = Url.absolute [ "api", "labels" ] []
        , expect = expectJson toMsg (D.list Types.decodeLabel)
        }


getLabel : String -> (Result Http.Error Label -> msg) -> Cmd msg
getLabel id toMsg =
    Http.get
        { url = Url.absolute [ "api", "labels", id ] []
        , expect = expectJson toMsg Types.decodeLabel
        }


createLabel : Label -> (Result Http.Error Label -> msg) -> Cmd msg
createLabel label toMsg =
    Http.post
        { url = Url.absolute [ "api", "labels" ] []
        , body = Http.jsonBody (Types.encodeLabel label)
        , expect = expectJson toMsg Types.decodeLabel
        }


saveLabel : Label -> (Result Http.Error Label -> msg) -> Cmd msg
saveLabel label toMsg =
    request "PUT"
        (Url.absolute [ "api", "labels", label.id ] [])
        (Http.jsonBody (Types.encodeLabel label))
        (expectJson toMsg Types.decodeLabel)


deleteLabel : String -> (Result Http.Error () -> msg) -> Cmd msg
deleteLabel id toMsg =
    request "DELETE"
        (Url.absolute [ "api", "labels", id ] [])
        Http.emptyBody
        (expectWhatever toMsg)


listMedia : (Result Http.Error (List Media) -> msg) -> Cmd msg
listMedia toMsg =
    Http.get
        { url = Url.absolute [ "api", "media" ] []
        , expect = expectJson toMsg (D.list Types.decodeMedia)
        }


createMedia : Media -> (Result Http.Error Media -> msg) -> Cmd msg
createMedia media toMsg =
    Http.post
        { url = Url.absolute [ "api", "media" ] []
        , body = Http.jsonBody (Types.encodeMedia media)
        , expect = expectJson toMsg Types.decodeMedia
        }


deleteMedia : String -> (Result Http.Error () -> msg) -> Cmd msg
deleteMedia id toMsg =
    request "DELETE" (Url.absolute [ "api", "media", id ] []) Http.emptyBody (expectWhatever toMsg)


createPrinter : Printer -> (Result Http.Error Printer -> msg) -> Cmd msg
createPrinter printer toMsg =
    Http.post
        { url = Url.absolute [ "api", "printers" ] []
        , body = Http.jsonBody (Types.encodePrinter printer)
        , expect = expectJson toMsg Types.decodePrinter
        }


updatePrinter : Printer -> (Result Http.Error Printer -> msg) -> Cmd msg
updatePrinter printer toMsg =
    request "PUT"
        (Url.absolute [ "api", "printers", printer.id ] [])
        (Http.jsonBody (Types.encodePrinter printer))
        (expectJson toMsg Types.decodePrinter)


deletePrinter : String -> (Result Http.Error () -> msg) -> Cmd msg
deletePrinter id toMsg =
    request "DELETE" (Url.absolute [ "api", "printers", id ] []) Http.emptyBody (expectWhatever toMsg)


listPrinters : (Result Http.Error (List Printer) -> msg) -> Cmd msg
listPrinters toMsg =
    Http.get
        { url = Url.absolute [ "api", "printers" ] []
        , expect = expectJson toMsg (D.list Types.decodePrinter)
        }


{-| A printer discovery found attached to the machine.

The identifier to keep is `id`, not `target`. A target says where the printer is
right now and changes when it is replugged or enumerated in a different order;
the id is its serial number and survives that.

-}
type alias Device =
    { id : String
    , stable : Bool
    , target : String
    , name : String
    , model : String
    , headWidthDots : Int
    , recognised : Bool
    }


{-| Name a discovered device the way a person would recognise it.
-}
deviceName : Device -> String
deviceName device =
    if device.name /= "" then
        device.name

    else
        device.target


{-| What to store so this printer can be found again.

The target, which for a USB printer reads `usb:vendor:product/serial` and so
names the individual unit rather than the socket it is in — moving it to another
port does not change it. A stored printer's transport must be a URL with a
scheme, which the bare identifier is not, and this is a URL.

A printer that reports no serial number gets a target without one. That names
the model, so two of the same model cannot be told apart; the settings page says
so where it offers them.

-}
deviceTarget : Device -> String
deviceTarget device =
    device.target


{-| A printer set up from what discovery found, with the settings a printer
starts with before anyone has changed one.
-}
printerFromDevice : Device -> Printer
printerFromDevice device =
    { id = ""
    , name = deviceName device
    , transport = device.target
    , dpi = 203
    , density = 8
    , speed = 4
    , rotate180 = False
    , mediaId = ""
    , offsetXMm = 0
    }


{-| Send an image file to be made into what a label keeps: greyscale, and no
larger than the printer can use. The reply is the prepared image as base64.
-}
prepareImage : File -> (Result Http.Error String -> msg) -> Cmd msg
prepareImage file toMsg =
    Http.post
        { url = Url.absolute [ "api", "images" ] []
        , body = Http.fileBody file
        , expect = expectJson toMsg (D.field "data" D.string)
        }


discoverPrinters : (Result Http.Error (List Device) -> msg) -> Cmd msg
discoverPrinters toMsg =
    Http.get
        { url = Url.absolute [ "api", "printers", "discover" ] []
        , expect = expectJson toMsg (D.list decodeDevice)
        }


decodeDevice : D.Decoder Device
decodeDevice =
    D.map7 Device
        (D.field "id" D.string)
        (D.oneOf [ D.field "stable" D.bool, D.succeed True ])
        (D.field "target" D.string)
        (optionalString "name")
        (optionalString "model")
        (D.oneOf [ D.field "headWidthDots" D.int, D.succeed 0 ])
        (D.oneOf [ D.field "recognised" D.bool, D.succeed False ])


optionalString : String -> D.Decoder String
optionalString field =
    D.oneOf [ D.field field D.string, D.succeed "" ]


{-| A font family as labels store it, and the name the font menus show.
-}
type alias FontName =
    { family : String
    , name : String

    -- Whether the server recommends the family for stickers: plain, sturdy
    -- and legible at a distance.
    , sticker : Bool
    }


listFonts : (Result Http.Error (List FontName) -> msg) -> Cmd msg
listFonts toMsg =
    Http.get
        { url = Url.absolute [ "api", "fonts" ] []
        , expect =
            expectJson toMsg
                (D.list
                    (D.map3 FontName
                        (D.field "family" D.string)
                        (D.field "name" D.string)
                        (D.oneOf [ D.field "sticker" D.bool, D.succeed False ])
                    )
                )
        }


{-| Send a label to a printer.

A destination is either a configured printer or a target that discovery
returned. Naming them separately keeps "the printer we set up" and "the thing
currently plugged in" from being confused for one another.

-}
printLabel : String -> Destination -> Int -> Dict String String -> (Result Http.Error () -> msg) -> Cmd msg
printLabel labelId destination copies params toMsg =
    let
        ( key, value ) =
            case destination of
                Configured id ->
                    ( "printerId", id )

                Discovered target ->
                    ( "target", target )
    in
    Http.post
        { url = Url.absolute [ "api", "labels", labelId, "print" ] []
        , body =
            Http.jsonBody
                (E.object
                    [ ( key, E.string value )
                    , ( "copies", E.int copies )
                    , ( "params", E.dict identity E.string params )
                    ]
                )
        , expect = expectWhatever toMsg
        }


{-| Where a job is going.
-}
type Destination
    = Configured String
    | Discovered String


{-| A rendered label and the geometry the renderer settled on.
-}
type alias Preview =
    { png : String
    , sizes : Dict String Size
    , text : Dict String TextMetrics
    }


type alias Size =
    { w : Int
    , h : Int

    -- Where the marks are inside the box, relative to its own top-left corner.
    -- A barcode's box opens with a quiet zone and a text box with the leading
    -- above its ascenders, so aligning boxes aligns nothing anyone can see.
    , inkX : Int
    , inkY : Int
    , inkW : Int
    , inkH : Int

    -- The symbol's own extent, before any box was put around it. A barcode's
    -- module count is recovered by dividing by the module size, which only
    -- works on the symbol rather than on a frame that happens to be wider.
    , contentW : Int
    , contentH : Int

    -- The module size a code was actually drawn at, which is smaller than the
    -- one asked for when it had to shrink to stay inside its box.
    , moduleDots : Int
    }


{-| What the renderer settled on for a text object.

Shrink-to-fit means the size on the object is a request, not a result, so an
editor that wants to show text at the size it will print has no way to work it
out for itself.

-}
type alias TextMetrics =
    { sizePt : Float
    , lineHeightDots : Int
    , lines : Int
    }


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
        , expect = expectJson toMsg decodePreview
        }


decodePreview : D.Decoder Preview
decodePreview =
    D.map3 Preview
        (D.field "png" D.string)
        (D.field "sizes" (D.dict decodeSize))
        (D.oneOf [ D.field "text" (D.dict decodeTextMetrics), D.succeed Dict.empty ])


decodeSize : D.Decoder Size
decodeSize =
    D.map2 (\toSize moduleDots -> toSize moduleDots)
        (D.map8 Size
            (D.field "w" D.int)
            (D.field "h" D.int)
            (optionalInt "inkX")
            (optionalInt "inkY")
            (optionalInt "inkW")
            (optionalInt "inkH")
            (optionalInt "contentW")
            (optionalInt "contentH")
        )
        (optionalInt "moduleDots")


optionalInt : String -> D.Decoder Int
optionalInt field =
    D.oneOf [ D.field field D.int, D.succeed 0 ]


decodeTextMetrics : D.Decoder TextMetrics
decodeTextMetrics =
    D.map3 TextMetrics
        (D.field "sizePt" D.float)
        (D.field "lineHeightDots" D.int)
        (D.field "lines" D.int)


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


-- QUICK PRINT


{-| One piece of text, fitted as large as it will go on one sticker.

Nothing is stored: the server builds the label from this on every request.

-}
type alias QuickRequest =
    { text : String
    , font : String
    , bold : Bool
    , wrap : Bool
    , rotate : Bool
    , margin : Types.Margin
    , mediaId : String
    , printerId : String
    }


type alias QuickPreview =
    { png : String
    , sizePt : Float
    , lines : List String
    , widthDots : Int
    , heightDots : Int
    , mediaId : String
    , lineBoxes : List Box
    }


{-| A rectangle on the sticker, in printer dots.
-}
type alias Box =
    { x : Int
    , y : Int
    , w : Int
    , h : Int
    }


encodeQuick : QuickRequest -> List ( String, E.Value )
encodeQuick req =
    [ ( "text", E.string req.text )
    , ( "font", E.string req.font )
    , ( "bold", E.bool req.bold )
    , ( "wrap", E.bool req.wrap )
    , ( "rotate", E.bool req.rotate )
    , ( "margin", E.string (Types.marginToString req.margin) )
    , ( "mediaId", E.string req.mediaId )
    ]
        ++ (if req.printerId == "" then
                []

            else
                [ ( "printerId", E.string req.printerId ) ]
           )


quickPreview : QuickRequest -> (Result Http.Error QuickPreview -> msg) -> Cmd msg
quickPreview req toMsg =
    Http.post
        { url = Url.absolute [ "api", "quick", "preview" ] []
        , body = Http.jsonBody (E.object (( "scale", E.int quickPreviewScale ) :: encodeQuick req))
        , expect = expectJson toMsg decodeQuickPreview
        }


{-| Image pixels per printer dot in the preview.

The picture is only ever scaled down to fit the screen, never up, so it is
asked for large enough to fill a phone, and sharp on a dense display.

-}
quickPreviewScale : Int
quickPreviewScale =
    3


decodeQuickPreview : D.Decoder QuickPreview
decodeQuickPreview =
    D.map7 QuickPreview
        (D.field "png" D.string)
        (D.oneOf [ D.field "sizePt" D.float, D.succeed 0 ])
        (D.oneOf [ D.field "lines" (D.list D.string), D.succeed [] ])
        (optionalInt "widthDots")
        (optionalInt "heightDots")
        (optionalString "mediaId")
        (D.oneOf [ D.field "lineBoxes" (D.list decodeBox), D.succeed [] ])


decodeBox : D.Decoder Box
decodeBox =
    D.map4 Box
        (D.field "x" D.int)
        (D.field "y" D.int)
        (D.field "w" D.int)
        (D.field "h" D.int)


{-| Print quick text: one label per call. More labels means printing again.

A 409 is kept as `Http.BadStatus 409` rather than turned into the server's
message like every other failure: it means the stock loaded in the printer was
changed by someone else since this phone last looked, and the caller has to
recognise that to refresh rather than just report it.

-}
quickPrint : QuickRequest -> (Result Http.Error () -> msg) -> Cmd msg
quickPrint req toMsg =
    Http.post
        { url = Url.absolute [ "api", "quick", "print" ] []
        , body = Http.jsonBody (E.object (encodeQuick req))
        , expect =
            Http.expectStringResponse toMsg
                (\response ->
                    case response of
                        Http.GoodStatus_ _ _ ->
                            Ok ()

                        Http.BadStatus_ metadata _ ->
                            if metadata.statusCode == 409 then
                                Err (Http.BadStatus 409)

                            else
                                Err (failure response)

                        _ ->
                            Err (failure response)
                )
        }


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
