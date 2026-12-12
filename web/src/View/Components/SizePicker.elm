module View.Components.SizePicker exposing (Mode(..), customForm, view)

{-| Label sizes as tiles, each drawn to scale.

Stock is recognised by its shape before its numbers: 30 × 20 and 100 × 150 are
not two rows in a list to anyone holding the rolls, they are a stamp and a
shipping label. So every size is drawn as an outline, all against the same
scale, and the numbers sit underneath.

The same tiles are used to start a label and to manage the sizes in settings,
so the sizes look the same everywhere they are met. Defining a new one is the
last tile in both places rather than a form somewhere else.

-}

import Api
import Html exposing (Html, button, div, input, label, option, select, span, text)
import Html.Attributes as Attr exposing (class, classList, id, placeholder, type_, value)
import Html.Events exposing (onClick, onDoubleClick, onFocus, onInput, preventDefaultOn)
import Json.Decode as D
import Model exposing (Model, StockDraft)
import Svg
import Svg.Attributes as SA
import Types exposing (Media, MediaKind(..))
import Update exposing (Msg(..))
import View.Components.Icons as Icons


{-| Choosing picks one size to make a label on. Managing is the settings page,
where sizes are added and removed but nothing is being made.
-}
type Mode
    = Choosing String
    | Managing


view : Model -> Mode -> Maybe StockDraft -> Html Msg
view model mode draft =
    let
        stock =
            Types.bySize (Api.withDefault [] model.media)

        extent =
            List.concatMap (\m -> [ m.widthMm, m.heightMm ]) stock
                ++ (draft |> Maybe.andThen draftSize |> Maybe.map (\( w, h ) -> [ w, h ]) |> Maybe.withDefault [])
                |> List.maximum
                |> Maybe.withDefault 1

        loaded =
            Api.withDefault [] model.printers |> List.map .mediaId

        -- While a size is being defined it is the one being chosen, and a
        -- second highlighted tile would leave two answers on screen.
        shown =
            case ( mode, draft ) of
                ( Choosing _, Just _ ) ->
                    Choosing ""

                _ ->
                    mode
    in
    div [ class "size-picker" ]
        [ div [ class "size-grid", Attr.attribute "aria-label" "Label sizes" ]
            (List.map (tile shown extent loaded) stock ++ [ customTile mode extent draft ])
        , case draft of
            Just d ->
                customForm mode d

            Nothing ->
                text ""
        ]


tile : Mode -> Float -> List String -> Media -> Html Msg
tile mode extent loaded media =
    let
        body =
            [ shape extent media.widthMm media.heightMm
            , div [ class "size-tile-dims" ] [ text (dimensions media.widthMm media.heightMm) ]
            , div [ class "size-tile-meta" ] [ text (meta loaded media) ]
            ]
    in
    case mode of
        Choosing selected ->
            button
                [ type_ "button"
                , id (Update.sizeTileId media.id)
                , classList [ ( "size-tile", True ), ( "is-selected", media.id == selected ) ]
                , Attr.attribute "aria-pressed" (boolAttr (media.id == selected))
                , Attr.title (media.name ++ ", " ++ kindLabel media.kind)
                , onClick (SelectSize media.id)
                , onFocus (SelectSize media.id)
                , onDoubleClick (ChooseSize media.id)
                , onEnter (ChooseSize media.id)
                ]
                body

        Managing ->
            div [ class "size-tile", Attr.title (media.name ++ ", " ++ kindLabel media.kind) ]
                (button
                    [ type_ "button"
                    , class "size-tile-remove"
                    , onClick (RemoveMedia media.id)
                    , Attr.attribute "aria-label" ("Remove " ++ media.name)
                    , Attr.title ("Remove " ++ media.name)
                    ]
                    [ text "×" ]
                    :: body
                )


{-| The tile that defines a new size.

Once dimensions have been typed it draws them, on the same scale as the rest,
so the new size can be compared with the ones beside it before it is added.

-}
customTile : Mode -> Float -> Maybe StockDraft -> Html Msg
customTile mode extent draft =
    let
        caption =
            case mode of
                Choosing _ ->
                    "Custom size"

                Managing ->
                    "Add size"
    in
    button
        [ type_ "button"
        , classList [ ( "size-tile", True ), ( "size-tile-custom", True ), ( "is-selected", draft /= Nothing ) ]
        , Attr.attribute "aria-expanded" (boolAttr (draft /= Nothing))
        , onClick OpenCustomSize
        ]
        (case draft |> Maybe.andThen draftSize of
            Just ( w, h ) ->
                [ shape extent w h
                , div [ class "size-tile-dims" ] [ text (dimensions w h) ]
                , div [ class "size-tile-meta" ] [ text caption ]
                ]

            Nothing ->
                [ div [ class "size-tile-shape" ] [ Icons.plus ]
                , div [ class "size-tile-dims" ] [ text caption ]
                , div [ class "size-tile-meta" ] [ text "" ]
                ]
        )


{-| The outline of a label, to a scale shared by every tile in the picker.
-}
shape : Float -> Float -> Float -> Html Msg
shape extent width height =
    let
        scaled v =
            max 6 (v / extent * 100)

        w =
            scaled width

        h =
            scaled height
    in
    div [ class "size-tile-shape" ]
        [ Svg.svg [ SA.viewBox "-2 -2 104 104", SA.class "size-outline" ]
            [ Svg.rect
                [ SA.x (String.fromFloat ((100 - w) / 2))
                , SA.y (String.fromFloat ((100 - h) / 2))
                , SA.width (String.fromFloat w)
                , SA.height (String.fromFloat h)
                , SA.rx "3"
                ]
                []
            ]
        ]


{-| Defining a size.

Width and height first, because they are the size; the rest has defaults that
are right for most die-cut stock. The name is optional and falls back to the
dimensions, which is what most stock is called anyway.

Enter adds the size rather than submitting whatever form the picker sits in:
the one thing someone typing a height wants next is for that size to exist.

-}
customForm : Mode -> StockDraft -> Html Msg
customForm mode draft =
    div [ class "size-custom" ]
        [ div [ class "size-custom-fields" ]
            [ field "Width (mm)"
                [ input
                    [ class "input input-number"
                    , id Update.stockWidthId
                    , type_ "number"
                    , Attr.min "1"
                    , Attr.step "any"
                    , value draft.width
                    , onInput (\v -> SetStockDraft (\d -> { d | width = v }))
                    , onEnter SubmitStock
                    ]
                    []
                ]
            , field "Height (mm)"
                [ input
                    [ class "input input-number"
                    , type_ "number"
                    , Attr.min "1"
                    , Attr.step "any"
                    , value draft.height
                    , onInput (\v -> SetStockDraft (\d -> { d | height = v }))
                    , onEnter SubmitStock
                    ]
                    []
                ]
            , field "Detection"
                [ select
                    [ class "select"
                    , onInput (\v -> SetStockDraft (\d -> { d | kind = kindFrom v }))
                    ]
                    (List.map (kindOption draft.kind) [ MediaGap, MediaBLine, MediaContinuous ])
                ]
            , case draft.kind of
                MediaContinuous ->
                    text ""

                kind ->
                    field
                        (if kind == MediaBLine then
                            "Mark (mm)"

                         else
                            "Gap (mm)"
                        )
                        [ input
                            [ class "input input-number"
                            , type_ "number"
                            , Attr.min "0"
                            , Attr.step "any"
                            , value draft.gap
                            , onInput (\v -> SetStockDraft (\d -> { d | gap = v }))
                            , onEnter SubmitStock
                            ]
                            []
                        ]
            , field "Name (optional)"
                [ input
                    [ class "input"
                    , value draft.name
                    , placeholder (draftSize draft |> Maybe.map (\( w, h ) -> Types.sizeName w h) |> Maybe.withDefault "e.g. 80x60mm")
                    , onInput (\v -> SetStockDraft (\d -> { d | name = v }))
                    , onEnter SubmitStock
                    ]
                    []
                ]
            ]
        , div [ class "size-custom-actions" ]
            [ button [ type_ "button", class "link-button", onClick CancelCustomSize ] [ text "Cancel" ]
            , button
                [ type_ "button"
                , classList [ ( "button", True ), ( "button-primary", mode == Managing ) ]
                , Attr.disabled (draftSize draft == Nothing)
                , onClick SubmitStock
                ]
                [ text "Add size" ]
            ]
        ]


field : String -> List (Html Msg) -> Html Msg
field name controls =
    div [ class "inline-field" ]
        (label [ class "field-label" ] [ text name ] :: controls)


{-| The dimensions typed so far, once they are both usable.
-}
draftSize : StockDraft -> Maybe ( Float, Float )
draftSize draft =
    case ( String.toFloat (String.trim draft.width), String.toFloat (String.trim draft.height) ) of
        ( Just w, Just h ) ->
            if w > 0 && h > 0 then
                Just ( w, h )

            else
                Nothing

        _ ->
            Nothing


dimensions : Float -> Float -> String
dimensions width height =
    String.fromFloat width ++ " × " ++ String.fromFloat height ++ " mm"


{-| The name, when it says something the dimensions did not, and whether a
printer has it loaded.
-}
meta : List String -> Media -> String
meta loaded media =
    let
        named =
            if String.replace " " "" (String.toLower media.name) == Types.sizeName media.widthMm media.heightMm then
                detection media

            else
                media.name
    in
    if List.member media.id loaded then
        named ++ " · loaded"

    else
        named


detection : Media -> String
detection media =
    case media.kind of
        MediaGap ->
            String.fromFloat media.gapMm ++ " mm gap"

        MediaBLine ->
            "black mark"

        MediaContinuous ->
            "continuous"


onEnter : Msg -> Html.Attribute Msg
onEnter msg =
    preventDefaultOn "keydown"
        (D.field "key" D.string
            |> D.andThen
                (\key ->
                    if key == "Enter" then
                        D.succeed ( msg, True )

                    else
                        D.fail "not enter"
                )
        )


boolAttr : Bool -> String
boolAttr b =
    if b then
        "true"

    else
        "false"


kindLabel : MediaKind -> String
kindLabel kind =
    case kind of
        MediaGap ->
            "Gap"

        MediaBLine ->
            "Black mark"

        MediaContinuous ->
            "Continuous"


kindFrom : String -> MediaKind
kindFrom s =
    case s of
        "bline" ->
            MediaBLine

        "continuous" ->
            MediaContinuous

        _ ->
            MediaGap


kindOption : MediaKind -> MediaKind -> Html Msg
kindOption current kind =
    option
        [ value (kindValue kind), Attr.selected (kind == current) ]
        [ text (kindLabel kind) ]


kindValue : MediaKind -> String
kindValue kind =
    case kind of
        MediaGap ->
            "gap"

        MediaBLine ->
            "bline"

        MediaContinuous ->
            "continuous"
