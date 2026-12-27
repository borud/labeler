module Types exposing
    ( Align(..)
    , bySize
    , sizeName
    , CardFields
    , BarcodeData
    , DitherMode(..)
    , EllipseData
    , EmailFields
    , GeoFields
    , ImageData
    , ImageFit(..)
    , Label
    , LineData
    , LineDirection(..)
    , Margin(..)
    , allMargins
    , marginFromString
    , marginLabel
    , nextMargin
    , marginToString
    , Media
    , MediaKind(..)
    , Object
    , ObjectId
    , ParamDef
    , ParamKind(..)
    , newParam
    , paramKindFrom
    , paramKindToString
    , Printer
    , QrData
    , Props(..)
    , QRContent(..)
    , allQRContents
    , RectData
    , SmsFields
    , Rotation(..)
    , Symbology(..)
    , TextData
    , VAlign(..)
    , WiFiFields
    , Smoothing(..)
    , alignToString
    , allSmoothings
    , smoothingLabel
    , smoothingToString
    , qrKind
    , qrKindLabel
    , qrSummary
    , withQRKind
    , allSymbologies
    , decodeLabel
    , decodeMedia
    , decodePrinter
    , ditherToString
    , ditherFromString
    , allDitherModes
    , dotsToMm
    , encodeLabel
    , encodeMedia
    , encodePrinter
    , kindOf
    , mmToDots
    , nextRotation
    , normalDegrees
    , quarterTurned
    , rotationToInt
    , slotsIn
    , previewValues
    , missingValues
    , hasSlot
    , moduleWidthMm
    , scannable
    , scannableModuleMm
    , imageFitToString
    , swapsAxes
    , symbologyToString
    )

{-| The label document, mirroring the server's model.

The one deliberate difference is `Props`: the server carries seven optional
payload pointers and validates at runtime that exactly one is set, because Go
has no way to say it in the type. Here it is a union, so the invalid states
cannot be represented and no validation is needed.

-}

import Dict exposing (Dict)
import Json.Decode as D
import Json.Encode as E



-- GEOMETRY


{-| Dots per millimetre at a given resolution.

These are the printer firmware's own numbers rather than dpi/25.4. At 203 dpi
the arithmetic value is 7.992, but the firmware uses 8, and a 50 mm label
measures exactly 400 dots. The server does the same.

-}
dotsPerMm : Int -> Float
dotsPerMm dpi =
    case dpi of
        203 ->
            8

        300 ->
            11.8

        _ ->
            toFloat dpi / 25.4


{-| Convert millimetres to dots, truncating the way the firmware does.
-}
mmToDots : Float -> Int -> Int
mmToDots mm dpi =
    truncate (mm * dotsPerMm dpi)


{-| Convert dots back to millimetres, for display.
-}
dotsToMm : Int -> Int -> Float
dotsToMm dots dpi =
    toFloat dots / dotsPerMm dpi


{-| A quarter turn of the view on screen.

Objects are not rotated with this: they turn by any whole number of degrees
(see `quarterTurned`). The view only ever needs right angles, because it is
turning the whole label to use the screen better.

-}
type Rotation
    = Rotate0
    | Rotate90
    | Rotate180
    | Rotate270


rotationToInt : Rotation -> Int
rotationToInt rotation =
    case rotation of
        Rotate0 ->
            0

        Rotate90 ->
            90

        Rotate180 ->
            180

        Rotate270 ->
            270


{-| An object's rotation, in whole degrees clockwise, brought into 0 to 359.
-}
normalDegrees : Int -> Int
normalDegrees degrees =
    modBy 360 degrees


{-| Whether an object turned by this many degrees lies closer to on its side
than upright, so that its width runs down the label rather than across.

Exact for the right angles. For anything between, it is the nearest of them,
which is what a resize handle on a turned object has to go on.

-}
quarterTurned : Int -> Bool
quarterTurned degrees =
    modBy 2 (round (toFloat (normalDegrees degrees) / 90)) == 1


{-| Whether a rotation exchanges an object's width and height.
-}
swapsAxes : Rotation -> Bool
swapsAxes rotation =
    rotation == Rotate90 || rotation == Rotate270


{-| Step to the next right angle.
-}
nextRotation : Rotation -> Rotation
nextRotation rotation =
    case rotation of
        Rotate0 ->
            Rotate90

        Rotate90 ->
            Rotate180

        Rotate180 ->
            Rotate270

        Rotate270 ->
            Rotate0



-- OBJECTS


type alias ObjectId =
    String


type alias Object =
    { id : ObjectId
    , name : String
    , x : Int
    , y : Int
    , w : Int
    , h : Int
    , rotation : Int
    , locked : Bool
    , hidden : Bool
    , props : Props
    }


type Props
    = Text TextData
    | Rect RectData
    | Line LineData
    | Ellipse EllipseData
    | Image ImageData
    | Barcode BarcodeData
    | Qr QrData


{-| The discriminator the server expects alongside the payload.
-}
kindOf : Props -> String
kindOf props =
    case props of
        Text _ ->
            "text"

        Rect _ ->
            "rect"

        Line _ ->
            "line"

        Ellipse _ ->
            "ellipse"

        Image _ ->
            "image"

        Barcode _ ->
            "barcode"

        Qr _ ->
            "qr"


type Align
    = AlignLeft
    | AlignCenter
    | AlignRight


alignToString : Align -> String
alignToString align =
    case align of
        AlignLeft ->
            "left"

        AlignCenter ->
            "center"

        AlignRight ->
            "right"


alignFromString : String -> Align
alignFromString s =
    case s of
        "center" ->
            AlignCenter

        "right" ->
            AlignRight

        _ ->
            AlignLeft


type VAlign
    = VAlignTop
    | VAlignMiddle
    | VAlignBottom


valignToString : VAlign -> String
valignToString valign =
    case valign of
        VAlignTop ->
            "top"

        VAlignMiddle ->
            "middle"

        VAlignBottom ->
            "bottom"


valignFromString : String -> VAlign
valignFromString s =
    case s of
        "middle" ->
            VAlignMiddle

        "bottom" ->
            VAlignBottom

        _ ->
            VAlignTop


{-| How text edges resolve to dots.

A thermal printer has no grey, so text cannot be antialiased and there is a
floor on how smooth it can be. What can change is how much of a partly covered
dot counts as ink and whether outlines snap to the dot grid. More ink fills in
the ragged edge of a curve; snapping keeps stems even but flattens curves.

-}
type Smoothing
    = Crisp
    | NormalSmoothing
    | Smooth


allSmoothings : List Smoothing
allSmoothings =
    [ Crisp, NormalSmoothing, Smooth ]


smoothingToString : Smoothing -> String
smoothingToString smoothing =
    case smoothing of
        Crisp ->
            "crisp"

        Smooth ->
            "smooth"

        NormalSmoothing ->
            "normal"


smoothingLabel : Smoothing -> String
smoothingLabel smoothing =
    case smoothing of
        Crisp ->
            "Crisp"

        Smooth ->
            "Smooth"

        NormalSmoothing ->
            "Normal"


smoothingFromString : String -> Smoothing
smoothingFromString s =
    case s of
        "crisp" ->
            Crisp

        "smooth" ->
            Smooth

        _ ->
            NormalSmoothing


type alias TextData =
    { content : String
    , font : String
    , sizePt : Float
    , bold : Bool
    , italic : Bool
    , align : Align
    , valign : VAlign
    , lineSpacing : Float
    , wrap : Bool
    , fit : Bool
    , invert : Bool
    , smoothing : Smoothing
    }


type alias RectData =
    { fill : Bool
    , thickness : Int
    , radius : Int
    }


type LineDirection
    = TopLeftToBottomRight
    | BottomLeftToTopRight


lineDirectionToString : LineDirection -> String
lineDirectionToString direction =
    case direction of
        TopLeftToBottomRight ->
            "tl-br"

        BottomLeftToTopRight ->
            "bl-tr"


type alias LineData =
    { thickness : Int
    , direction : LineDirection
    }


type alias EllipseData =
    { fill : Bool
    , thickness : Int
    }


type ImageFit
    = FitContain
    | FitCover
    | FitStretch


imageFitToString : ImageFit -> String
imageFitToString fit =
    case fit of
        FitContain ->
            "contain"

        FitCover ->
            "cover"

        FitStretch ->
            "stretch"


{-| How grey becomes dots. See model.DitherMode on the server for what each
does; the names on the wire are the same.
-}
type DitherMode
    = DitherThreshold
    | DitherFloydSteinberg
    | DitherAtkinson
    | DitherStucki
    | DitherBayer4
    | DitherBayer8
    | DitherHalftone


allDitherModes : List DitherMode
allDitherModes =
    [ DitherFloydSteinberg
    , DitherAtkinson
    , DitherStucki
    , DitherBayer4
    , DitherBayer8
    , DitherHalftone
    , DitherThreshold
    ]


ditherToString : DitherMode -> String
ditherToString mode =
    case mode of
        DitherFloydSteinberg ->
            "floyd-steinberg"

        DitherAtkinson ->
            "atkinson"

        DitherStucki ->
            "stucki"

        DitherBayer4 ->
            "bayer4"

        DitherBayer8 ->
            "bayer8"

        DitherHalftone ->
            "halftone"

        DitherThreshold ->
            "threshold"


type alias ImageData =
    { data : String
    , fit : ImageFit
    , dither : DitherMode
    , threshold : Int
    , invert : Bool

    -- Tone before reduction. Zero for each is no change; a gamma of 0 is
    -- read as 1 by the renderer.
    , brightness : Int
    , contrast : Int
    , gamma : Float

    -- Halftone dot pitch in dots; 0 is the renderer's default.
    , cell : Int
    }


type Symbology
    = Code128
    | Code39
    | Code93
    | Ean13
    | Ean8
    | UpcA
    | Itf
    | Codabar
    | DataMatrix
    | Pdf417
    | Aztec


{-| Every symbology the server can render. UPC-E is absent on purpose: there is
no encoder for it, so offering it would produce a label that cannot print.
-}
allSymbologies : List Symbology
allSymbologies =
    [ Code128, Code39, Code93, Ean13, Ean8, UpcA, Itf, Codabar, DataMatrix, Pdf417, Aztec ]


symbologyToString : Symbology -> String
symbologyToString symbology =
    case symbology of
        Code128 ->
            "code128"

        Code39 ->
            "code39"

        Code93 ->
            "code93"

        Ean13 ->
            "ean13"

        Ean8 ->
            "ean8"

        UpcA ->
            "upca"

        Itf ->
            "itf"

        Codabar ->
            "codabar"

        DataMatrix ->
            "datamatrix"

        Pdf417 ->
            "pdf417"

        Aztec ->
            "aztec"


symbologyFromString : String -> Symbology
symbologyFromString s =
    List.filter (\sym -> symbologyToString sym == s) allSymbologies
        |> List.head
        |> Maybe.withDefault Code128


type alias BarcodeData =
    { symbology : Symbology
    , data : String
    , moduleDots : Int
    , showText : Bool
    , font : String
    , sizePt : Float
    }


{-| What a QR code is meant to carry.

A QR code encodes a string, and the difference between "a web address" and
"some text" is entirely a convention about how that string is written. A scanner
offers to open a link, dial a number or join a network based on that convention
alone. The content is stored as entered rather than as the encoded string, so a
Wi-Fi code can be opened a year later and have its password changed.

-}
type QRContent
    = PlainText String
    | WebAddress String
    | PhoneNumber String
    | EmailMessage EmailFields
    | TextMessage SmsFields
    | WiFiNetwork WiFiFields
    | Location GeoFields
    | ContactCard CardFields


type alias EmailFields =
    { to : String, subject : String, body : String }


type alias SmsFields =
    { number : String, body : String }


type alias WiFiFields =
    { ssid : String, password : String, security : String, hidden : Bool }


type alias GeoFields =
    { latitude : String, longitude : String }


type alias CardFields =
    { name : String, organisation : String, title : String, phone : String, email : String, url : String }


{-| Every content kind, in the order the interface offers them.
-}
allQRContents : List QRContent
allQRContents =
    [ PlainText "", WebAddress "", PhoneNumber "", EmailMessage emptyEmail, TextMessage emptySms, WiFiNetwork emptyWiFi, Location emptyGeo, ContactCard emptyCard ]


emptyEmail : EmailFields
emptyEmail =
    { to = "", subject = "", body = "" }


emptySms : SmsFields
emptySms =
    { number = "", body = "" }


emptyWiFi : WiFiFields
emptyWiFi =
    { ssid = "", password = "", security = "WPA", hidden = False }


emptyGeo : GeoFields
emptyGeo =
    { latitude = "", longitude = "" }


emptyCard : CardFields
emptyCard =
    { name = "", organisation = "", title = "", phone = "", email = "", url = "" }


{-| The discriminator the server stores alongside the content.
-}
qrKind : QRContent -> String
qrKind content =
    case content of
        PlainText _ ->
            "text"

        WebAddress _ ->
            "url"

        PhoneNumber _ ->
            "phone"

        EmailMessage _ ->
            "email"

        TextMessage _ ->
            "sms"

        WiFiNetwork _ ->
            "wifi"

        Location _ ->
            "geo"

        ContactCard _ ->
            "vcard"


{-| A human readable name for a content kind.
-}
qrKindLabel : QRContent -> String
qrKindLabel content =
    case content of
        PlainText _ ->
            "Plain text"

        WebAddress _ ->
            "Web address"

        PhoneNumber _ ->
            "Phone number"

        EmailMessage _ ->
            "Email"

        TextMessage _ ->
            "Text message"

        WiFiNetwork _ ->
            "Wi-Fi network"

        Location _ ->
            "Location"

        ContactCard _ ->
            "Contact card"


{-| A short description of the content, for the object list.
-}
qrSummary : QRContent -> String
qrSummary content =
    case content of
        PlainText value ->
            value

        WebAddress value ->
            value

        PhoneNumber value ->
            value

        EmailMessage fields ->
            fields.to

        TextMessage fields ->
            fields.number

        WiFiNetwork fields ->
            fields.ssid

        Location fields ->
            fields.latitude ++ ", " ++ fields.longitude

        ContactCard fields ->
            fields.name


{-| Switch to another kind, keeping whatever text carries over.

Retyping an address after picking the wrong kind is the sort of small
frustration that makes a tool feel careless, so the single-field kinds hand
their value along.

-}
withQRKind : QRContent -> QRContent -> QRContent
withQRKind target current =
    let
        carried =
            case current of
                PlainText value ->
                    value

                WebAddress value ->
                    value

                PhoneNumber value ->
                    value

                _ ->
                    ""
    in
    case target of
        PlainText _ ->
            PlainText carried

        WebAddress _ ->
            WebAddress carried

        PhoneNumber _ ->
            PhoneNumber carried

        other ->
            other


type alias QrData =
    { content : QRContent
    , ecc : String
    , moduleDots : Int
    }



-- LABEL


{-| The template slots referenced anywhere in a label, sorted and deduplicated.

Slots are read from the objects rather than from the declared parameters, so a
field appears the moment the user types {{sku}} and a declared parameter that
nothing uses can be pointed out.

The syntax matches the server's: {{name}}, optionally spaced, with the name
limited to word characters so that braces in a JSON payload are left alone.

-}
slotsIn : Label -> List String
slotsIn label =
    label.objects
        |> List.concatMap (bindableText >> slotNames)
        |> dedupe


{-| What to show for each field when drawing a preview.

A field with nothing in it falls back to its declared default, and then to its
own name. Emptiness is not a harmless placeholder: a barcode whose entire value
is one field encodes to nothing, and nothing is not a barcode, so the renderer
rejects it and the whole label — every other object included — fails to draw.
Standing the name in keeps the label drawable, and reads as a placeholder rather
than as a value, which an empty box does not.

Only for previews. A print sends the real values, and refuses when one is
missing, because a placeholder on paper is worse than a label that did not
print.

-}
previewValues : Label -> Dict String String -> Dict String String
previewValues label supplied =
    slotsIn label
        |> List.map (\name -> ( name, firstNonBlank [ Dict.get name supplied, declaredDefault label name, Just name ] name ))
        |> Dict.fromList


{-| Fields that have to be filled in before this label can be printed.

A date is never among them: it is resolved from the clock, so there is nothing
for anyone to supply. Anything carrying a default is not either — that is what a
default is for.

-}
missingValues : Label -> Dict String String -> List String
missingValues label supplied =
    slotsIn label
        |> List.filter
            (\name ->
                case paramNamed label name of
                    Just param ->
                        param.kind /= ParamDate && blank (Dict.get name supplied) && param.default == ""

                    Nothing ->
                        blank (Dict.get name supplied)
            )


paramNamed : Label -> String -> Maybe ParamDef
paramNamed label name =
    label.params |> List.filter (\p -> p.name == name) |> List.head


declaredDefault : Label -> String -> Maybe String
declaredDefault label name =
    paramNamed label name |> Maybe.map .default


blank : Maybe String -> Bool
blank value =
    String.trim (Maybe.withDefault "" value) == ""


firstNonBlank : List (Maybe String) -> String -> String
firstNonBlank candidates fallback =
    case candidates of
        first :: rest ->
            if blank first then
                firstNonBlank rest fallback

            else
                Maybe.withDefault fallback first

        [] ->
            fallback


{-| The width of one module in millimetres.

The narrow element of a barcode, and one cell of a QR code. It is the number a
scanner's specification is written in terms of, so it is the number to compare
against — a dot count means nothing without the resolution it was printed at.

-}
moduleWidthMm : Int -> Int -> Float
moduleWidthMm moduleDots dpi =
    dotsToMm moduleDots dpi


{-| The smallest module a scanner can be relied on to read, in millimetres.

Below about a quarter of a millimetre a symbol stops being reliably scannable:
that is roughly where the general-distribution minimum sits for the linear
symbologies, and where imagers start needing good light and a steady hand for
QR. It is a rule of thumb rather than a specification — a particular scanner may
do better or worse — so it is a warning and never a refusal.

At 203 dpi a dot is 0.125 mm, so this is the difference between one dot per
module and two.

-}
scannableModuleMm : Float
scannableModuleMm =
    0.25


{-| Whether a symbol printed with this module size can be relied on to scan.
-}
scannable : Int -> Int -> Bool
scannable moduleDots dpi =
    moduleWidthMm moduleDots dpi >= scannableModuleMm


{-| Whether this object's content carries a {{slot}}.
-}
hasSlot : Object -> Bool
hasSlot object =
    not (List.isEmpty (slotNames (bindableText object)))


bindableText : Object -> String
bindableText object =
    case object.props of
        Text data ->
            data.content

        Barcode data ->
            data.data

        Qr data ->
            qrSlotText data.content

        _ ->
            ""


{-| Every QR field that can carry a template slot.

A Wi-Fi password or a contact's name is exactly the sort of thing a template
exists to fill in, so slot detection has to reach inside the content rather than
stopping at the top level.

-}
qrSlotText : QRContent -> String
qrSlotText content =
    case content of
        PlainText value ->
            value

        WebAddress value ->
            value

        PhoneNumber value ->
            value

        EmailMessage fields ->
            String.join " " [ fields.to, fields.subject, fields.body ]

        TextMessage fields ->
            String.join " " [ fields.number, fields.body ]

        WiFiNetwork fields ->
            String.join " " [ fields.ssid, fields.password ]

        Location fields ->
            String.join " " [ fields.latitude, fields.longitude ]

        ContactCard fields ->
            String.join " " [ fields.name, fields.organisation, fields.title, fields.phone, fields.email, fields.url ]


slotNames : String -> List String
slotNames text =
    String.split "{{" text
        |> List.drop 1
        |> List.filterMap slotName


slotName : String -> Maybe String
slotName fragment =
    case String.split "}}" fragment of
        name :: _ :: _ ->
            let
                trimmed =
                    String.trim name
            in
            if trimmed /= "" && String.all isWordChar trimmed then
                Just trimmed

            else
                Nothing

        _ ->
            Nothing


isWordChar : Char -> Bool
isWordChar c =
    Char.isAlphaNum c || c == '_'


dedupe : List String -> List String
dedupe names =
    List.foldl
        (\name acc ->
            if List.member name acc then
                acc

            else
                name :: acc
        )
        []
        names
        |> List.sort


type alias ParamDef =
    { name : String
    , label : String

    -- What the field resolves to when nothing is supplied. A date ignores it:
    -- a date is always what the clock says.
    , default : String
    , kind : ParamKind
    , format : String
    , offsetDays : Int

    -- Leading zeroes and decimal places for a number. A serial that is
    -- sometimes seven and sometimes eight characters long makes a ragged label
    -- and a barcode that changes width between prints.
    , digits : Int
    , decimals : Int
    }


{-| How a field's value becomes text on the label.

Text is the default because a label saved before field types existed has to read
back as a label full of text fields.

-}
type ParamKind
    = ParamText
    | ParamDate
    | ParamNumber


paramKindToString : ParamKind -> String
paramKindToString kind =
    case kind of
        ParamDate ->
            "date"

        ParamNumber ->
            "number"

        ParamText ->
            ""


paramKindFrom : String -> ParamKind
paramKindFrom name =
    case name of
        "date" ->
            ParamDate

        "number" ->
            ParamNumber

        _ ->
            ParamText


newParam : String -> ParamDef
newParam name =
    { name = name
    , label = ""
    , default = ""
    , kind = ParamText
    , format = "%Y-%m-%d"
    , offsetDays = 0
    , digits = 0
    , decimals = 0
    }


type alias Label =
    { id : String
    , name : String
    , mediaId : String
    , dpi : Int
    , widthDots : Int
    , heightDots : Int
    , objects : List Object
    , isTemplate : Bool
    , params : List ParamDef
    }


type MediaKind
    = MediaGap
    | MediaBLine
    | MediaContinuous


mediaKindToString : MediaKind -> String
mediaKindToString kind =
    case kind of
        MediaGap ->
            "gap"

        MediaBLine ->
            "bline"

        MediaContinuous ->
            "continuous"


mediaKindFromString : String -> MediaKind
mediaKindFromString s =
    case s of
        "bline" ->
            MediaBLine

        "continuous" ->
            MediaContinuous

        _ ->
            MediaGap


type alias Media =
    { id : String
    , name : String
    , widthMm : Float
    , heightMm : Float
    , gapMm : Float
    , offsetMm : Float
    , kind : MediaKind
    }


type alias Printer =
    { id : String
    , name : String
    , transport : String
    , dpi : Int
    , density : Int
    , speed : Int
    , rotate180 : Bool

    -- The stock loaded in this printer. Empty means nobody has said, which is
    -- different from saying there is none: a mismatch is worth warning about
    -- and an unknown is not.
    , mediaId : String

    -- Moves the print across the label, in mm, positive to the right as it
    -- comes out. A correction for this printer, not part of any label.
    , offsetXMm : Float
    }


{-| Smallest first, by area.

The store orders stock by name, and names sort as text: "100x150mm" before
"30x20mm". Anyone picking a size is scanning for one, and sizes in order of
size are where they expect to find it.

-}
bySize : List Media -> List Media
bySize =
    List.sortBy (\m -> ( m.widthMm * m.heightMm, m.widthMm ))


{-| What stock is called when nobody has named it, in the form it is sold as.
-}
sizeName : Float -> Float -> String
sizeName width height =
    String.fromFloat width ++ "x" ++ String.fromFloat height ++ "mm"



-- DECODERS


decodeLabel : D.Decoder Label
decodeLabel =
    D.map8 (\id name mediaId dpi w h objects rest -> Label id name mediaId dpi w h objects rest.isTemplate rest.params)
        (D.field "id" D.string)
        (D.field "name" D.string)
        (D.field "mediaId" D.string)
        (D.field "dpi" D.int)
        (D.field "widthDots" D.int)
        (D.field "heightDots" D.int)
        (D.field "objects" (D.list decodeObject))
        (D.map2 (\isTemplate params -> { isTemplate = isTemplate, params = params })
            (optional "isTemplate" D.bool False)
            (optional "params" (D.list decodeParam) [])
        )


decodeParam : D.Decoder ParamDef
decodeParam =
    D.map8 ParamDef
        (D.field "name" D.string)
        (optional "label" D.string "")
        (optional "default" D.string "")
        (D.map paramKindFrom (optional "kind" D.string ""))
        (optional "format" D.string "%Y-%m-%d")
        (optional "offsetDays" D.int 0)
        (optional "digits" D.int 0)
        (optional "decimals" D.int 0)


decodeObject : D.Decoder Object
decodeObject =
    D.map8 (\id name x y w h rotation rest -> Object id name x y w h rotation rest.locked rest.hidden rest.props)
        (D.field "id" D.string)
        (optional "name" D.string "")
        (D.field "x" D.int)
        (D.field "y" D.int)
        (D.field "w" D.int)
        (D.field "h" D.int)
        (D.map normalDegrees (optional "rotation" D.int 0))
        (D.map3 (\locked hidden props -> { locked = locked, hidden = hidden, props = props })
            (optional "locked" D.bool False)
            (optional "hidden" D.bool False)
            decodeProps
        )


{-| Decode the payload named by the object's kind.

Reading the discriminator rather than trying each payload in turn means a
malformed object reports which kind failed, instead of "none of these matched".

-}
decodeProps : D.Decoder Props
decodeProps =
    D.field "kind" D.string
        |> D.andThen
            (\kind ->
                case kind of
                    "text" ->
                        D.map Text (D.field "text" decodeText)

                    "rect" ->
                        D.map Rect (D.field "rect" decodeRect)

                    "line" ->
                        D.map Line (D.field "line" decodeLine)

                    "ellipse" ->
                        D.map Ellipse (D.field "ellipse" decodeEllipse)

                    "image" ->
                        D.map Image (D.field "image" decodeImage)

                    "barcode" ->
                        D.map Barcode (D.field "barcode" decodeBarcode)

                    "qr" ->
                        D.map Qr (D.field "qr" decodeQr)

                    other ->
                        D.fail ("unknown object kind: " ++ other)
            )


decodeText : D.Decoder TextData
decodeText =
    D.map8
        (\content font sizePt bold italic align valign rest ->
            TextData content font sizePt bold italic align valign rest.lineSpacing rest.wrap rest.fit rest.invert rest.smoothing
        )
        (optional "content" D.string "")
        (optional "font" D.string "sans")
        (optional "sizePt" D.float 12)
        (optional "bold" D.bool False)
        (optional "italic" D.bool False)
        (D.map alignFromString (optional "align" D.string "left"))
        (D.map valignFromString (optional "valign" D.string "top"))
        (D.map5
            (\lineSpacing wrap fit invert smoothing ->
                { lineSpacing = lineSpacing, wrap = wrap, fit = fit, invert = invert, smoothing = smoothing }
            )
            (optional "lineSpacing" D.float 0)
            (optional "wrap" D.bool False)
            (optional "fit" D.bool False)
            (optional "invert" D.bool False)
            (D.map smoothingFromString (optional "smoothing" D.string "normal"))
        )


decodeRect : D.Decoder RectData
decodeRect =
    D.map3 RectData
        (optional "fill" D.bool False)
        (optional "thickness" D.int 1)
        (optional "radius" D.int 0)


decodeLine : D.Decoder LineData
decodeLine =
    D.map2 LineData
        (optional "thickness" D.int 1)
        (D.map
            (\s ->
                if s == "bl-tr" then
                    BottomLeftToTopRight

                else
                    TopLeftToBottomRight
            )
            (optional "direction" D.string "tl-br")
        )


decodeEllipse : D.Decoder EllipseData
decodeEllipse =
    D.map2 EllipseData
        (optional "fill" D.bool False)
        (optional "thickness" D.int 1)


decodeImage : D.Decoder ImageData
decodeImage =
    D.map5
        (\data fit dither threshold invert ->
            \tone -> ImageData data fit dither threshold invert tone.brightness tone.contrast tone.gamma tone.cell
        )
        (optional "data" D.string "")
        (D.map
            (\s ->
                case s of
                    "cover" ->
                        FitCover

                    "stretch" ->
                        FitStretch

                    _ ->
                        FitContain
            )
            (optional "fit" D.string "contain")
        )
        (D.map ditherFromString (optional "dither" D.string "threshold"))
        (optional "threshold" D.int 128)
        (optional "invert" D.bool False)
        |> D.andThen
            (\partial ->
                D.map4 (\brightness contrast gamma cell -> partial { brightness = brightness, contrast = contrast, gamma = gamma, cell = cell })
                    (optional "brightness" D.int 0)
                    (optional "contrast" D.int 0)
                    (optional "gamma" D.float 0)
                    (optional "cell" D.int 0)
            )


{-| An unknown name is read as a threshold, which is what an absent one has
always meant.
-}
ditherFromString : String -> DitherMode
ditherFromString s =
    allDitherModes
        |> List.filter (\mode -> ditherToString mode == s)
        |> List.head
        |> Maybe.withDefault DitherThreshold


decodeBarcode : D.Decoder BarcodeData
decodeBarcode =
    D.map6 BarcodeData
        (D.map symbologyFromString (optional "symbology" D.string "code128"))
        (optional "data" D.string "")
        (optional "moduleDots" D.int 2)
        (optional "showText" D.bool False)
        (optional "font" D.string "sans")
        (optional "sizePt" D.float 8)


decodeQr : D.Decoder QrData
decodeQr =
    D.map3 QrData
        decodeQRContent
        (optional "ecc" D.string "M")
        (optional "moduleDots" D.int 3)


{-| Read the content, defaulting to plain text.

A label written before the other kinds existed has no kind field and its data is
exactly what it should still encode.

-}
decodeQRContent : D.Decoder QRContent
decodeQRContent =
    optional "kind" D.string "text"
        |> D.andThen
            (\kind ->
                case kind of
                    "url" ->
                        D.map WebAddress (optional "data" D.string "")

                    "phone" ->
                        D.map PhoneNumber (optional "data" D.string "")

                    "email" ->
                        D.map EmailMessage (nested "email" decodeEmail emptyEmail)

                    "sms" ->
                        D.map TextMessage (nested "sms" decodeSms emptySms)

                    "wifi" ->
                        D.map WiFiNetwork (nested "wifi" decodeWiFi emptyWiFi)

                    "geo" ->
                        D.map Location (nested "geo" decodeGeo emptyGeo)

                    "vcard" ->
                        D.map ContactCard (nested "card" decodeCard emptyCard)

                    _ ->
                        D.map PlainText (optional "data" D.string "")
            )


nested : String -> D.Decoder a -> a -> D.Decoder a
nested field decoder fallback =
    optional field decoder fallback


decodeEmail : D.Decoder EmailFields
decodeEmail =
    D.map3 EmailFields
        (optional "to" D.string "")
        (optional "subject" D.string "")
        (optional "body" D.string "")


decodeSms : D.Decoder SmsFields
decodeSms =
    D.map2 SmsFields
        (optional "number" D.string "")
        (optional "body" D.string "")


decodeWiFi : D.Decoder WiFiFields
decodeWiFi =
    D.map4 WiFiFields
        (optional "ssid" D.string "")
        (optional "password" D.string "")
        (optional "security" D.string "WPA")
        (optional "hidden" D.bool False)


decodeGeo : D.Decoder GeoFields
decodeGeo =
    D.map2 GeoFields
        (optional "latitude" D.string "")
        (optional "longitude" D.string "")


decodeCard : D.Decoder CardFields
decodeCard =
    D.map6 CardFields
        (optional "name" D.string "")
        (optional "organisation" D.string "")
        (optional "title" D.string "")
        (optional "phone" D.string "")
        (optional "email" D.string "")
        (optional "url" D.string "")


decodeMedia : D.Decoder Media
decodeMedia =
    D.map7 Media
        (D.field "id" D.string)
        (D.field "name" D.string)
        (D.field "widthMm" D.float)
        (D.field "heightMm" D.float)
        (optional "gapMm" D.float 0)
        (optional "offsetMm" D.float 0)
        (D.map mediaKindFromString (D.field "kind" D.string))


decodePrinter : D.Decoder Printer
decodePrinter =
    D.map2 (<|)
        (D.map8 Printer
            (D.field "id" D.string)
            (D.field "name" D.string)
            (D.field "transport" D.string)
            (optional "dpi" D.int 203)
            (optional "density" D.int 0)
            (optional "speed" D.int 0)
            (optional "rotate180" D.bool False)
            (optional "mediaId" D.string "")
        )
        (optional "offsetXMm" D.float 0)


{-| A field that may be absent or null, with a fallback.

The server omits zero values, so nearly every field is optional on the way in
even though it is always present on the way out.

-}
optional : String -> D.Decoder a -> a -> D.Decoder a
optional field decoder fallback =
    D.oneOf
        [ D.field field decoder
        , D.succeed fallback
        ]



-- ENCODERS


encodeLabel : Label -> E.Value
encodeLabel label =
    E.object
        [ ( "id", E.string label.id )
        , ( "name", E.string label.name )
        , ( "mediaId", E.string label.mediaId )
        , ( "dpi", E.int label.dpi )
        , ( "widthDots", E.int label.widthDots )
        , ( "heightDots", E.int label.heightDots )
        , ( "objects", E.list encodeObject label.objects )
        , ( "isTemplate", E.bool label.isTemplate )
        , ( "params", E.list encodeParam label.params )
        ]


encodeParam : ParamDef -> E.Value
encodeParam param =
    E.object
        [ ( "name", E.string param.name )
        , ( "label", E.string param.label )
        , ( "default", E.string param.default )
        , ( "kind", E.string (paramKindToString param.kind) )
        , ( "format", E.string param.format )
        , ( "offsetDays", E.int param.offsetDays )
        , ( "digits", E.int param.digits )
        , ( "decimals", E.int param.decimals )
        ]


encodeObject : Object -> E.Value
encodeObject object =
    E.object
        ([ ( "id", E.string object.id )
         , ( "kind", E.string (kindOf object.props) )
         , ( "name", E.string object.name )
         , ( "x", E.int object.x )
         , ( "y", E.int object.y )
         , ( "w", E.int object.w )
         , ( "h", E.int object.h )
         , ( "rotation", E.int (normalDegrees object.rotation) )
         , ( "locked", E.bool object.locked )
         , ( "hidden", E.bool object.hidden )
         ]
            ++ [ encodeProps object.props ]
        )


encodeProps : Props -> ( String, E.Value )
encodeProps props =
    case props of
        Text data ->
            ( "text"
            , E.object
                [ ( "content", E.string data.content )
                , ( "font", E.string data.font )
                , ( "sizePt", E.float data.sizePt )
                , ( "bold", E.bool data.bold )
                , ( "italic", E.bool data.italic )
                , ( "align", E.string (alignToString data.align) )
                , ( "valign", E.string (valignToString data.valign) )
                , ( "lineSpacing", E.float data.lineSpacing )
                , ( "wrap", E.bool data.wrap )
                , ( "fit", E.bool data.fit )
                , ( "invert", E.bool data.invert )
                , ( "smoothing", E.string (smoothingToString data.smoothing) )
                ]
            )

        Rect data ->
            ( "rect"
            , E.object
                [ ( "fill", E.bool data.fill )
                , ( "thickness", E.int data.thickness )
                , ( "radius", E.int data.radius )
                ]
            )

        Line data ->
            ( "line"
            , E.object
                [ ( "thickness", E.int data.thickness )
                , ( "direction", E.string (lineDirectionToString data.direction) )
                ]
            )

        Ellipse data ->
            ( "ellipse"
            , E.object
                [ ( "fill", E.bool data.fill )
                , ( "thickness", E.int data.thickness )
                ]
            )

        Image data ->
            ( "image"
            , E.object
                [ ( "data", E.string data.data )
                , ( "fit", E.string (imageFitToString data.fit) )
                , ( "dither", E.string (ditherToString data.dither) )
                , ( "threshold", E.int data.threshold )
                , ( "invert", E.bool data.invert )
                , ( "brightness", E.int data.brightness )
                , ( "contrast", E.int data.contrast )
                , ( "gamma", E.float data.gamma )
                , ( "cell", E.int data.cell )
                ]
            )

        Barcode data ->
            ( "barcode"
            , E.object
                [ ( "symbology", E.string (symbologyToString data.symbology) )
                , ( "data", E.string data.data )
                , ( "moduleDots", E.int data.moduleDots )
                , ( "showText", E.bool data.showText )
                , ( "font", E.string data.font )
                , ( "sizePt", E.float data.sizePt )
                ]
            )

        Qr data ->
            ( "qr"
            , E.object
                ([ ( "kind", E.string (qrKind data.content) )
                 , ( "ecc", E.string data.ecc )
                 , ( "moduleDots", E.int data.moduleDots )
                 ]
                    ++ encodeQRContent data.content
                )
            )


{-| The content fields, as the server stores them: a single "data" string for
the simple kinds, a nested object for the composed ones.
-}
encodeQRContent : QRContent -> List ( String, E.Value )
encodeQRContent content =
    case content of
        PlainText value ->
            [ ( "data", E.string value ) ]

        WebAddress value ->
            [ ( "data", E.string value ) ]

        PhoneNumber value ->
            [ ( "data", E.string value ) ]

        EmailMessage fields ->
            [ ( "data", E.string "" )
            , ( "email"
              , E.object
                    [ ( "to", E.string fields.to )
                    , ( "subject", E.string fields.subject )
                    , ( "body", E.string fields.body )
                    ]
              )
            ]

        TextMessage fields ->
            [ ( "data", E.string "" )
            , ( "sms"
              , E.object
                    [ ( "number", E.string fields.number )
                    , ( "body", E.string fields.body )
                    ]
              )
            ]

        WiFiNetwork fields ->
            [ ( "data", E.string "" )
            , ( "wifi"
              , E.object
                    [ ( "ssid", E.string fields.ssid )
                    , ( "password", E.string fields.password )
                    , ( "security", E.string fields.security )
                    , ( "hidden", E.bool fields.hidden )
                    ]
              )
            ]

        Location fields ->
            [ ( "data", E.string "" )
            , ( "geo"
              , E.object
                    [ ( "latitude", E.string fields.latitude )
                    , ( "longitude", E.string fields.longitude )
                    ]
              )
            ]

        ContactCard fields ->
            [ ( "data", E.string "" )
            , ( "card"
              , E.object
                    [ ( "name", E.string fields.name )
                    , ( "organisation", E.string fields.organisation )
                    , ( "title", E.string fields.title )
                    , ( "phone", E.string fields.phone )
                    , ( "email", E.string fields.email )
                    , ( "url", E.string fields.url )
                    ]
              )
            ]


encodeMedia : Media -> E.Value
encodeMedia media =
    E.object
        [ ( "id", E.string media.id )
        , ( "name", E.string media.name )
        , ( "widthMm", E.float media.widthMm )
        , ( "heightMm", E.float media.heightMm )
        , ( "gapMm", E.float media.gapMm )
        , ( "offsetMm", E.float media.offsetMm )
        , ( "kind", E.string (mediaKindToString media.kind) )
        ]


encodePrinter : Printer -> E.Value
encodePrinter printer =
    E.object
        [ ( "id", E.string printer.id )
        , ( "name", E.string printer.name )
        , ( "transport", E.string printer.transport )
        , ( "dpi", E.int printer.dpi )
        , ( "density", E.int printer.density )
        , ( "speed", E.int printer.speed )
        , ( "rotate180", E.bool printer.rotate180 )
        , ( "mediaId", E.string printer.mediaId )
        , ( "offsetXMm", E.float printer.offsetXMm )
        ]


-- QUICK PRINT


{-| The blank space kept on every side of a quick-print sticker.

Three steps rather than a number: on a phone a choice between three buttons is
one tap, and the difference between 2 and 2.5 mm is not one anybody asks for.

-}
type Margin
    = MarginTight
    | MarginNormal
    | MarginWide


allMargins : List Margin
allMargins =
    [ MarginTight, MarginNormal, MarginWide ]


marginToString : Margin -> String
marginToString margin =
    case margin of
        MarginTight ->
            "tight"

        MarginNormal ->
            "normal"

        MarginWide ->
            "wide"


{-| Anything unrecognised is the default, as it is on the server.
-}
marginFromString : String -> Margin
marginFromString raw =
    case raw of
        "tight" ->
            MarginTight

        "wide" ->
            MarginWide

        _ ->
            MarginNormal


{-| The margin after this one, round from wide back to tight, for a single
button that steps through them.
-}
nextMargin : Margin -> Margin
nextMargin margin =
    case margin of
        MarginTight ->
            MarginNormal

        MarginNormal ->
            MarginWide

        MarginWide ->
            MarginTight


marginLabel : Margin -> String
marginLabel margin =
    case margin of
        MarginTight ->
            "Tight"

        MarginNormal ->
            "Normal"

        MarginWide ->
            "Wide"
