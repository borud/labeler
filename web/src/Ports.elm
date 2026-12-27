port module Ports exposing (Flags, decodeFlags, saveQuickSettings)

{-| What the page tells the application on start, and what it keeps for it.

The quick print choices are remembered per phone, so they live in the
browser's localStorage. They are read once, as a flag, and written back through
a port whenever they change.

-}

import Json.Decode as D
import Json.Encode as E
import Model exposing (QuickSettings)
import Types


port storeQuickSettings : E.Value -> Cmd msg


type alias Flags =
    { width : Int
    , quickSettings : QuickSettings
    }


{-| Read the flags, falling back field by field.

Nothing in them is worth refusing to start over: a missing width only means no
redirect, and stored settings from an older version only mean the defaults.

-}
decodeFlags : D.Value -> Flags
decodeFlags value =
    { width =
        D.decodeValue (D.field "width" D.int) value
            |> Result.withDefault 0
    , quickSettings =
        D.decodeValue (D.field "quick" decodeQuickSettings) value
            |> Result.withDefault Model.defaultQuickSettings
    }


decodeQuickSettings : D.Decoder QuickSettings
decodeQuickSettings =
    let
        defaults =
            Model.defaultQuickSettings

        field name decoder fallback =
            D.oneOf [ D.field name decoder, D.succeed fallback ]
    in
    D.map5 QuickSettings
        (field "printerId" D.string defaults.printerId)
        (field "font" D.string defaults.font)
        (field "bold" D.bool defaults.bold)
        (field "margin" (D.map Types.marginFromString D.string) defaults.margin)
        (field "wrap" D.bool defaults.wrap)


saveQuickSettings : QuickSettings -> Cmd msg
saveQuickSettings settings =
    storeQuickSettings
        (E.object
            [ ( "printerId", E.string settings.printerId )
            , ( "font", E.string settings.font )
            , ( "bold", E.bool settings.bold )
            , ( "margin", E.string (Types.marginToString settings.margin) )
            , ( "wrap", E.bool settings.wrap )
            ]
        )
