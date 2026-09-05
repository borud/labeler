module View.Components.Properties exposing (view)

{-| The properties panel for the selected object.
-}

import Api exposing (RemoteData(..))
import Dict
import Html exposing (Html, button, div, h2, input, label, option, p, select, span, text, textarea)
import Html.Attributes as Attr exposing (checked, class, step, type_, value)
import Html.Events exposing (onCheck, onClick, onInput)
import Model exposing (Editor, Model)
import Types exposing (BarcodeData, EllipseData, LineData, Object, Props(..), QrData, RectData, TextData)
import Update exposing (Msg(..))


view : Model -> Editor -> Html Msg
view model editor =
    div []
        [ h2 [ class "sidebar-title" ] [ text "Properties" ]
        , case Model.selectedObject editor of
            Nothing ->
                p [ class "hint" ] [ text "Select an object on the label." ]

            Just object ->
                div []
                    [ geometry editor object
                    , propsFields model object
                    ]
        , template editor
        ]


{-| The template panel.

Slots are discovered from the label's own content, so a field appears as soon as
the user types {{sku}} anywhere. Typing a value here re-renders the preview with
it bound, which is the only way to see what a template will actually look like
filled in.

-}
template : Editor -> Html Msg
template editor =
    let
        slots =
            Types.slotsIn editor.label

        declared =
            List.map .name editor.label.params

        undeclared =
            List.filter (\name -> not (List.member name declared)) slots
    in
    fieldset "Template"
        (row "Is a template"
            [ checkbox "Template" editor.label.isTemplate SetTemplate ]
            :: (if List.isEmpty slots then
                    [ p [ class "hint" ]
                        [ text "Write {{name}} in any text, barcode or QR value to add a field." ]
                    ]

                else
                    List.map (slotField editor) slots
                        ++ [ declareButton undeclared ]
               )
        )


slotField : Editor -> String -> Html Msg
slotField editor name =
    row name
        [ input
            [ class "input"
            , value (Maybe.withDefault "" (Dict.get name editor.previewParams))
            , Attr.placeholder "preview value"
            , onInput (SetPreviewParam name)
            ]
            []
        ]


declareButton : List String -> Html Msg
declareButton undeclared =
    if List.isEmpty undeclared then
        p [ class "hint" ] [ text "Values here are for the preview and for printing." ]

    else
        div []
            [ button [ class "button", onClick DeclareSlots ] [ text "Save these as fields" ]
            , p [ class "hint" ]
                [ text ("Not yet saved on the label: " ++ String.join ", " undeclared) ]
            ]



-- GEOMETRY


geometry : Editor -> Object -> Html Msg
geometry editor object =
    let
        dpi =
            editor.label.dpi

        millimetres dots =
            roundTo 1 (Types.dotsToMm dots dpi)
    in
    fieldset "Position and size"
        [ numberRow "X" object.x (\n o -> { o | x = n })
        , numberRow "Y" object.y (\n o -> { o | y = n })
        , numberRow "Width" object.w (\n o -> { o | w = max 1 n })
        , numberRow "Height" object.h (\n o -> { o | h = max 1 n })
        , readOnlyRow "Size in mm"
            (String.fromFloat (millimetres object.w) ++ " × " ++ String.fromFloat (millimetres object.h))
        , readOnlyRow "Rotation" (String.fromInt (Types.rotationToInt object.rotation) ++ "°")
        , checkboxRow "Hidden" object.hidden (\v o -> { o | hidden = v })
        , checkboxRow "Locked" object.locked (\v o -> { o | locked = v })
        ]



-- PER-KIND FIELDS


propsFields : Model -> Object -> Html Msg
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
            fieldset "Image" [ p [ class "hint" ] [ text "Image objects are edited by replacing their data." ] ]

        Barcode data ->
            barcodeFields data

        Qr data ->
            qrFields data


textFields : Model -> TextData -> Html Msg
textFields model data =
    let
        set f =
            UpdateSelected (mapText f)
    in
    fieldset "Text"
        [ row "Content"
            [ textarea
                [ class "input input-multiline"
                , value data.content
                , onInput (\v -> set (\d -> { d | content = v }))
                ]
                []
            ]
        , row "Font"
            [ select [ class "select", onInput (\v -> set (\d -> { d | font = v })) ]
                (Api.withDefault [ "sans" ] model.fonts
                    |> List.map (\family -> option [ value family, Attr.selected (family == data.font) ] [ text family ])
                )
            ]
        , floatRow "Size (pt)" data.sizePt (\n -> set (\d -> { d | sizePt = n }))
        , row "Style"
            [ checkbox "Bold" data.bold (\v -> set (\d -> { d | bold = v }))
            , checkbox "Italic" data.italic (\v -> set (\d -> { d | italic = v }))
            , checkbox "Invert" data.invert (\v -> set (\d -> { d | invert = v }))
            ]
        , row "Align"
            [ select [ class "select", onInput (\v -> set (\d -> { d | align = alignFrom v })) ]
                (List.map (alignOption data.align) [ Types.AlignLeft, Types.AlignCenter, Types.AlignRight ])
            , select [ class "select", onInput (\v -> set (\d -> { d | valign = valignFrom v })) ]
                (List.map (valignOption data.valign) [ Types.VAlignTop, Types.VAlignMiddle, Types.VAlignBottom ])
            ]
        , row "Fitting"
            [ checkbox "Wrap" data.wrap (\v -> set (\d -> { d | wrap = v }))
            , checkbox "Shrink to fit" data.fit (\v -> set (\d -> { d | fit = v }))
            ]
        , p [ class "hint" ]
            [ text "Text that does not fit is clipped rather than silently resized, so the box shows you it is too small." ]
        ]


rectFields : RectData -> Html Msg
rectFields data =
    let
        set f =
            UpdateSelected (mapRect f)
    in
    fieldset "Box"
        [ row "Fill" [ checkbox "Filled" data.fill (\v -> set (\d -> { d | fill = v })) ]
        , intRow "Thickness" data.thickness (\n -> set (\d -> { d | thickness = max 0 n }))
        , intRow "Corner radius" data.radius (\n -> set (\d -> { d | radius = max 0 n }))
        ]


lineFields : LineData -> Html Msg
lineFields data =
    let
        set f =
            UpdateSelected (mapLine f)
    in
    fieldset "Line"
        [ intRow "Thickness" data.thickness (\n -> set (\d -> { d | thickness = max 1 n }))
        , row "Direction"
            [ select
                [ class "select"
                , onInput
                    (\v ->
                        set
                            (\d ->
                                { d
                                    | direction =
                                        if v == "bl-tr" then
                                            Types.BottomLeftToTopRight

                                        else
                                            Types.TopLeftToBottomRight
                                }
                            )
                    )
                ]
                [ option [ value "tl-br", Attr.selected (data.direction == Types.TopLeftToBottomRight) ] [ text "Top left to bottom right" ]
                , option [ value "bl-tr", Attr.selected (data.direction == Types.BottomLeftToTopRight) ] [ text "Bottom left to top right" ]
                ]
            ]
        , p [ class "hint" ]
            [ text "A box no taller than the line is drawn as a straight rule rather than a diagonal." ]
        ]


ellipseFields : EllipseData -> Html Msg
ellipseFields data =
    let
        set f =
            UpdateSelected (mapEllipse f)
    in
    fieldset "Ellipse"
        [ row "Fill" [ checkbox "Filled" data.fill (\v -> set (\d -> { d | fill = v })) ]
        , intRow "Thickness" data.thickness (\n -> set (\d -> { d | thickness = max 1 n }))
        ]


barcodeFields : BarcodeData -> Html Msg
barcodeFields data =
    let
        set f =
            UpdateSelected (mapBarcode f)
    in
    fieldset "Barcode"
        [ row "Symbology"
            [ select [ class "select", onInput (\v -> set (\d -> { d | symbology = symbologyFrom v })) ]
                (List.map (symbologyOption data.symbology) Types.allSymbologies)
            ]
        , row "Data"
            [ input [ class "input", value data.data, onInput (\v -> set (\d -> { d | data = v })) ] [] ]
        , intRow "Module width (dots)" data.moduleDots (\n -> set (\d -> { d | moduleDots = max 1 n }))
        , row "Caption" [ checkbox "Show text" data.showText (\v -> set (\d -> { d | showText = v })) ]
        , p [ class "hint" ]
            [ text "Width is decided by the data and the module size, so the box follows the barcode rather than the other way round." ]
        ]


qrFields : QrData -> Html Msg
qrFields data =
    let
        set f =
            UpdateSelected (mapQr f)
    in
    fieldset "QR code"
        [ row "Data"
            [ textarea
                [ class "input input-multiline"
                , value data.data
                , onInput (\v -> set (\d -> { d | data = v }))
                ]
                []
            ]
        , row "Error correction"
            [ select [ class "select", onInput (\v -> set (\d -> { d | ecc = v })) ]
                (List.map (eccOption data.ecc) [ ( "L", "Low, 7%" ), ( "M", "Medium, 15%" ), ( "Q", "Quartile, 25%" ), ( "H", "High, 30%" ) ])
            ]
        , intRow "Module width (dots)" data.moduleDots (\n -> set (\d -> { d | moduleDots = max 1 n }))
        , p [ class "hint" ]
            [ text "Size follows the payload and the error correction level, so a longer value makes a bigger code." ]
        ]



-- PROPS MAPPING
--
-- Each of these leaves an object untouched when its payload is not the kind
-- being edited. The panel only shows fields for the selected object's own kind,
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


fieldset : String -> List (Html Msg) -> Html Msg
fieldset title fields =
    div [ class "fieldset" ]
        (div [ class "fieldset-title" ] [ text title ] :: fields)


row : String -> List (Html Msg) -> Html Msg
row name controls =
    div [ class "field" ]
        [ label [ class "field-label" ] [ text name ]
        , div [ class "field-control" ] controls
        ]


readOnlyRow : String -> String -> Html Msg
readOnlyRow name content =
    row name [ span [ class "field-readonly" ] [ text content ] ]


numberRow : String -> Int -> (Int -> Object -> Object) -> Html Msg
numberRow name current apply =
    row name
        [ input
            [ class "input"
            , type_ "number"
            , value (String.fromInt current)
            , onInput (\v -> UpdateSelected (\o -> apply (Maybe.withDefault current (String.toInt v)) o))
            ]
            []
        ]


intRow : String -> Int -> (Int -> Msg) -> Html Msg
intRow name current toMsg =
    row name
        [ input
            [ class "input"
            , type_ "number"
            , value (String.fromInt current)
            , onInput (\v -> toMsg (Maybe.withDefault current (String.toInt v)))
            ]
            []
        ]


floatRow : String -> Float -> (Float -> Msg) -> Html Msg
floatRow name current toMsg =
    row name
        [ input
            [ class "input"
            , type_ "number"
            , step "0.5"
            , value (String.fromFloat current)
            , onInput (\v -> toMsg (Maybe.withDefault current (String.toFloat v)))
            ]
            []
        ]


checkboxRow : String -> Bool -> (Bool -> Object -> Object) -> Html Msg
checkboxRow name current apply =
    row name [ checkbox name current (\v -> UpdateSelected (apply v)) ]


checkbox : String -> Bool -> (Bool -> Msg) -> Html Msg
checkbox name current toMsg =
    label [ class "checkbox" ]
        [ input [ type_ "checkbox", checked current, onCheck toMsg ] []
        , span [] [ text name ]
        ]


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
