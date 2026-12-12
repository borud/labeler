module View.Components.Icons exposing
    ( alignBottom
    , alignCentre
    , alignEnd
    , alignMiddle
    , alignStart
    , alignTop
    , barcode
    , box
    , delete
    , duplicate
    , ellipse
    , eye
    , eyeOff
    , image
    , invert
    , line
    , lower
    , plus
    , print
    , qr
    , raise
    , rotate
    , rotateView
    , save
    , text
    , textCentre
    , textLeft
    , textRight
    )

{-| Toolbar icons, drawn inline.

They are SVG in the source rather than an icon font or a sprite sheet because
the whole application is one binary with no external requests, and because an
icon that describes a label object is better drawn to match the object than
borrowed from a general purpose set.

Every icon is on a 24 by 24 grid and strokes with `currentColor`, so it takes
the colour and the disabled state of the button around it without any extra
rules.

-}

import Svg exposing (Svg)
import Svg.Attributes as A


icon : List (Svg msg) -> Svg msg
icon children =
    Svg.svg
        [ A.class "icon"
        , A.viewBox "0 0 24 24"
        , A.width "22"
        , A.height "22"
        , A.fill "none"
        , A.stroke "currentColor"
        , A.strokeWidth "1.6"
        , A.strokeLinecap "round"
        , A.strokeLinejoin "round"
        ]
        children


{-| A capital A over a baseline: the shape of a text tool everywhere.
-}
text : Svg msg
text =
    icon
        [ Svg.path [ A.d "M6 16 11 5l5 11" ] []
        , Svg.path [ A.d "M7.6 12.5h6.8" ] []
        , Svg.path [ A.d "M4 20h16" ] []
        ]


{-| Lines of a paragraph, ragged on one side or both: text alignment, as every
word processor draws it.
-}
textLeft : Svg msg
textLeft =
    paragraph [ ( 5, 19 ), ( 5, 14 ), ( 5, 19 ), ( 5, 12 ) ]


textCentre : Svg msg
textCentre =
    paragraph [ ( 5, 19 ), ( 7.5, 16.5 ), ( 5, 19 ), ( 8.5, 15.5 ) ]


textRight : Svg msg
textRight =
    paragraph [ ( 5, 19 ), ( 10, 19 ), ( 5, 19 ), ( 12, 19 ) ]


paragraph : List ( Float, Float ) -> Svg msg
paragraph spans =
    icon
        (List.indexedMap
            (\i ( x1, x2 ) ->
                Svg.path
                    [ A.d
                        ("M"
                            ++ String.fromFloat x1
                            ++ " "
                            ++ String.fromInt (6 + i * 4)
                            ++ "H"
                            ++ String.fromFloat x2
                        )
                    ]
                    []
            )
            spans
        )


{-| Half a disc filled: light for dark, as a display setting draws it.
-}
invert : Svg msg
invert =
    icon
        [ Svg.circle [ A.cx "12", A.cy "12", A.r "7.5" ] []
        , Svg.path [ A.d "M12 4.5a7.5 7.5 0 0 1 0 15z", A.fill "currentColor" ] []
        ]


plus : Svg msg
plus =
    icon
        [ Svg.path [ A.d "M12 5v14" ] []
        , Svg.path [ A.d "M5 12h14" ] []
        ]


box : Svg msg
box =
    icon [ Svg.rect [ A.x "4", A.y "6", A.width "16", A.height "12", A.rx "1.5" ] [] ]


line : Svg msg
line =
    icon
        [ Svg.path [ A.d "M5 18 19 6" ] []
        , Svg.circle [ A.cx "5", A.cy "18", A.r "1.6" ] []
        , Svg.circle [ A.cx "19", A.cy "6", A.r "1.6" ] []
        ]


ellipse : Svg msg
ellipse =
    icon [ Svg.ellipse [ A.cx "12", A.cy "12", A.rx "8", A.ry "6" ] [] ]


{-| Bars of uneven width, which is what makes it read as a barcode rather than
as a hatch pattern.
-}
barcode : Svg msg
barcode =
    icon
        (List.map
            (\( x, w ) ->
                Svg.rect
                    [ A.x (String.fromFloat x)
                    , A.y "5"
                    , A.width (String.fromFloat w)
                    , A.height "14"
                    , A.fill "currentColor"
                    , A.stroke "none"
                    ]
                    []
            )
            [ ( 4, 1.4 ), ( 6.6, 0.8 ), ( 8.8, 2 ), ( 12, 0.8 ), ( 14.2, 1.4 ), ( 16.8, 0.8 ), ( 18.6, 1.4 ) ]
        )


{-| Three finder squares and some data, the shape a QR code is recognised by.
-}
qr : Svg msg
qr =
    let
        finder x y =
            Svg.rect [ A.x x, A.y y, A.width "6", A.height "6", A.rx "1" ] []

        pip x y =
            Svg.rect
                [ A.x x, A.y y, A.width "2", A.height "2", A.fill "currentColor", A.stroke "none" ]
                []
    in
    icon
        [ finder "4" "4"
        , finder "14" "4"
        , finder "4" "14"
        , pip "6" "6"
        , pip "16" "6"
        , pip "6" "16"
        , pip "14" "14"
        , pip "18" "18"
        , pip "14" "18"
        ]


{-| An arrow curving back on itself over a square: turn this thing.
-}
rotate : Svg msg
rotate =
    icon
        [ Svg.path [ A.d "M20 12a8 8 0 1 1-2.6-5.9" ] []
        , Svg.path [ A.d "M20 4v4.5h-4.5" ] []
        ]


{-| A page turning: the view rotation, distinct from rotating an object.
-}
rotateView : Svg msg
rotateView =
    icon
        [ Svg.rect [ A.x "4", A.y "7", A.width "9", A.height "13", A.rx "1" ] []
        , Svg.path [ A.d "M14 5h4a2 2 0 0 1 2 2v4" ] []
        , Svg.path [ A.d "M20 8.5 17.5 11 20 13.5" ] []
        ]


raise : Svg msg
raise =
    icon
        [ Svg.path [ A.d "M12 19V6" ] []
        , Svg.path [ A.d "M6.5 11.5 12 6l5.5 5.5" ] []
        ]


lower : Svg msg
lower =
    icon
        [ Svg.path [ A.d "M12 5v13" ] []
        , Svg.path [ A.d "M6.5 12.5 12 18l5.5-5.5" ] []
        ]


delete : Svg msg
delete =
    icon
        [ Svg.path [ A.d "M5 7h14" ] []
        , Svg.path [ A.d "M9.5 7V5h5v2" ] []
        , Svg.path [ A.d "M7 7l1 12h8l1-12" ] []
        ]


save : Svg msg
save =
    icon
        [ Svg.path [ A.d "M5 5h11l3 3v11H5z" ] []
        , Svg.path [ A.d "M9 5v5h6V5" ] []
        , Svg.rect [ A.x "8", A.y "13", A.width "8", A.height "6" ] []
        ]


print : Svg msg
print =
    icon
        [ Svg.path [ A.d "M7 9V4h10v5" ] []
        , Svg.path [ A.d "M5 9h14v7h-3" ] []
        , Svg.path [ A.d "M8 16H5" ] []
        , Svg.rect [ A.x "8", A.y "14", A.width "8", A.height "6" ] []
        ]


{-| A framed picture: the shape an image placeholder takes everywhere.
-}
image : Svg msg
image =
    icon
        [ Svg.rect [ A.x "3.5", A.y "5", A.width "17", A.height "14", A.rx "1.5" ] []
        , Svg.circle [ A.cx "9", A.cy "10", A.r "1.6" ] []
        , Svg.path [ A.d "M4 17l4.5-4.5 3.5 3.5 3-2.5L20 17" ] []
        ]


{-| Shown, and not shown. The struck-through eye is the only widely understood
way to say an object is still there but not drawn.
-}
eye : Svg msg
eye =
    icon
        [ Svg.path [ A.d "M2.5 12S6 6.5 12 6.5 21.5 12 21.5 12 18 17.5 12 17.5 2.5 12 2.5 12z" ] []
        , Svg.circle [ A.cx "12", A.cy "12", A.r "2.6" ] []
        ]


eyeOff : Svg msg
eyeOff =
    icon
        [ Svg.path [ A.d "M2.5 12S6 6.5 12 6.5c1.7 0 3.2.4 4.5 1M21.5 12s-3.5 5.5-9.5 5.5c-1.7 0-3.2-.4-4.5-1" ] []
        , Svg.path [ A.d "M4 4l16 16" ] []
        ]


duplicate : Svg msg
duplicate =
    icon
        [ Svg.rect [ A.x "8.5", A.y "8.5", A.width "11", A.height "11", A.rx "1.5" ] []
        , Svg.path [ A.d "M15.5 5.5H6A1.5 1.5 0 0 0 4.5 7v9.5" ] []
        ]


{-| Alignment against the label. Each icon is a bar on the edge it aligns to and
two blocks pushed against it, so the direction is readable without the tooltip.
-}
alignStart : Svg msg
alignStart =
    alignIcon [ Svg.path [ A.d "M4 4v16" ] [], bar 7 6 11, bar 7 13 7 ]


alignCentre : Svg msg
alignCentre =
    alignIcon [ Svg.path [ A.d "M12 4v16" ] [], bar 6.5 6 11, bar 8.5 13 7 ]


alignEnd : Svg msg
alignEnd =
    alignIcon [ Svg.path [ A.d "M20 4v16" ] [], bar 6 6 11, bar 10 13 7 ]


alignTop : Svg msg
alignTop =
    alignIcon [ Svg.path [ A.d "M4 4h16" ] [], column 6 7 11, column 13 7 7 ]


alignMiddle : Svg msg
alignMiddle =
    alignIcon [ Svg.path [ A.d "M4 12h16" ] [], column 6 6.5 11, column 13 8.5 7 ]


alignBottom : Svg msg
alignBottom =
    alignIcon [ Svg.path [ A.d "M4 20h16" ] [], column 6 6 11, column 13 10 7 ]


alignIcon : List (Svg msg) -> Svg msg
alignIcon =
    icon


bar : Float -> Float -> Float -> Svg msg
bar y x width =
    Svg.rect
        [ A.x (String.fromFloat x)
        , A.y (String.fromFloat y)
        , A.width (String.fromFloat width)
        , A.height "4.5"
        , A.rx "1"
        , A.fill "currentColor"
        , A.stroke "none"
        ]
        []


column : Float -> Float -> Float -> Svg msg
column x y height =
    Svg.rect
        [ A.x (String.fromFloat x)
        , A.y (String.fromFloat y)
        , A.width "4.5"
        , A.height (String.fromFloat height)
        , A.rx "1"
        , A.fill "currentColor"
        , A.stroke "none"
        ]
        []
