module View.Components.Properties exposing (view)

{-| The properties bar.

It sits across the top of the editor at a fixed height rather than in a side
panel that grows and shrinks with the selection. Selecting a different object
would otherwise move the canvas and every control on the page, which turns
comparing two objects into a game of chasing the fields around.

Fields are laid out in labelled groups that scroll sideways when there are more
than fit. The height never changes.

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
        , EllipseData
        , EmailFields
        , GeoFields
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
import Update exposing (Msg(..))


view : Model -> Editor -> Html Msg
view model editor =
    div [ class "properties" ]
        [ case Model.selectedObject editor of
            Nothing ->
                div [ class "properties-empty" ]
                    [ text "Select an object on the label to edit it." ]

            Just object ->
                div [ class "properties-groups" ]
                    (identity object
                        :: geometry editor object
                        ++ propsFields model object
                    )
        , templateGroup editor
        ]


{-| The kind and name of the selected object, so the bar always says what is
being edited even when the fields beside it look similar between kinds.
-}
identity : Object -> Html Msg
identity object =
    group (Types.kindOf object.props)
        [ field "Name"
            [ input
                [ class "input"
                , value object.name
                , Attr.placeholder object.id
                , onInput (\v -> UpdateSelected (\o -> { o | name = v }))
                ]
                []
            ]
        , field "Visible"
            [ checkbox "Shown" (not object.hidden) (\v -> UpdateSelected (\o -> { o | hidden = not v }))
            , checkbox "Locked" object.locked (\v -> UpdateSelected (\o -> { o | locked = v }))
            ]
        ]



-- GEOMETRY


geometry : Editor -> Object -> List (Html Msg)
geometry editor object =
    let
        millimetres dots =
            roundTo 1 (Types.dotsToMm dots editor.label.dpi)

        bounds =
            Model.boundsOf editor.sizes object
    in
    [ group "Position"
        [ field "X" [ numberInput object.x (\n o -> { o | x = n }) ]
        , field "Y" [ numberInput object.y (\n o -> { o | y = n }) ]
        ]
    , group "Size"
        (if Model.isContentSized object then
            -- Width and height are outputs here: the symbol decides them from
            -- its data and module size. Showing editable boxes would offer
            -- control that does not exist.
            [ field "Rendered"
                [ readOnly (String.fromInt bounds.w ++ " × " ++ String.fromInt bounds.h ++ " dots") ]
            , field "In mm"
                [ readOnly (String.fromFloat (millimetres bounds.w) ++ " × " ++ String.fromFloat (millimetres bounds.h)) ]
            ]

         else
            [ field "Width" [ numberInput object.w (\n o -> { o | w = max 1 n }) ]
            , field "Height" [ numberInput object.h (\n o -> { o | h = max 1 n }) ]
            , field "In mm"
                [ readOnly (String.fromFloat (millimetres object.w) ++ " × " ++ String.fromFloat (millimetres object.h)) ]
            ]
        )
    , group "Rotation"
        [ field "Angle"
            [ button [ class "button", onClick RotateSelected ]
                [ text (String.fromInt (Types.rotationToInt object.rotation) ++ "°") ]
            ]
        ]
    ]



-- PER-KIND FIELDS


propsFields : Model -> Object -> List (Html Msg)
propsFields model object =
    case object.props of
        Text data ->
            textFields model data

        Rect data ->
            rectFields data

        Line data ->
            lineFields data

        Ellipse data ->
            ellipseFields data

        Image _ ->
            [ group "Image" [ p [ class "hint" ] [ text "Replace the image data to change it." ] ] ]

        Barcode data ->
            barcodeFields model data

        Qr data ->
            qrFields data


textFields : Model -> TextData -> List (Html Msg)
textFields model data =
    let
        set f =
            UpdateSelected (mapText f)
    in
    [ group "Content"
        [ field "Text"
            [ textarea
                [ class "input input-multiline"
                , value data.content
                , onInput (\v -> set (\d -> { d | content = v }))
                ]
                []
            ]
        ]
    , group "Type"
        [ field "Font"
            [ select [ class "select", onInput (\v -> set (\d -> { d | font = v })) ]
                (Api.withDefault [ "sans" ] model.fonts
                    |> List.map (\family -> option [ value family, Attr.selected (family == data.font) ] [ text family ])
                )
            ]
        , field "Size"
            [ input
                [ class "input"
                , type_ "number"
                , step "0.5"
                , value (String.fromFloat data.sizePt)
                , onInput (\v -> set (\d -> { d | sizePt = Maybe.withDefault d.sizePt (String.toFloat v) }))
                ]
                []
            , span [ class "unit" ] [ text "pt" ]
            ]
        , field "Style"
            [ checkbox "Bold" data.bold (\v -> set (\d -> { d | bold = v }))
            , checkbox "Italic" data.italic (\v -> set (\d -> { d | italic = v }))
            , checkbox "Invert" data.invert (\v -> set (\d -> { d | invert = v }))
            ]
        ]
    , group "Layout"
        [ field "Align"
            [ select [ class "select", onInput (\v -> set (\d -> { d | align = alignFrom v })) ]
                (List.map (alignOption data.align) [ Types.AlignLeft, Types.AlignCenter, Types.AlignRight ])
            , select [ class "select", onInput (\v -> set (\d -> { d | valign = valignFrom v })) ]
                (List.map (valignOption data.valign) [ Types.VAlignTop, Types.VAlignMiddle, Types.VAlignBottom ])
            ]
        , field "Fitting"
            [ checkbox "Reflow" data.wrap (\v -> set (\d -> { d | wrap = v }))
            , checkbox "Shrink" data.fit (\v -> set (\d -> { d | fit = v }))
            ]
        , field "Edges"
            [ select
                [ class "select"
                , onInput (\v -> set (\d -> { d | smoothing = smoothingFrom v }))
                , title "A thermal printer has no grey, so this trades smoother curves against crisper stems."
                ]
                (List.map (smoothingOption data.smoothing) Types.allSmoothings)
            ]
        , field ""
            [ span [ class "hint" ]
                [ text
                    (if data.wrap then
                        "Text rewraps as you resize the box."

                     else
                        "Turn on Reflow and text rewraps as the box narrows."
                    )
                ]
            ]
        ]
    ]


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
        , field ""
            [ span [ class "hint" ] [ text "A box no taller than the line draws a straight rule." ] ]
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


barcodeFields : Model -> BarcodeData -> List (Html Msg)
barcodeFields model data =
    let
        set f =
            UpdateSelected (mapBarcode f)
    in
    [ group "Barcode"
        [ field "Symbology"
            [ select [ class "select", onInput (\v -> set (\d -> { d | symbology = symbologyFrom v })) ]
                (List.map (symbologyOption data.symbology) Types.allSymbologies)
            ]
        , field "Data"
            [ input [ class "input", value data.data, onInput (\v -> set (\d -> { d | data = v })) ] [] ]
        , field "Module"
            [ intInput data.moduleDots (\n -> set (\d -> { d | moduleDots = clamp 1 10 n }))
            , span [ class "unit" ] [ text "dots" ]
            ]
        ]
    , group "Caption"
        [ field "Show" [ checkbox "Human readable" data.showText (\v -> set (\d -> { d | showText = v })) ]
        , field "Font"
            [ select [ class "select", onInput (\v -> set (\d -> { d | font = v })) ]
                (Api.withDefault [ "sans" ] model.fonts
                    |> List.map (\family -> option [ value family, Attr.selected (family == data.font) ] [ text family ])
                )
            ]
        , field ""
            [ span [ class "hint" ] [ text "Drag a corner to change the module size." ] ]
        ]
    ]



-- QR


qrFields : QrData -> List (Html Msg)
qrFields data =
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
            [ field "Text"
                [ textarea [ class "input input-multiline", Attr.value value, onInput (\v -> set (always (PlainText v))) ] [] ]
            ]

        WebAddress value ->
            [ field "Address"
                [ input [ class "input", Attr.value value, Attr.placeholder "example.com/page", onInput (\v -> set (always (WebAddress v))) ] [] ]
            , field ""
                [ span [ class "hint" ] [ text "https:// is added if you leave it out." ] ]
            ]

        PhoneNumber value ->
            [ field "Number"
                [ input [ class "input", Attr.value value, Attr.placeholder "+47 12 34 56 78", onInput (\v -> set (always (PhoneNumber v))) ] [] ]
            ]

        EmailMessage fields ->
            let
                edit f v =
                    set (always (EmailMessage (f fields v)))
            in
            [ field "To" [ input [ class "input", Attr.value fields.to, onInput (edit (\r v -> { r | to = v })) ] [] ]
            , field "Subject" [ input [ class "input", Attr.value fields.subject, onInput (edit (\r v -> { r | subject = v })) ] [] ]
            , field "Body" [ textarea [ class "input input-multiline", Attr.value fields.body, onInput (edit (\r v -> { r | body = v })) ] [] ]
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
            [ field "Network" [ input [ class "input", Attr.value fields.ssid, Attr.placeholder "SSID", onInput (edit (\r v -> { r | ssid = v })) ] [] ]
            , field "Password" [ input [ class "input", Attr.value fields.password, onInput (edit (\r v -> { r | password = v })) ] [] ]
            , field "Security"
                [ select [ class "select", onInput (edit (\r v -> { r | security = v })) ]
                    (List.map
                        (\( key, name ) -> option [ value key, Attr.selected (key == fields.security) ] [ text name ])
                        [ ( "WPA", "WPA / WPA2" ), ( "WEP", "WEP" ), ( "nopass", "Open" ) ]
                    )
                ]
            , field "Hidden"
                [ checkbox "Hidden network" fields.hidden (\v -> set (always (WiFiNetwork { fields | hidden = v }))) ]
            , field ""
                [ span [ class "hint" ] [ text "Leave the password blank for an open network." ] ]
            ]

        Location fields ->
            let
                edit f v =
                    set (always (Location (f fields v)))
            in
            [ field "Latitude" [ input [ class "input", Attr.value fields.latitude, Attr.placeholder "63.4305", onInput (edit (\r v -> { r | latitude = v })) ] [] ]
            , field "Longitude" [ input [ class "input", Attr.value fields.longitude, Attr.placeholder "10.3951", onInput (edit (\r v -> { r | longitude = v })) ] [] ]
            ]

        ContactCard fields ->
            let
                edit f v =
                    set (always (ContactCard (f fields v)))
            in
            [ field "Name" [ input [ class "input", Attr.value fields.name, onInput (edit (\r v -> { r | name = v })) ] [] ]
            , field "Organisation" [ input [ class "input", Attr.value fields.organisation, onInput (edit (\r v -> { r | organisation = v })) ] [] ]
            , field "Title" [ input [ class "input", Attr.value fields.title, onInput (edit (\r v -> { r | title = v })) ] [] ]
            , field "Phone" [ input [ class "input", Attr.value fields.phone, onInput (edit (\r v -> { r | phone = v })) ] [] ]
            , field "Email" [ input [ class "input", Attr.value fields.email, onInput (edit (\r v -> { r | email = v })) ] [] ]
            , field "Web" [ input [ class "input", Attr.value fields.url, onInput (edit (\r v -> { r | url = v })) ] [] ]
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



-- TEMPLATE


templateGroup : Editor -> Html Msg
templateGroup editor =
    let
        slots =
            Types.slotsIn editor.label

        declared =
            List.map .name editor.label.params

        undeclared =
            List.filter (\name -> not (List.member name declared)) slots
    in
    div [ class "properties-template" ]
        [ div [ class "group-title" ] [ text "Template" ]
        , div [ class "group-fields" ]
            (field "Is a template" [ checkbox "Template" editor.label.isTemplate SetTemplate ]
                :: (if List.isEmpty slots then
                        [ field "" [ span [ class "hint" ] [ text "Write {{name}} in any value to add a field." ] ] ]

                    else
                        List.map (slotField editor) slots ++ [ declareField undeclared ]
                   )
            )
        ]


slotField : Editor -> String -> Html Msg
slotField editor name =
    field name
        [ input
            [ class "input"
            , value (Maybe.withDefault "" (Dict.get name editor.previewParams))
            , Attr.placeholder "preview value"
            , onInput (SetPreviewParam name)
            ]
            []
        ]


declareField : List String -> Html Msg
declareField undeclared =
    if List.isEmpty undeclared then
        field "" [ span [ class "hint" ] [ text "Used for the preview and for printing." ] ]

    else
        field ""
            [ button [ class "button", onClick DeclareSlots, title (String.join ", " undeclared) ]
                [ text "Save as fields" ]
            ]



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


group : String -> List (Html Msg) -> Html Msg
group name fields =
    div [ class "group" ]
        [ div [ class "group-title" ] [ text name ]
        , div [ class "group-fields" ] fields
        ]


field : String -> List (Html Msg) -> Html Msg
field name controls =
    div [ classList [ ( "field", True ), ( "field-unlabelled", name == "" ) ] ]
        [ label [ class "field-label" ] [ text name ]
        , div [ class "field-control" ] controls
        ]


readOnly : String -> Html Msg
readOnly content =
    span [ class "field-readonly" ] [ text content ]


numberInput : Int -> (Int -> Object -> Object) -> Html Msg
numberInput current apply =
    input
        [ class "input input-number"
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


alignOption : Types.Align -> Types.Align -> Html Msg
alignOption current align =
    option
        [ value (Types.alignToString align), Attr.selected (align == current) ]
        [ text (Types.alignToString align) ]


valignOption : Types.VAlign -> Types.VAlign -> Html Msg
valignOption current valign =
    option
        [ value (valignString valign), Attr.selected (valign == current) ]
        [ text (valignString valign) ]


symbologyOption : Types.Symbology -> Types.Symbology -> Html Msg
symbologyOption current symbology =
    option
        [ value (Types.symbologyToString symbology), Attr.selected (symbology == current) ]
        [ text (Types.symbologyToString symbology) ]


eccOption : String -> ( String, String ) -> Html Msg
eccOption current ( key, description ) =
    option [ value key, Attr.selected (key == current) ] [ text description ]


alignFrom : String -> Types.Align
alignFrom s =
    case s of
        "center" ->
            Types.AlignCenter

        "right" ->
            Types.AlignRight

        _ ->
            Types.AlignLeft


valignString : Types.VAlign -> String
valignString valign =
    case valign of
        Types.VAlignTop ->
            "top"

        Types.VAlignMiddle ->
            "middle"

        Types.VAlignBottom ->
            "bottom"


valignFrom : String -> Types.VAlign
valignFrom s =
    case s of
        "middle" ->
            Types.VAlignMiddle

        "bottom" ->
            Types.VAlignBottom

        _ ->
            Types.VAlignTop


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
