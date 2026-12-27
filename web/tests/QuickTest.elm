module QuickTest exposing (suite)

{-| Tests for quick print: the preview ordering, what a print leaves behind,
and which screens are sent to it on arrival.
-}

import Api exposing (RemoteData(..))
import Expect
import Http
import Json.Encode as E
import Model
import Ports
import Route
import Test exposing (Test, describe, test)
import Types
import Update
import Url exposing (Url)
import View.Pages.Quick as Quick


suite : Test
suite =
    describe "quick print"
        [ previews
        , carets
        , fonts
        , printing
        , redirects
        , printers
        , flags
        ]


preview : String -> Api.QuickPreview
preview png =
    { png = png, sizePt = 40, lines = [ "A" ], widthDots = 400, heightDots = 320, mediaId = "m", lineBoxes = [] }


{-| A screen with preview number 2 out and typing already at change 3.
-}
waiting : Model.Quick
waiting =
    let
        quick =
            Model.newQuick Model.defaultQuickSettings
    in
    { quick | seq = 3, sent = 2, inFlight = True, queued = True, preview = Success (preview "old") }


previews : Test
previews =
    describe "previews"
        [ test "a reply to an older request still replaces the older picture" <|
            \_ ->
                Update.acceptQuickPreview 2 (Ok (preview "newer")) waiting
                    |> Expect.all
                        [ .preview >> Expect.equal (Success (preview "newer"))
                        , .inFlight >> Expect.equal False
                        , .queued >> Expect.equal True
                        ]
        , test "a failed older request keeps the picture" <|
            \_ ->
                Update.acceptQuickPreview 2 (Err Http.NetworkError) waiting
                    |> Expect.all
                        [ .preview >> Expect.equal (Success (preview "old"))
                        , .inFlight >> Expect.equal False
                        ]
        , test "a failed latest request is shown" <|
            \_ ->
                case (Update.acceptQuickPreview 3 (Err Http.NetworkError) waiting).preview of
                    Failure _ ->
                        Expect.pass

                    other ->
                        Expect.fail ("preview is " ++ Debug.toString other)
        , test "the reply to the latest request is shown" <|
            \_ ->
                Update.acceptQuickPreview 3 (Ok (preview "new")) waiting
                    |> Expect.all
                        [ .preview >> Expect.equal (Success (preview "new"))
                        , .inFlight >> Expect.equal False
                        ]
        ]


carets : Test
carets =
    let
        boxed boxes =
            { png = "", sizePt = 40, lines = [], widthDots = 400, heightDots = 320, mediaId = "m", lineBoxes = boxes }
    in
    describe "caret"
        [ test "with no text it stands upright in the middle" <|
            \_ ->
                Quick.caret False (boxed [])
                    |> Expect.equal { x1 = 200, y1 = 96, x2 = 200, y2 = 224 }
        , test "upright, it stands just right of the last line" <|
            \_ ->
                Quick.caret False (boxed [ { x = 20, y = 20, w = 360, h = 100 }, { x = 100, y = 150, w = 200, h = 100 } ])
                    |> Expect.equal { x1 = 308, y1 = 150, x2 = 308, y2 = 250 }
        , test "turned, it lies just under the last line" <|
            \_ ->
                Quick.caret True (boxed [ { x = 250, y = 20, w = 100, h = 280 }, { x = 100, y = 50, w = 100, h = 200 } ])
                    |> Expect.equal { x1 = 100, y1 = 258, x2 = 200, y2 = 258 }
        , test "a line of small marks still gets a caret of a useful size" <|
            \_ ->
                Quick.caret False (boxed [ { x = 20, y = 20, w = 360, h = 100 }, { x = 195, y = 240, w = 10, h = 10 } ])
                    |> Expect.equal { x1 = 213, y1 = 215, x2 = 213, y2 = 275 }
        ]


fonts : Test
fonts =
    let
        font family name sticker =
            { family = family, name = name, sticker = sticker }

        all =
            [ font "oswald" "Oswald" True
            , font "zilla" "Zilla Slab" False
            , font "barlow condensed" "Barlow Condensed" True
            , font "arimo" "Arial (Arimo)" False
            , font "unlisted" "Another Sticker Face" True
            ]
    in
    describe "font list"
        [ test "recommended fonts come in the recommended order, unknown ones after" <|
            \_ ->
                Quick.orderFonts all
                    |> Tuple.first
                    |> List.map .family
                    |> Expect.equal [ "barlow condensed", "oswald", "unlisted" ]
        , test "every font is listed by name" <|
            \_ ->
                Quick.orderFonts all
                    |> Tuple.second
                    |> List.map .name
                    |> Expect.equal [ "Another Sticker Face", "Arial (Arimo)", "Barlow Condensed", "Oswald", "Zilla Slab" ]
        ]


printing : Test
printing =
    let
        quick =
            Model.newQuick Model.defaultQuickSettings

        sent =
            { quick | text = "SPARE", printing = True }
    in
    describe "after printing"
        [ test "the text stays after a print, ready to print again" <|
            \_ ->
                Update.afterQuickPrint (Ok ()) sent
                    |> Expect.all
                        [ .printing >> Expect.equal False
                        , .text >> Expect.equal "SPARE"
                        ]
        , test "a failed print can be retried" <|
            \_ ->
                Update.afterQuickPrint (Err (Http.BadStatus 409)) sent
                    |> .printing
                    |> Expect.equal False
        ]


url : String -> Url
url raw =
    Url.fromString ("http://host" ++ raw)
        |> Maybe.withDefault { protocol = Url.Http, host = "host", port_ = Nothing, path = "/never", query = Nothing, fragment = Nothing }


redirects : Test
redirects =
    describe "redirect on arrival"
        [ test "a phone opening the library goes to quick print" <|
            \_ -> Route.redirectOnStart 390 (url "/") |> Expect.equal (Just Route.Quick)
        , test "the cut-off is inclusive" <|
            \_ -> Route.redirectOnStart Route.narrowWidth (url "/") |> Expect.equal (Just Route.Quick)
        , test "a desk screen stays" <|
            \_ -> Route.redirectOnStart 1280 (url "/") |> Expect.equal Nothing
        , test "asking for the full designer stays" <|
            \_ -> Route.redirectOnStart 390 (url Route.fullDesignerPath) |> Expect.equal Nothing
        , test "other pages are left alone" <|
            \_ -> Route.redirectOnStart 390 (url "/settings") |> Expect.equal Nothing
        , test "an unknown width does not redirect" <|
            \_ -> Route.redirectOnStart 0 (url "/") |> Expect.equal Nothing
        , test "/quick parses" <|
            \_ -> Route.fromUrl (url "/quick") |> Expect.equal Route.Quick
        ]


printer : String -> String -> Types.Printer
printer id mediaId =
    { id = id, name = id, transport = "usb:" ++ id, dpi = 203, density = 8, speed = 4, rotate180 = False, mediaId = mediaId, offsetXMm = 0 }


printers : Test
printers =
    let
        settings =
            Model.defaultQuickSettings

        quick =
            Model.newQuick settings
    in
    describe "printer and stock"
        [ test "the remembered printer is used" <|
            \_ ->
                Model.quickPrinter [ printer "a" "", printer "b" "" ] { settings | printerId = "b" }
                    |> Maybe.map .id
                    |> Expect.equal (Just "b")
        , test "a remembered printer that is gone falls back to the first" <|
            \_ ->
                Model.quickPrinter [ printer "a" "", printer "b" "" ] { settings | printerId = "gone" }
                    |> Maybe.map .id
                    |> Expect.equal (Just "a")
        , test "the printer's stock wins over a local pick" <|
            \_ ->
                Model.quickMediaId (Just (printer "a" "loaded")) { quick | mediaId = "picked" }
                    |> Expect.equal "loaded"
        , test "no stock means no request" <|
            \_ ->
                Model.quickRequest [ printer "a" "" ] quick
                    |> Expect.equal Nothing
        , test "a printer with no stock set cannot print yet" <|
            \_ ->
                Model.canQuickPrint [ printer "a" "" ] { quick | text = "X", mediaId = "picked" }
                    |> Expect.equal False
        , test "blank text cannot print" <|
            \_ ->
                Model.canQuickPrint [ printer "a" "m" ] { quick | text = "  \n" }
                    |> Expect.equal False
        ]


flags : Test
flags =
    describe "flags"
        [ test "missing stored settings give the defaults" <|
            \_ ->
                Ports.decodeFlags (E.object [ ( "width", E.int 390 ), ( "quick", E.null ) ])
                    |> Expect.equal { width = 390, quickSettings = Model.defaultQuickSettings }
        , test "stored settings are read" <|
            \_ ->
                Ports.decodeFlags
                    (E.object
                        [ ( "width", E.int 390 )
                        , ( "quick"
                          , E.object
                                [ ( "printerId", E.string "p" )
                                , ( "font", E.string "Inter" )
                                , ( "bold", E.bool False )
                                , ( "margin", E.string "wide" )
                                , ( "wrap", E.bool False )
                                ]
                          )
                        ]
                    )
                    |> .quickSettings
                    |> Expect.equal { printerId = "p", font = "Inter", bold = False, margin = Types.MarginWide, wrap = False }
        ]
