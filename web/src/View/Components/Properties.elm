module View.Components.Properties exposing (view)

{-| The properties bar.

It sits across the top of the editor at a fixed height rather than in a side
panel that grows and shrinks with the selection. Selecting a different object
would otherwise move the canvas and every control on the page, which turns
comparing two objects into a game of chasing the fields around.

It has two rows. The first is the same for every object: what it is, where it
is, and what can be done to it. The second is that kind of object's own
settings, given the whole width, so a text object's dozen controls sit where
they can be seen instead of scrolling sideways behind the alignment buttons.
The height never changes; either row scrolls sideways only if the window is too
narrow for it.

-}

import Api exposing (RemoteData(..))
import Dict
import Html exposing (Html, button, div, input, label, option, p, select, span, text, textarea)
import Html.Attributes as Attr exposing (checked, class, classList, step, title, type_, value)
import Html.Events exposing (onCheck, onClick, onInput)
import Model exposing (Editor, Model)
import Types
    exposing
        ( BarcodeData
        , CardFields
        , DitherMode(..)
        , EllipseData
        , EmailFields
        , GeoFields
        , ImageData
        , ImageFit(..)
        , LineData
        , Object
        , Props(..)
        , QRContent(..)
        , QrData
        , RectData
        , SmsFields
        , TextData
        , WiFiFields
        )
import Svg exposing (Svg)
import Update exposing (Align(..), Msg(..))
import View.Components.Icons as Icons


view : Model -> Editor -> Html Msg
view model editor =
    let
        current =
            Model.selectedObject editor
    in
    div [ class "properties" ]
        [ div [ class "properties-row" ]
            [ selected current
            , geometry editor current
            , actions (current /= Nothing)
            , resolution editor current
            ]
        , div [ class "properties-row properties-kind" ]
            (case current of
                Nothing ->
                    [ div [ class "properties-empty" ]
                        [ text "Select an object on the label to edit it." ]
                    ]

                Just object ->
                    propsFields model editor object
            )
        ]


{-| What is being edited.

The bar always says this, even when the fields beside it look identical between
two kinds, because the fields alone do not distinguish a barcode's value from a
text object's content.

The first row is a toolbar that is always there, whether or not anything is
selected. With nothing selected its controls are off rather than gone, so they
are where the hand expects them the moment something is.

-}
selected : Maybe Object -> Html Msg
selected current =
    div [ class "segment segment-selected" ]
        [ div [ class "segment-title" ] [ text "Selected" ]
        , div [ class "selected-identity" ]
            (case current of
                Just object ->
                    [ span [ class "badge" ] [ text (Types.kindOf object.props) ]
                    , input
                        [ class "input input-name"
                        , value object.name
                        , Attr.placeholder object.id
                        , Attr.attribute "aria-label" "Object name"
                        , onInput (\v -> UpdateSelected (\o -> { o | name = v }))
                        ]
                        []
                    ]

                Nothing ->
                    [ input
                        [ class "input input-name"
                        , Attr.disabled True
                        , Attr.placeholder "Nothing selected"
                        , Attr.attribute "aria-label" "Object name"
                        ]
                        []
                    ]
            )
        ]



-- GEOMETRY


{-| Position, size and rotation, in millimetres and degrees.

Millimetres are what the label is specified in and what the ruler on the desk
reads, so they are what the fields show. The document underneath stays in dots:
a millimetre is eight of them at 203 dpi and the conversion truncates, so
storing millimetres would mean an object nudged one step out and one step back
did not land where it started. The exact dot figures are in the readout at the
end of the bar.

-}
geometry : Editor -> Maybe Object -> Html Msg
geometry editor current =
    segment "Position & size · mm"
        (case current of
            Just object ->
                let
                    dpi =
                        editor.label.dpi
                in
                micro "X" [ mmInput dpi object.x (\n o -> { o | x = n }) ]
                    :: micro "Y" [ mmInput dpi object.y (\n o -> { o | y = n }) ]
                    :: boxFields dpi (Model.boundsOf editor.sizes object) object
                    ++ [ micro "Rotation" (rotation (Just object)) ]

            Nothing ->
                List.map (\name -> micro name [ blankNumber ]) [ "X", "Y", "W", "H" ]
                    ++ [ micro "Rotation" (rotation Nothing) ]
        )


blankNumber : Html Msg
blankNumber =
    input [ class "input input-number", Attr.disabled True, value "" ] []


{-| The box, which is not always the same thing as the size.

A barcode and a QR code decide their own extent: the module count comes from the
data and the module size from the design. The box around them is still the
designer's, and setting it larger is how a code gets a margin of its own inside
a crowded label. So the fields are editable and the renderer clamps upward — a
box smaller than the symbol is a request that cannot be granted rather than an
error — and the value shown is what was actually used, which is why it may not
be what was typed.

A barcode's height is the exception. The bars are drawn to it, so it behaves
like any other box dimension.

-}
boxFields : Int -> Model.Bounds -> Object -> List (Html Msg)
boxFields dpi bounds object =
    let
        width =
            micro "W" [ mmInput dpi (max object.w bounds.w) (\n o -> { o | w = max 1 n }) ]

        height =
            micro "H" [ mmInput dpi (max object.h bounds.h) (\n o -> { o | h = max 1 n }) ]
    in
    case object.props of
        Qr _ ->
            [ width, height ]

        Barcode _ ->
            [ width, micro "H" [ mmInput dpi object.h (\n o -> { o | h = max 1 n }) ] ]

        _ ->
            [ micro "W" [ mmInput dpi object.w (\n o -> { o | w = max 1 n }) ]
            , micro "H" [ mmInput dpi object.h (\n o -> { o | h = max 1 n }) ]
            ]


{-| Any angle, in whole degrees, and a quarter turn with one press.

The label is sent as a bitmap, so the printer never has to turn anything itself
and any angle prints exactly as drawn. Right angles are still by far the most
common — a label read along its length — so they keep a button of their own
rather than having to be typed.

-}
rotation : Maybe Object -> List (Html Msg)
rotation current =
    [ input
        [ class "input input-number input-degrees numeric"
        , type_ "number"
        , step "1"
        , Attr.disabled (current == Nothing)
        , Attr.attribute "aria-label" "Rotation in degrees"
        , value (current |> Maybe.map (.rotation >> String.fromInt) |> Maybe.withDefault "")
        , onInput
            (\v ->
                case String.toInt v of
                    Just degrees ->
                        UpdateSelected (\o -> { o | rotation = Types.normalDegrees degrees })

                    Nothing ->
                        NoOp
            )
        ]
        []
    , span [ class "unit" ] [ text "°" ]
    , iconButtonWhen (current /= Nothing) Icons.rotate "Turn 90° clockwise" RotateSelected
    ]



-- ACTIONS AND READOUT


{-| Align against the label, copy, and remove.

These act on the selection, so they belong beside the selection's fields rather
than in the bar at the top, which is about the document. They sit right after
position and rotation, in the same place whatever is selected, and are off when
nothing is.

-}
actions : Bool -> Html Msg
actions enabled =
    let
        button_ =
            iconButtonWhen enabled
    in
    segment "Align & arrange"
        [ div [ class "action-row" ]
            [ button_ Icons.alignStart "Align left" (AlignSelected AlignStart)
            , button_ Icons.alignCentre "Centre across" (AlignSelected AlignCentre)
            , button_ Icons.alignEnd "Align right" (AlignSelected AlignEnd)
            , button_ Icons.alignTop "Align top" (AlignSelected AlignTop)
            , button_ Icons.alignMiddle "Centre down" (AlignSelected AlignMiddle)
            , button_ Icons.alignBottom "Align bottom" (AlignSelected AlignBottom)
            , span [ class "action-gap" ] []
            , button_ Icons.raise "Bring forward" RaiseSelected
            , button_ Icons.lower "Send back" LowerSelected
            , button_ Icons.duplicate "Duplicate" DuplicateSelected
            , button
                [ class "icon-button icon-button-danger"
                , onClick DeleteSelected
                , Attr.disabled (not enabled)
                , title "Delete"
                , Attr.attribute "aria-label" "Delete"
                ]
                [ Icons.delete ]
            ]
        ]


{-| Where the object actually lands on the head, in dots.

Everything else in the bar is rounded millimetres. This is the number the
printer works in, and it is the one to read when something is a dot off.

-}
resolution : Editor -> Maybe Object -> Html Msg
resolution editor current =
    segment "Print resolution"
        [ div [ class "readout" ]
            (case current of
                Just object ->
                    let
                        bounds =
                            Model.boundsOf editor.sizes object
                    in
                    [ div [ class "readout-main numeric" ]
                        [ text (String.fromInt bounds.w ++ " × " ++ String.fromInt bounds.h ++ " dots") ]
                    , div [ class "readout-sub numeric" ]
                        [ text ("origin " ++ String.fromInt bounds.x ++ ", " ++ String.fromInt bounds.y) ]
                    ]

                Nothing ->
                    [ div [ class "readout-main numeric unset-readout" ] [ text "—" ]
                    , div [ class "readout-sub" ] [ text "" ]
                    ]
            )
        ]


iconButtonWhen : Bool -> Svg Msg -> String -> Msg -> Html Msg
iconButtonWhen enabled glyph name msg =
    button
        [ class "icon-button"
        , onClick msg
        , Attr.disabled (not enabled)
        , title name
        , Attr.attribute "aria-label" name
        ]
        [ glyph ]


-- PER-KIND FIELDS


propsFields : Model -> Editor -> Object -> List (Html Msg)
propsFields model editor object =
    case object.props of
        Text data ->
            textFields model editor object data

        Rect data ->
            rectFields data

        Line data ->
            lineFields data

        Ellipse data ->
            ellipseFields data

        Image data ->
            imageFields data

        Barcode data ->
            barcodeFields model editor object data

        Qr data ->
            qrFields editor object data


{-| A text object's settings, the way a word processor's toolbar has them.

The things changed most — the words, the face, the size — are fields; the rest
are toggles and icons, because a checkbox with a word beside it for bold is the
width of three buttons that everyone already recognises.

-}
textFields : Model -> Editor -> Object -> TextData -> List (Html Msg)
textFields model editor object data =
    let
        set f =
            UpdateSelected (mapText f)
    in
    [ slotGroup "Text"
        [ textarea
            [ class "input input-multiline text-content"
            , value data.content
            , Attr.attribute "aria-label" "Text"
            , onInput (\v -> set (\d -> { d | content = v }))
            ]
            []
        ]
    , group "Type"
        [ select
            [ class "select"
            , title "Font"
            , Attr.attribute "aria-label" "Font"
            , onInput (\v -> set (\d -> { d | font = v }))
            ]
            (fontOptions model data.font)
        , div [ class "micro-control" ]
            [ pointSize data.sizePt (\n -> set (\d -> { d | sizePt = n }))
            , span [ class "unit" ] [ text "pt" ]
            ]
        , div [ class "action-row" ]
            [ toggle (span [ class "glyph glyph-bold" ] [ text "B" ]) "Bold" data.bold (\v -> set (\d -> { d | bold = v }))
            , toggle (span [ class "glyph glyph-italic" ] [ text "I" ]) "Italic" data.italic (\v -> set (\d -> { d | italic = v }))
            , toggle Icons.invert "Invert: light text on a dark ground" data.invert (\v -> set (\d -> { d | invert = v }))
            ]
        , shrinkNotice editor object data
        ]
    , group "Alignment"
        [ div [ class "action-row" ]
            [ choice Icons.textLeft "Align left" (data.align == Types.AlignLeft) (set (\d -> { d | align = Types.AlignLeft }))
            , choice Icons.textCentre "Centre" (data.align == Types.AlignCenter) (set (\d -> { d | align = Types.AlignCenter }))
            , choice Icons.textRight "Align right" (data.align == Types.AlignRight) (set (\d -> { d | align = Types.AlignRight }))
            , span [ class "action-gap" ] []
            , choice Icons.alignTop "Top" (data.valign == Types.VAlignTop) (set (\d -> { d | valign = Types.VAlignTop }))
            , choice Icons.alignMiddle "Middle" (data.valign == Types.VAlignMiddle) (set (\d -> { d | valign = Types.VAlignMiddle }))
            , choice Icons.alignBottom "Bottom" (data.valign == Types.VAlignBottom) (set (\d -> { d | valign = Types.VAlignBottom }))
            ]
        ]
    , group "Fitting"
        [ checkbox "Reflow" data.wrap (\v -> set (\d -> { d | wrap = v }))
        , checkbox "Shrink" data.fit (\v -> set (\d -> { d | fit = v }))
        , select
            [ class "select"
            , onInput (\v -> set (\d -> { d | smoothing = smoothingFrom v }))
            , title "Edges. A thermal printer has no grey, so this trades smoother curves against crisper stems."
            , Attr.attribute "aria-label" "Edges"
            ]
            (List.map (smoothingOption data.smoothing) Types.allSmoothings)
        ]
    ]


{-| A button that is on or off, like bold.
-}
toggle : Html Msg -> String -> Bool -> (Bool -> Msg) -> Html Msg
toggle glyph name on toMsg =
    button
        [ classList [ ( "icon-button", True ), ( "is-active", on ) ]
        , onClick (toMsg (not on))
        , title name
        , Attr.attribute "aria-label" name
        , Attr.attribute "aria-pressed" (boolString on)
        ]
        [ glyph ]


{-| One of a set of buttons of which exactly one is on, like left, centre and
right.
-}
choice : Svg Msg -> String -> Bool -> Msg -> Html Msg
choice glyph name on msg =
    button
        [ classList [ ( "icon-button", True ), ( "is-active", on ) ]
        , onClick msg
        , title name
        , Attr.attribute "aria-label" name
        , Attr.attribute "aria-pressed" (boolString on)
        ]
        [ glyph ]


boolString : Bool -> String
boolString b =
    if b then
        "true"

    else
        "false"


{-| What shrink-to-fit actually did.

Without this the size field says 20 while the label prints 12, and the only
symptom is that the text looks coarse — which reads as a rendering fault rather
than as the box being too small. At 203 dpi the difference between 20 pt and
12 pt is the difference between clean letterforms and visibly chunky ones, so it
has to be said out loud.

-}
shrinkNotice : Editor -> Object -> TextData -> Html Msg
shrinkNotice editor object data =
    case Dict.get object.id editor.textMetrics of
        Just metrics ->
            if metrics.sizePt < data.sizePt - 0.01 then
                span
                    [ class "shrink-notice"
                    , title "Shrink to fit made the text smaller so it would fit the box. Enlarge the box, or reduce the size yourself, to print at a cleaner size."
                    ]
                    [ text ("→ prints at " ++ String.fromFloat metrics.sizePt ++ " pt") ]

            else
                text ""

        Nothing ->
            text ""


{-| What the module size came out as, and whether it will scan.

Two different things can be wrong and they are worth saying differently.

The box is a budget: a code that will not fit inside it is drawn with smaller
modules until it does. Without saying so, a designer who set a box and then
lengthened the data would see the symbol quietly get denser and read it as a
rendering fault rather than as the box doing its job. At one dot per module
there is nothing left to give and the symbol overflows the box instead.

And a module can be too small to read whether or not anything shrank it. A
label that prints perfectly and scans nowhere is the expensive failure here,
because it is only discovered by someone standing at a scanner with a box of
labels already printed. So the measurement is given in millimetres, which is
what a scanner's specification is written in, rather than in dots.

-}
moduleNotice : Editor -> Object -> Int -> Html Msg
moduleNotice editor object requested =
    let
        dpi =
            editor.label.dpi

        used =
            Dict.get object.id editor.sizes
                |> Maybe.map .moduleDots
                |> Maybe.withDefault 0
                |> (\n ->
                        if n <= 0 then
                            requested

                        else
                            n
                   )

        overflowed =
            Dict.get object.id editor.sizes
                |> Maybe.map (\size -> size.contentW > object.w && object.w > 0)
                |> Maybe.withDefault False
    in
    span [ class "notice-stack" ]
        [ if overflowed then
            span
                [ class "shrink-notice"
                , title "Even at one dot per module the symbol is wider than the box. Give it more room, or shorten the data."
                ]
                [ text "→ too wide for the box" ]

          else if used < requested then
            span
                [ class "shrink-notice"
                , title "The symbol was shrunk to fit the box. Give it more room to print at the size you asked for."
                ]
                [ text ("→ prints at " ++ String.fromInt used) ]

          else
            text ""
        , if Types.scannable used dpi then
            text ""

          else
            span
                [ class "scan-notice"
                , title
                    ("A module this small is below about "
                        ++ String.fromFloat Types.scannableModuleMm
                        ++ " mm, which is roughly where symbols stop reading reliably. Widen the module, or give the code more room."
                    )
                ]
                [ text ("⚠ " ++ millimetresOf used dpi ++ " mm modules may not scan") ]
        ]


millimetresOf : Int -> Int -> String
millimetresOf moduleDots dpi =
    String.fromFloat (roundTo 2 (Types.moduleWidthMm moduleDots dpi))


rectFields : RectData -> List (Html Msg)
rectFields data =
    let
        set f =
            UpdateSelected (mapRect f)
    in
    [ group "Box"
        [ field "Fill" [ checkbox "Filled" data.fill (\v -> set (\d -> { d | fill = v })) ]
        , field "Thickness" [ intInput data.thickness (\n -> set (\d -> { d | thickness = max 0 n })) ]
        , field "Radius" [ intInput data.radius (\n -> set (\d -> { d | radius = max 0 n })) ]
        ]
    ]


lineFields : LineData -> List (Html Msg)
lineFields data =
    let
        set f =
            UpdateSelected (mapLine f)
    in
    [ group "Line"
        [ field "Thickness" [ intInput data.thickness (\n -> set (\d -> { d | thickness = max 1 n })) ]
        , field "Direction"
            [ select
                [ class "select"
                , onInput (\v -> set (\d -> { d | direction = directionFrom v }))
                ]
                [ option [ value "tl-br", Attr.selected (data.direction == Types.TopLeftToBottomRight) ] [ text "↘ down" ]
                , option [ value "bl-tr", Attr.selected (data.direction == Types.BottomLeftToTopRight) ] [ text "↗ up" ]
                ]
            ]
        ]
    ]


ellipseFields : EllipseData -> List (Html Msg)
ellipseFields data =
    let
        set f =
            UpdateSelected (mapEllipse f)
    in
    [ group "Ellipse"
        [ field "Fill" [ checkbox "Filled" data.fill (\v -> set (\d -> { d | fill = v })) ]
        , field "Thickness" [ intInput data.thickness (\n -> set (\d -> { d | thickness = max 1 n })) ]
        ]
    ]


{-| An image is reduced to one bit before it prints, and how that reduction is
done is the whole difference between a photograph and a silhouette.

Dithering trades a grey it cannot print for a texture it can, which is right for
a photograph and wrong for a line drawing — dithering a logo puts speckle into
what was a clean edge. The threshold is what the choice comes down to when
dithering is off, so it only appears then.

-}
imageFields : ImageData -> List (Html Msg)
imageFields data =
    let
        set f =
            UpdateSelected (mapImage f)

        -- The cut point matters wherever a dot is decided by comparing against
        -- one level: a threshold, and every error diffusion method. Ordered
        -- dithering and the halftone bring their own.
        usesThreshold =
            List.member data.dither
                [ Types.DitherThreshold, Types.DitherFloydSteinberg, Types.DitherAtkinson, Types.DitherStucki ]
    in
    [ group "Image"
        [ field "Fit"
            [ select [ class "select", onInput (\v -> set (\d -> { d | fit = fitFrom v })) ]
                (List.map (fitOption data.fit) [ Types.FitContain, Types.FitCover, Types.FitStretch ])
            ]
        , field "Reduction"
            [ select
                [ class "select"
                , title "A thermal printer has no grey. Dithering trades it for texture, which suits photographs and spoils line art."
                , onInput (\v -> set (\d -> { d | dither = Types.ditherFromString v }))
                ]
                (List.map (ditherOption data.dither) Types.allDitherModes)
            ]
        , if usesThreshold then
            field "Cut"
                [ intInput data.threshold (\n -> set (\d -> { d | threshold = clamp 1 254 n })) ]

          else
            text ""
        , if data.dither == Types.DitherHalftone then
            field "Dot pitch"
                [ intInput (cellOf data) (\n -> set (\d -> { d | cell = clamp 2 32 n }))
                , span [ class "unit" ] [ text "dots" ]
                ]

          else
            text ""
        , field "Ink" [ checkbox "Invert" data.invert (\v -> set (\d -> { d | invert = v })) ]
        ]
    , group "Tone"
        [ field "Brightness" (slider data.brightness (\n -> set (\d -> { d | brightness = n })))
        , field "Contrast" (slider data.contrast (\n -> set (\d -> { d | contrast = n })))
        , field "Gamma"
            [ input
                [ class "input input-number numeric"
                , type_ "number"
                , step "0.1"
                , Attr.min "0.2"
                , Attr.max "5"
                , title "Above 1 lightens the mid-tones. Thermal dots spread as they print, so a photo usually wants 1.5 to 2."
                , value (String.fromFloat (gammaOf data))
                , onInput
                    (\v ->
                        case String.toFloat v of
                            Just g ->
                                set (\d -> { d | gamma = clamp 0.2 5 g })

                            Nothing ->
                                NoOp
                    )
                ]
                []
            ]
        , button
            [ class "link-button"
            , Attr.disabled (data.brightness == 0 && data.contrast == 0 && gammaOf data == 1)
            , onClick (set (\d -> { d | brightness = 0, contrast = 0, gamma = 0 }))
            ]
            [ text "Reset" ]
        ]
    ]


{-| A -100 to 100 adjustment, with its value beside it: a slider alone says
which way, not how far.
-}
slider : Int -> (Int -> Msg) -> List (Html Msg)
slider current toMsg =
    [ input
        [ class "slider"
        , type_ "range"
        , Attr.min "-100"
        , Attr.max "100"
        , step "5"
        , value (String.fromInt current)
        , onInput (\v -> toMsg (Maybe.withDefault current (String.toInt v)))
        ]
        []
    , span [ class "slider-value numeric" ] [ text (String.fromInt current) ]
    ]


gammaOf : ImageData -> Float
gammaOf data =
    if data.gamma <= 0 then
        1

    else
        data.gamma


cellOf : ImageData -> Int
cellOf data =
    if data.cell <= 0 then
        6

    else
        data.cell


fitOption : ImageFit -> ImageFit -> Html Msg
fitOption current fit =
    option [ value (Types.imageFitToString fit), Attr.selected (fit == current) ]
        [ text
            (case fit of
                Types.FitContain ->
                    "Fit inside"

                Types.FitCover ->
                    "Fill and crop"

                Types.FitStretch ->
                    "Stretch"
            )
        ]


fitFrom : String -> ImageFit
fitFrom name =
    case name of
        "cover" ->
            Types.FitCover

        "stretch" ->
            Types.FitStretch

        _ ->
            Types.FitContain


ditherOption : DitherMode -> DitherMode -> Html Msg
ditherOption current mode =
    option [ value (Types.ditherToString mode), Attr.selected (mode == current) ]
        [ text
            (case mode of
                Types.DitherFloydSteinberg ->
                    "Floyd–Steinberg"

                Types.DitherAtkinson ->
                    "Atkinson"

                Types.DitherStucki ->
                    "Stucki"

                Types.DitherBayer4 ->
                    "Ordered 4×4"

                Types.DitherBayer8 ->
                    "Ordered 8×8"

                Types.DitherHalftone ->
                    "Halftone"

                Types.DitherThreshold ->
                    "Threshold"
            )
        ]


barcodeFields : Model -> Editor -> Object -> BarcodeData -> List (Html Msg)
barcodeFields model editor object data =
    let
        set f =
            UpdateSelected (mapBarcode f)
    in
    [ group "Encoded data"
        [ slotField "Value"
            [ input [ class "input", value data.data, onInput (\v -> set (\d -> { d | data = v })) ] [] ]
        , field "Symbology"
            [ select [ class "select", onInput (\v -> set (\d -> { d | symbology = symbologyFrom v })) ]
                (List.map (symbologyOption data.symbology) Types.allSymbologies)
            ]
        , field "Module"
            [ intInput data.moduleDots (\n -> set (\d -> { d | moduleDots = clamp 1 10 n }))
            , span [ class "unit" ] [ text "dots" ]
            , moduleNotice editor object data.moduleDots
            ]
        ]
    , group "Caption"
        [ field "Show" [ checkbox "Human readable" data.showText (\v -> set (\d -> { d | showText = v })) ]
        , field "Font"
            [ select [ class "select", onInput (\v -> set (\d -> { d | font = v })) ]
                (fontOptions model data.font)
            ]
        , field "Size"
            [ pointSize data.sizePt (\n -> set (\d -> { d | sizePt = n }))
            , span [ class "unit" ] [ text "pt" ]
            ]
        ]
    ]



-- QR


qrFields : Editor -> Object -> QrData -> List (Html Msg)
qrFields editor object data =
    let
        set f =
            UpdateSelected (mapQr f)
    in
    [ group "QR code"
        [ field "Carries"
            [ select
                [ class "select"
                , onInput (\v -> set (\d -> { d | content = Types.withQRKind (contentFrom v) d.content }))
                ]
                (List.map (contentOption data.content) Types.allQRContents)
            ]
        , field "Correction"
            [ select [ class "select", onInput (\v -> set (\d -> { d | ecc = v })) ]
                (List.map (eccOption data.ecc)
                    [ ( "L", "Low, 7%" ), ( "M", "Medium, 15%" ), ( "Q", "Quartile, 25%" ), ( "H", "High, 30%" ) ]
                )
            ]
        , field "Module"
            [ intInput data.moduleDots (\n -> set (\d -> { d | moduleDots = clamp 1 10 n }))
            , span [ class "unit" ] [ text "dots" ]
            , moduleNotice editor object data.moduleDots
            ]
        ]
    , group (Types.qrKindLabel data.content) (contentFields data.content (\f -> set (\d -> { d | content = f d.content })))
    ]


{-| The fields for one content kind.

Each kind gets exactly the fields a scanner will act on, so nobody has to know
that a Wi-Fi code is really a semicolon-separated record with an escaping rule.

-}
contentFields : QRContent -> ((QRContent -> QRContent) -> Msg) -> List (Html Msg)
contentFields content set =
    case content of
        PlainText value ->
            [ slotField "Text"
                [ textarea [ class "input input-multiline", Attr.value value, onInput (\v -> set (always (PlainText v))) ] [] ]
            ]

        WebAddress value ->
            [ slotField "Address"
                [ input
                    [ class "input"
                    , Attr.value value
                    , Attr.placeholder "example.com/page"
                    , title "https:// is added if you leave it out."
                    , onInput (\v -> set (always (WebAddress v)))
                    ]
                    []
                ]
            ]

        PhoneNumber value ->
            [ slotField "Number"
                [ input [ class "input", Attr.value value, Attr.placeholder "+47 12 34 56 78", onInput (\v -> set (always (PhoneNumber v))) ] [] ]
            ]

        EmailMessage fields ->
            let
                edit f v =
                    set (always (EmailMessage (f fields v)))
            in
            [ slotField "To" [ input [ class "input", Attr.value fields.to, onInput (edit (\r v -> { r | to = v })) ] [] ]
            , slotField "Subject" [ input [ class "input", Attr.value fields.subject, onInput (edit (\r v -> { r | subject = v })) ] [] ]
            , slotField "Body" [ textarea [ class "input input-multiline", Attr.value fields.body, onInput (edit (\r v -> { r | body = v })) ] [] ]
            ]

        TextMessage fields ->
            let
                edit f v =
                    set (always (TextMessage (f fields v)))
            in
            [ field "Number" [ input [ class "input", Attr.value fields.number, onInput (edit (\r v -> { r | number = v })) ] [] ]
            , field "Message" [ textarea [ class "input input-multiline", Attr.value fields.body, onInput (edit (\r v -> { r | body = v })) ] [] ]
            ]

        WiFiNetwork fields ->
            let
                edit f v =
                    set (always (WiFiNetwork (f fields v)))
            in
            [ slotField "Network" [ input [ class "input", Attr.value fields.ssid, Attr.placeholder "SSID", onInput (edit (\r v -> { r | ssid = v })) ] [] ]
            , slotField "Password" [ input [ class "input", Attr.value fields.password, onInput (edit (\r v -> { r | password = v })) ] [] ]
            , field "Security"
                [ select [ class "select", onInput (edit (\r v -> { r | security = v })) ]
                    (List.map
                        (\( key, name ) -> option [ value key, Attr.selected (key == fields.security) ] [ text name ])
                        [ ( "WPA", "WPA / WPA2" ), ( "WEP", "WEP" ), ( "nopass", "Open" ) ]
                    )
                ]
            , field "Hidden"
                [ checkbox "Hidden network" fields.hidden (\v -> set (always (WiFiNetwork { fields | hidden = v }))) ]
            ]

        Location fields ->
            let
                edit f v =
                    set (always (Location (f fields v)))
            in
            [ slotField "Latitude" [ input [ class "input", Attr.value fields.latitude, Attr.placeholder "63.4305", onInput (edit (\r v -> { r | latitude = v })) ] [] ]
            , slotField "Longitude" [ input [ class "input", Attr.value fields.longitude, Attr.placeholder "10.3951", onInput (edit (\r v -> { r | longitude = v })) ] [] ]
            ]

        ContactCard fields ->
            let
                edit f v =
                    set (always (ContactCard (f fields v)))
            in
            [ slotField "Name" [ input [ class "input", Attr.value fields.name, onInput (edit (\r v -> { r | name = v })) ] [] ]
            , slotField "Organisation" [ input [ class "input", Attr.value fields.organisation, onInput (edit (\r v -> { r | organisation = v })) ] [] ]
            , slotField "Title" [ input [ class "input", Attr.value fields.title, onInput (edit (\r v -> { r | title = v })) ] [] ]
            , slotField "Phone" [ input [ class "input", Attr.value fields.phone, onInput (edit (\r v -> { r | phone = v })) ] [] ]
            , slotField "Email" [ input [ class "input", Attr.value fields.email, onInput (edit (\r v -> { r | email = v })) ] [] ]
            , slotField "Web" [ input [ class "input", Attr.value fields.url, onInput (edit (\r v -> { r | url = v })) ] [] ]
            ]


contentOption : QRContent -> QRContent -> Html Msg
contentOption current candidate =
    option
        [ value (Types.qrKind candidate)
        , Attr.selected (Types.qrKind candidate == Types.qrKind current)
        ]
        [ text (Types.qrKindLabel candidate) ]


contentFrom : String -> QRContent
contentFrom kind =
    Types.allQRContents
        |> List.filter (\c -> Types.qrKind c == kind)
        |> List.head
        |> Maybe.withDefault (PlainText "")



-- PROPS MAPPING
--
-- Each of these leaves an object untouched when its payload is not the kind
-- being edited. The bar only shows fields for the selected object's own kind,
-- so the fallback is unreachable in practice; making it a no-op rather than a
-- crash means a stale message in flight cannot take the page down.


mapText : (TextData -> TextData) -> Object -> Object
mapText f object =
    case object.props of
        Text data ->
            { object | props = Text (f data) }

        _ ->
            object


mapRect : (RectData -> RectData) -> Object -> Object
mapRect f object =
    case object.props of
        Rect data ->
            { object | props = Rect (f data) }

        _ ->
            object


mapLine : (LineData -> LineData) -> Object -> Object
mapLine f object =
    case object.props of
        Line data ->
            { object | props = Line (f data) }

        _ ->
            object


mapEllipse : (EllipseData -> EllipseData) -> Object -> Object
mapEllipse f object =
    case object.props of
        Ellipse data ->
            { object | props = Ellipse (f data) }

        _ ->
            object


mapImage : (ImageData -> ImageData) -> Object -> Object
mapImage f object =
    case object.props of
        Image data ->
            { object | props = Image (f data) }

        _ ->
            object


mapBarcode : (BarcodeData -> BarcodeData) -> Object -> Object
mapBarcode f object =
    case object.props of
        Barcode data ->
            { object | props = Barcode (f data) }

        _ ->
            object


mapQr : (QrData -> QrData) -> Object -> Object
mapQr f object =
    case object.props of
        Qr data ->
            { object | props = Qr (f data) }

        _ ->
            object



-- FIELD HELPERS


{-| One titled division of the bar.

The title is what makes a row of unlabelled boxes readable: X, Y, W and H mean
nothing without "position and size" over them, and the same four letters appear
again under other headings elsewhere in the application.

-}
segment : String -> List (Html Msg) -> Html Msg
segment name controls =
    div [ classList [ ( "segment", True ), ( "segment-untitled", name == "" ) ] ]
        [ div [ class "segment-title" ] [ text name ]
        , div [ class "segment-body" ] controls
        ]


{-| A titled segment for the per-kind fields.

The one holding the object's own value is marked so it takes whatever width is
left over: the value is what is being edited, and on the design's bar it is the
widest field by a long way.

-}
group : String -> List (Html Msg) -> Html Msg
group name controls =
    div
        [ classList
            [ ( "segment", True )
            , ( "segment-content", List.member name [ "Content", "Encoded data" ] )
            ]
        ]
        [ div [ class "segment-title" ] [ text name ]
        , div [ class "segment-body" ] controls
        ]


{-| A single control under its own very small label.
-}
micro : String -> List (Html Msg) -> Html Msg
micro name controls =
    div [ classList [ ( "micro", True ), ( "micro-unlabelled", name == "" ) ] ]
        [ label [ class "micro-label" ] [ text name ]
        , div [ class "micro-control" ] controls
        ]


field : String -> List (Html Msg) -> Html Msg
field =
    micro


{-| A segment holding a value that can carry {{slots}}, marked in its title
the same way `slotField` marks a field.
-}
slotGroup : String -> List (Html Msg) -> Html Msg
slotGroup name controls =
    div [ class "segment segment-content" ]
        [ div [ class "segment-title" ]
            [ text name
            , span
                [ class "slot-mark"
                , title "Write {{name}} anywhere in this field and it becomes a field filled in at print time."
                ]
                [ text "{{}}" ]
            ]
        , div [ class "segment-body" ] controls
        ]


{-| A field whose value can carry {{slots}}.

Every one of these is marked the same way, because which of them accept a
variable is not guessable and there is no reason for it to differ between a
text object, a barcode and the seven things a QR code can hold. They all do.

The mark is the syntax itself. A word like "variable" would need explaining;
{{}} is the thing you type.

-}
slotField : String -> List (Html Msg) -> Html Msg
slotField name controls =
    div [ class "micro" ]
        [ label [ class "micro-label" ]
            [ text name
            , span
                [ class "slot-mark"
                , title "Write {{name}} anywhere in this field and it becomes a field filled in at print time."
                ]
                [ text "{{}}" ]
            ]
        , div [ class "micro-control" ] controls
        ]


{-| A type size in points, in half-point steps.

Half steps in both directions, and a floor at the smallest size the renderer
will try. Whole points are too coarse at 203 dpi, where a point is under three
dots and one step changes the stroke weight visibly.

-}
pointSize : Float -> (Float -> Msg) -> Html Msg
pointSize current toMsg =
    input
        [ class "input input-number numeric"
        , type_ "number"
        , step "0.5"
        , Attr.min "4"
        , value (String.fromFloat current)
        , onInput (\v -> toMsg (Maybe.withDefault current (String.toFloat v)))
        ]
        []


readOnly : String -> Html Msg
readOnly content =
    span [ class "field-readonly numeric" ] [ text content ]


millimetres : Int -> Int -> String
millimetres dpi dots =
    String.fromFloat (roundTo 1 (Types.dotsToMm dots dpi))


{-| A length in millimetres, stored in dots.

The field is only rewritten from the model when the value it would show differs
from what was typed, which is what stops "1.05" collapsing to "1.1" under the
cursor while the user is still adding digits.

-}
mmInput : Int -> Int -> (Int -> Object -> Object) -> Html Msg
mmInput dpi current apply =
    input
        [ class "input input-number numeric"
        , type_ "number"
        , step "0.1"
        , value (millimetres dpi current)
        , onInput
            (\v ->
                case String.toFloat v of
                    Just mm ->
                        UpdateSelected (\o -> apply (Types.mmToDots mm dpi) o)

                    Nothing ->
                        NoOp
            )
        ]
        []


numberInput : Int -> (Int -> Object -> Object) -> Html Msg
numberInput current apply =
    input
        [ class "input input-number numeric"
        , type_ "number"
        , value (String.fromInt current)
        , onInput (\v -> UpdateSelected (\o -> apply (Maybe.withDefault current (String.toInt v)) o))
        ]
        []


intInput : Int -> (Int -> Msg) -> Html Msg
intInput current toMsg =
    input
        [ class "input input-number"
        , type_ "number"
        , value (String.fromInt current)
        , onInput (\v -> toMsg (Maybe.withDefault current (String.toInt v)))
        ]
        []


checkbox : String -> Bool -> (Bool -> Msg) -> Html Msg
checkbox name current toMsg =
    label [ class "checkbox" ]
        [ input [ type_ "checkbox", checked current, onCheck toMsg ] []
        , span [] [ text name ]
        ]


smoothingOption : Types.Smoothing -> Types.Smoothing -> Html Msg
smoothingOption current smoothing =
    option
        [ value (Types.smoothingToString smoothing), Attr.selected (smoothing == current) ]
        [ text (Types.smoothingLabel smoothing) ]


smoothingFrom : String -> Types.Smoothing
smoothingFrom s =
    Types.allSmoothings
        |> List.filter (\v -> Types.smoothingToString v == s)
        |> List.head
        |> Maybe.withDefault Types.NormalSmoothing


symbologyOption : Types.Symbology -> Types.Symbology -> Html Msg
symbologyOption current symbology =
    option
        [ value (Types.symbologyToString symbology), Attr.selected (symbology == current) ]
        [ text (Types.symbologyToString symbology) ]


eccOption : String -> ( String, String ) -> Html Msg
eccOption current ( key, description ) =
    option [ value key, Attr.selected (key == current) ] [ text description ]


directionFrom : String -> Types.LineDirection
directionFrom s =
    if s == "bl-tr" then
        Types.BottomLeftToTopRight

    else
        Types.TopLeftToBottomRight


symbologyFrom : String -> Types.Symbology
symbologyFrom s =
    Types.allSymbologies
        |> List.filter (\sym -> Types.symbologyToString sym == s)
        |> List.head
        |> Maybe.withDefault Types.Code128


roundTo : Int -> Float -> Float
roundTo places n =
    let
        factor =
            toFloat (10 ^ places)
    in
    toFloat (round (n * factor)) / factor


{-| The font menu's entries, falling back to the built-in family until the
list has loaded.
-}
fontOptions : Model -> String -> List (Html Msg)
fontOptions model current =
    Api.withDefault [ { family = "sans", name = "Go Sans", sticker = False } ] model.fonts
        |> List.map (\f -> option [ value f.family, Attr.selected (f.family == current) ] [ text f.name ])
