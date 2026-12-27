module Update exposing (Align(..), Msg(..), acceptQuickPreview, afterQuickPrint, alignSelected, quickTextId, canvasViewportId, init, printerFor, sizeTileId, stockWidthId, update, subscriptions)

{-| State transitions.
-}

import Api exposing (RemoteData(..))
import Browser
import Browser.Dom as Dom
import Browser.Events
import Browser.Navigation as Nav
import Dict
import File exposing (File)
import File.Select as Select
import Http
import Json.Decode as D
import Model exposing (DragMode(..), Editor, Model, NoticeKind(..), Page(..))
import Ports
import Process
import Route
import Task
import Types exposing (Label, Media, Object, ObjectId, Printer, Props(..))
import Url exposing (Url)


{-| Where an object is put when it is aligned against the label.
-}
type Align
    = AlignStart
    | AlignCentre
    | AlignEnd
    | AlignTop
    | AlignMiddle
    | AlignBottom


type Msg
    = NoOp
    | LinkClicked Browser.UrlRequest
    | UrlChanged Url
    | GotLabels (Result Http.Error (List Label))
    | GotMedia (Result Http.Error (List Media))
    | GotPrinters (Result Http.Error (List Printer))
    | GotFonts (Result Http.Error (List Api.FontName))
      -- browsing
    | OpenLabel String
    | GotLabel (Result Http.Error Label)
    | OpenPrint String
    | GotLabelForPrint (Result Http.Error Label)
    | SetPrintValue String String
    | SetPrintDestination String
    | SetPrintCopies String
    | RunRendered (Result Http.Error Api.Preview)
    | RunPrint
    | CloseEditor
    | OpenNewLabel
    | CloseNewLabel
    | SetNewLabelName String
    | SelectSize String
    | ChooseSize String
    | ConfirmNewLabel
    | DeleteLabel String
    | LabelDeleted (Result Http.Error ())
      -- editing
    | Save
    | Saved (Result Http.Error Label)
    | AddObject Props
    | ChooseImage
    | GotImageFile File
    | GotPreparedImage (Result Http.Error String)
    | DeleteSelected
    | RotateSelected
    | SelectObject (Maybe ObjectId)
    | RaiseSelected
    | LowerSelected
    | SetScale Int
    | ZoomBy Int
    | ZoomFit
    | GotCanvasBox (Result Dom.Error Dom.Element)
    | GotCanvasBoxOnOpen (Result Dom.Error Dom.Element)
    | RotateView
    | ToggleSnap
    | SetGrid String
    | NudgeSelected Int Int
    | DuplicateSelected
    | AlignSelected Align
    | ToggleHidden ObjectId
    | SetLabelName String
    | UpdateSelected (Object -> Object)
      -- pointer
    | PointerDown Int Int
    | PointerMove Int Int Bool
    | PointerUp
    | PointerLeave
    | EditTextAt Int Int
    | SetEditingText String
    | StopEditing
      -- layer reordering
    | LayerDragStart ObjectId
    | LayerDragOver ObjectId
    | LayerDragEnd
    | LayerDrop
    | Rendered (Result Http.Error Api.Preview)
    | FrameLoaded String
      -- templates
    | SetTemplate Bool
    | UpdateField String (Types.ParamDef -> Types.ParamDef)
    | DeleteObject ObjectId
      -- settings
    | OpenCustomSize
    | CancelCustomSize
    | SetStockDraft (Model.StockDraft -> Model.StockDraft)
    | SubmitStock
    | MediaCreated (Result Http.Error Media)
    | RemoveMedia String
    | SetPrinter Printer
    | PrinterSaved (Result Http.Error Printer)
    | PrinterAdded (Result Http.Error Printer)
    | RemovePrinter String
    | SettingsChanged (Result Http.Error ())
      -- printing
    | SelectDestination String
    | GotDevices (Result Http.Error (List Api.Device))
    | ScanPrinters
    | SetCopies String
    | Print
    | Printed (Result Http.Error ())
    | DismissNotice
    | ExpireNotice Model.Notice
      -- quick print
    | QuickSetText String
    | QuickClear
    | QuickSetFont String
    | QuickToggleBold
    | QuickToggleWrap
    | QuickRotate
    | QuickCycleMargin
    | QuickPickPrinter String
    | QuickOpenSheet Model.QuickSheet
    | QuickCloseSheet
    | QuickSetStock String
    | QuickDebounced Int
    | QuickPreviewed Int (Result Http.Error Api.QuickPreview)
    | QuickPrint
    | QuickPrinted (Result Http.Error ())


init : D.Value -> Url -> Nav.Key -> ( Model, Cmd Msg )
init flags url key =
    let
        start =
            Ports.decodeFlags flags

        model =
            { key = key
            , labels = Loading
            , media = Loading
            , printers = Loading
            , devices = NotAsked
            , fonts = Loading
            , page = Browsing Nothing
            , notice = Nothing
            , quickSettings = start.quickSettings
            }

        -- A phone opening the library is sent to quick print, once, on
        -- arrival. Replacing rather than pushing keeps back from returning to
        -- a page that would only redirect again.
        ( routed, routeCmd ) =
            case Route.redirectOnStart start.width url of
                Just target ->
                    goTo target model
                        |> withCmd (Nav.replaceUrl key (Route.toPath target))

                Nothing ->
                    goTo (Route.fromUrl url) model
    in
    ( routed
    , Cmd.batch
        [ routeCmd
        , Api.listLabels GotLabels
        , Api.listMedia GotMedia
        , Api.listPrinters GotPrinters
        , Api.listFonts GotFonts
        ]
    )


{-| Enter a route.

An editor already showing the requested label is left alone, so returning to a
URL the user is already on does not discard unsaved work.

-}
goTo : Route.Route -> Model -> ( Model, Cmd Msg )
goTo route model =
    case route of
        Route.Browse ->
            ( { model | page = Browsing Nothing }, Api.listLabels GotLabels )

        Route.Settings ->
            ( { model | page = Settings Model.emptyForms, devices = Loading }
            , Cmd.batch
                [ Api.listMedia GotMedia
                , Api.listPrinters GotPrinters

                -- Look for attached printers on the way in, so the add form can
                -- offer what is plugged in rather than asking someone to write
                -- out a transport URL from memory.
                , Api.discoverPrinters GotDevices
                ]
            )

        Route.Quick ->
            case model.page of
                QuickPrinting _ ->
                    ( model, Cmd.none )

                _ ->
                    previewQuickNow { model | page = QuickPrinting (Model.newQuick model.quickSettings), devices = Loading }
                        |> withCmd
                            (Cmd.batch
                                [ Api.listPrinters GotPrinters
                                , Api.listMedia GotMedia
                                , Api.discoverPrinters GotDevices
                                ]
                            )

        Route.Print id ->
            ( { model | devices = Loading }
            , Cmd.batch
                [ Api.getLabel id GotLabelForPrint
                , Api.listPrinters GotPrinters
                , Api.listMedia GotMedia
                , Api.discoverPrinters GotDevices
                ]
            )

        Route.Editor id ->
            case model.page of
                Editing editor ->
                    if editor.label.id == id then
                        ( model, Cmd.none )

                    else
                        ( model, Api.getLabel id GotLabel )

                _ ->
                    ( model, Api.getLabel id GotLabel )

        -- A new label exists only in the editor until it is saved, so there is
        -- nothing to load. Arriving here any other way — a reload, a bookmark —
        -- finds no label, and the library is where to start one.
        Route.NewLabel ->
            case model.page of
                Editing editor ->
                    if editor.label.id == "" then
                        ( model, Cmd.none )

                    else
                        ( model, Nav.replaceUrl model.key (Route.toPath Route.Browse) )

                _ ->
                    ( model, Nav.replaceUrl model.key (Route.toPath Route.Browse) )


{-| State transitions, and the one thing every transition shares: a notice
that has just appeared is scheduled to leave.
-}
update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    let
        ( next, cmd ) =
            transition msg model
    in
    case next.notice of
        Just notice ->
            if next.notice /= model.notice && notice.kind == Info then
                ( next, Cmd.batch [ cmd, expire notice ] )

            else
                ( next, cmd )

        Nothing ->
            ( next, cmd )


{-| How long a notice that needs no answer stays up.

Long enough to read one line. A problem is not timed: it says something went
wrong, and disappearing before it is read would make it not have been said.

-}
expire : Model.Notice -> Cmd Msg
expire notice =
    Process.sleep 4000 |> Task.perform (\_ -> ExpireNotice notice)


transition : Msg -> Model -> ( Model, Cmd Msg )
transition msg model =
    case msg of
        NoOp ->
            ( model, Cmd.none )

        LinkClicked (Browser.Internal url) ->
            ( model, Nav.pushUrl model.key (Url.toString url) )

        LinkClicked (Browser.External href) ->
            ( model, Nav.load href )

        UrlChanged url ->
            goTo (Route.fromUrl url) model

        GotLabels result ->
            ( { model | labels = Api.fromResult result }, Cmd.none )

        GotMedia result ->
            ( { model | media = Api.fromResult result }, Cmd.none )

        GotPrinters result ->
            printersArrived { model | printers = Api.fromResult result } model

        GotFonts result ->
            ( { model | fonts = Api.fromResult result }, Cmd.none )

        OpenLabel id ->
            ( model, Nav.pushUrl model.key (Route.toPath (Route.Editor id)) )

        GotLabel (Ok label) ->
            requestRender { model | page = Editing (Model.newEditor label), devices = Loading }
                |> withCmd (Api.discoverPrinters GotDevices)
                |> withCmd measureOnOpen

        OpenPrint id ->
            ( model, Nav.pushUrl model.key (Route.toPath (Route.Print id)) )

        GotLabelForPrint (Ok label) ->
            renderRun { model | page = Printing (Model.newRun label) }

        GotLabelForPrint (Err err) ->
            ( problem model ("Could not open the label: " ++ Api.errorToString err), Cmd.none )

        SetPrintValue name value ->
            renderRun (Model.mapRun (\run -> { run | values = Dict.insert name value run.values }) model)

        RunRendered result ->
            let
                settled =
                    Model.mapRun
                        (\run -> { run | preview = Api.fromResult result, rendering = False })
                        model
            in
            if Model.runOf settled |> Maybe.map .renderPending |> Maybe.withDefault False then
                renderRun settled

            else
                ( settled, Cmd.none )

        SetPrintDestination key ->
            ( Model.mapRun (\run -> { run | destination = destinationFromKey key }) model, Cmd.none )

        SetPrintCopies copies ->
            ( Model.mapRun (\run -> { run | copies = copies }) model, Cmd.none )

        RunPrint ->
            case Model.runOf model of
                Just run ->
                    case printerFor model run.label run.destination |> Maybe.map (\p -> Api.Configured p.id) of
                        Just destination ->
                            ( Model.mapRun (\r -> { r | printing = True }) model
                            , Api.printLabel run.label.id
                                destination
                                (max 1 (Maybe.withDefault 1 (String.toInt run.copies)))
                                run.values
                                Printed
                            )

                        Nothing ->
                            ( problem model "No printer is set up. Name one in Settings.", Cmd.none )

                Nothing ->
                    ( model, Cmd.none )

        GotLabel (Err err) ->
            ( problem model ("Could not open the label: " ++ Api.errorToString err), Cmd.none )

        CloseEditor ->
            ( model, Nav.pushUrl model.key (Route.toPath Route.Browse) )

        OpenNewLabel ->
            let
                stock =
                    Api.withDefault [] model.media

                mediaId =
                    startingSize model stock
            in
            ( { model
                | page =
                    Browsing
                        (Just
                            { name = ""
                            , mediaId = mediaId

                            -- With nothing to pick from, defining a size is
                            -- the only thing the dialog can be for.
                            , custom =
                                if List.isEmpty stock then
                                    Just Model.emptyStockDraft

                                else
                                    Nothing
                            }
                        )
              }
            , if List.isEmpty stock then
                focus stockWidthId

              else
                focus (sizeTileId mediaId)
            )

        CloseNewLabel ->
            ( { model | page = Browsing Nothing }, Cmd.none )

        SetNewLabelName name ->
            ( Model.mapNewLabel (\d -> { d | name = name }) model, Cmd.none )

        SelectSize id ->
            -- Picking a size is picking it over the one being defined.
            ( Model.mapNewLabel (\d -> { d | mediaId = id, custom = Nothing }) model, Cmd.none )

        ChooseSize id ->
            update ConfirmNewLabel (Model.mapNewLabel (\d -> { d | mediaId = id }) model)

        ConfirmNewLabel ->
            -- The label is made here and opened unsaved. Nothing reaches the
            -- database until it is saved: starting a label and walking away
            -- should leave the library as it was, not with an empty Untitled
            -- in it.
            case ( Model.newLabelOf model, chosenMedia model ) of
                ( Just dialog, Just media ) ->
                    let
                        label =
                            blankLabel media |> withName (nameOr "Untitled" dialog.name)

                        editor =
                            Model.newEditor label
                    in
                    -- The same as opening a label: the print panel needs to
                    -- know what is plugged in, and a new label is no different.
                    requestRender { model | page = Editing { editor | dirty = True }, devices = Loading }
                        |> withCmd (Nav.pushUrl model.key (Route.toPath Route.NewLabel))
                        |> withCmd (Api.discoverPrinters GotDevices)
                        |> withCmd measureOnOpen

                _ ->
                    ( model, Cmd.none )

        DeleteLabel id ->
            ( model, Api.deleteLabel id LabelDeleted )

        LabelDeleted (Ok ()) ->
            ( model, Api.listLabels GotLabels )

        LabelDeleted (Err err) ->
            ( problem model ("Could not delete the label: " ++ Api.errorToString err), Cmd.none )

        Save ->
            case Model.editorOf model of
                Just editor ->
                    ( Model.mapEditor (\e -> { e | saving = True }) model
                    , store editor
                    )

                Nothing ->
                    ( model, Cmd.none )

        Saved (Ok label) ->
            let
                stored =
                    Model.mapEditor (\e -> { e | label = label, saving = False, dirty = False }) model

                -- A label saved for the first time has an address now, and the
                -- URL should be it. Replaced rather than pushed: /labels/new
                -- is not somewhere to go back to.
                addressed =
                    if Model.editorOf model |> Maybe.map (\e -> e.label.id == "") |> Maybe.withDefault False then
                        Nav.replaceUrl model.key (Route.toPath (Route.Editor label.id))

                    else
                        Cmd.none
            in
            if Model.editorOf model |> Maybe.map .printAfterSave |> Maybe.withDefault False then
                -- The press was for printing, so finish what it asked for
                -- rather than reporting a save nobody wanted on its own.
                startPrint (Model.mapEditor (\e -> { e | printAfterSave = False }) stored)
                    |> withCmd addressed

            else
                ( info "Saved." stored, addressed )

        Saved (Err err) ->
            ( Model.mapEditor (\e -> { e | saving = False }) model
                |> (\m -> problem m ("Could not save: " ++ Api.errorToString err))
            , Cmd.none
            )

        ChooseImage ->
            ( model, Select.file [ "image/png", "image/jpeg", "image/gif", "image/webp" ] GotImageFile )

        -- The file goes to the server before it goes on the label, and comes
        -- back no larger than the printer can use. Kept as chosen, a phone
        -- photograph was sent in full and decoded in full on every render,
        -- seconds each on a Raspberry Pi.
        GotImageFile file ->
            ( model, Api.prepareImage file GotPreparedImage )

        GotPreparedImage (Err err) ->
            ( problem model ("Could not use that image: " ++ Api.errorToString err), Cmd.none )

        GotPreparedImage (Ok data) ->
            touched
                ( Model.mapEditor
                    (addObject
                        (Image
                            { data = data
                            , fit = Types.FitContain

                            -- Floyd-Steinberg by default: a photograph
                            -- thresholded is a silhouette, and a line drawing
                            -- dithered is still a line drawing.
                            , dither = Types.DitherFloydSteinberg
                            , threshold = 128
                            , invert = False
                            , brightness = 0
                            , contrast = 0
                            , gamma = 0
                            , cell = 0
                            }
                        )
                    )
                    model
                , Cmd.none
                )

        AddObject props ->
            touched ( Model.mapEditor (addObject props) model, Cmd.none )

        DeleteSelected ->
            touched ( Model.mapEditor deleteSelected model, Cmd.none )

        RotateSelected ->
            touched ( Model.mapEditor (mapSelected (\o -> { o | rotation = Types.normalDegrees (o.rotation + 90) })) model, Cmd.none )

        SelectObject id ->
            ( Model.mapEditor (\e -> { e | selected = id, editing = Nothing }) model, Cmd.none )

        RaiseSelected ->
            touched ( Model.mapEditor (reorder 1) model, Cmd.none )

        LowerSelected ->
            touched ( Model.mapEditor (reorder -1) model, Cmd.none )

        SetScale scale ->
            requestRender (Model.mapEditor (\e -> { e | scale = clampScale scale }) model)

        ZoomBy delta ->
            requestRender (Model.mapEditor (\e -> { e | scale = clampScale (e.scale + delta) }) model)

        ZoomFit ->
            ( model, Dom.getElement canvasViewportId |> Task.attempt GotCanvasBox )

        GotCanvasBox (Ok box) ->
            case Model.editorOf model of
                Just editor ->
                    requestRender (Model.mapEditor (\e -> { e | scale = fitScale editor box }) model)

                Nothing ->
                    ( model, Cmd.none )

        -- Opening a label zooms out if it does not fit, and never in. On a
        -- phone the default zoom puts most of a label off the screen; on a
        -- desk it fits already and nothing changes.
        GotCanvasBoxOnOpen (Ok box) ->
            case Model.editorOf model of
                Just editor ->
                    if fitScale editor box < editor.scale then
                        requestRender (Model.mapEditor (\e -> { e | scale = fitScale editor box }) model)

                    else
                        ( model, Cmd.none )

                Nothing ->
                    ( model, Cmd.none )

        GotCanvasBoxOnOpen (Err _) ->
            ( model, Cmd.none )

        GotCanvasBox (Err _) ->
            -- The canvas is not on screen. Nothing to fit to, and nothing worth
            -- telling the user about.
            ( model, Cmd.none )

        ToggleSnap ->
            ( Model.mapEditor (\e -> { e | snap = not e.snap }) model, Cmd.none )

        SetGrid step ->
            case String.toFloat step of
                Just mm ->
                    ( Model.mapEditor (\e -> { e | gridMm = mm }) model, Cmd.none )

                Nothing ->
                    ( model, Cmd.none )

        NudgeSelected stepsX stepsY ->
            case Model.editorOf model of
                Just editor ->
                    touched
                        ( Model.mapEditor
                            (mapSelected (Model.nudge editor.gridMm editor.label.dpi stepsX stepsY))
                            model
                        , Cmd.none
                        )

                Nothing ->
                    ( model, Cmd.none )

        DuplicateSelected ->
            case Model.editorOf model |> Maybe.andThen Model.selectedObject of
                Just object ->
                    touched ( Model.mapEditor (duplicate object) model, Cmd.none )

                Nothing ->
                    ( model, Cmd.none )

        AlignSelected edge ->
            touched ( Model.mapEditor (alignSelected edge) model, Cmd.none )

        ToggleHidden id ->
            touched
                ( Model.mapEditor
                    (\e -> { e | label = mapObjects (List.map (applyTo id (\o -> { o | hidden = not o.hidden }))) e.label })
                    model
                , Cmd.none
                )

        RotateView ->
            -- A view change only: no render is needed, because the pixels are
            -- the same ones turned on screen.
            ( Model.mapEditor (\e -> { e | viewRotation = Types.nextRotation e.viewRotation }) model
            , Cmd.none
            )

        SetLabelName name ->
            touched ( Model.mapEditor (\e -> { e | label = withName name e.label }) model, Cmd.none )

        UpdateSelected f ->
            touched ( Model.mapEditor (mapSelected f) model, Cmd.none )

        PointerDown x y ->
            ( Model.mapEditor (startDrag x y) model, Cmd.none )
                |> leaveEditingUnless x y

        PointerMove x y alt ->
            case Model.editorOf model |> Maybe.andThen .drag of
                Nothing ->
                    -- Not dragging: track what is under the pointer so the
                    -- cursor can say what a press would do, and so the status
                    -- bar can say where it is.
                    ( Model.mapEditor (\e -> { e | hover = Model.hoverAt e x y, pointer = Just ( x, y ) }) model
                    , Cmd.none
                    )

                Just _ ->
                    -- Render during the drag, not just at the end of it. With
                    -- one render in flight at a time this costs nothing when
                    -- the machine cannot keep up.
                    requestRender (Model.mapEditor (continueDrag x y alt) model)

        PointerUp ->
            case Model.editorOf model |> Maybe.andThen .drag of
                Nothing ->
                    ( model, Cmd.none )

                Just _ ->
                    touched ( Model.mapEditor endDrag model, Cmd.none )

        PointerLeave ->
            -- A drag that ends off the canvas must still end, and the cursor
            -- must stop claiming there is something under it.
            case Model.editorOf model |> Maybe.andThen .drag of
                Nothing ->
                    ( Model.mapEditor (\e -> { e | hover = Model.HoverNothing, pointer = Nothing }) model, Cmd.none )

                Just _ ->
                    touched ( Model.mapEditor (\e -> { e | hover = Model.HoverNothing, pointer = Nothing }) (Model.mapEditor endDrag model), Cmd.none )

        EditTextAt x y ->
            case Model.editorOf model |> Maybe.andThen (\e -> Model.textAt e x y) of
                Just id ->
                    ( Model.mapEditor (\e -> { e | editing = Just id, selected = Just id, drag = Nothing }) model
                    , Cmd.none
                    )

                Nothing ->
                    ( model, Cmd.none )

        SetEditingText content ->
            touched ( Model.mapEditor (mapEditingText content) model, Cmd.none )

        StopEditing ->
            ( Model.mapEditor (\e -> { e | editing = Nothing }) model, Cmd.none )

        LayerDragStart id ->
            ( Model.mapEditor (\e -> { e | dragLayer = Just id, selected = Just id }) model, Cmd.none )

        LayerDragOver id ->
            ( Model.mapEditor (\e -> { e | dropBefore = Just id }) model, Cmd.none )

        LayerDragEnd ->
            ( Model.mapEditor (\e -> { e | dragLayer = Nothing, dropBefore = Nothing }) model, Cmd.none )

        LayerDrop ->
            case Model.editorOf model of
                Just editor ->
                    touched ( Model.mapEditor (dropLayer editor) model, Cmd.none )

                Nothing ->
                    ( model, Cmd.none )

        SetPrinter printer ->
            -- Saved as soon as it changes: there is nothing here worth a save
            -- button, and a setting that looks changed but is not is how a
            -- roll gets printed at the wrong heat.
            --
            -- A printer found by the scan but never set up has no id yet. The
            -- first change creates it, and until the reply comes back it stays
            -- in the list with no id so its controls are held rather than
            -- creating it twice.
            ( { model | printers = Api.fromResult (Ok (upsertPrinter printer (Api.withDefault [] model.printers))) }
            , if printer.id == "" then
                Api.createPrinter printer PrinterAdded

              else
                Api.updatePrinter printer PrinterSaved
            )

        PrinterAdded (Ok printer) ->
            ( info ("Added " ++ printer.name ++ ".") model, Api.listPrinters GotPrinters )

        PrinterAdded (Err err) ->
            ( problem model ("Could not add the printer: " ++ Api.errorToString err)
            , Api.listPrinters GotPrinters
            )

        PrinterSaved (Ok _) ->
            ( model, Api.listPrinters GotPrinters )

        PrinterSaved (Err err) ->
            ( problem model ("Could not save the printer: " ++ Api.errorToString err)
            , Api.listPrinters GotPrinters
            )

        SelectDestination key ->
            ( Model.mapEditor (\e -> { e | destination = destinationFromKey key }) model, Cmd.none )

        GotDevices result ->
            ( { model | devices = Api.fromResult result }, Cmd.none )

        ScanPrinters ->
            ( { model | devices = Loading }, Api.discoverPrinters GotDevices )

        SetCopies copies ->
            ( Model.mapEditor (\e -> { e | copies = copies }) model, Cmd.none )

        Rendered (Ok preview) ->
            let
                shown =
                    Model.mapEditor
                        (\e ->
                            { e
                                | rendering = False
                                , sizes = preview.sizes
                                , textMetrics = preview.text
                                , frames = e.frames ++ [ { png = preview.png, loaded = False } ]
                            }
                        )
                        model
            in
            if Maybe.map .renderPending (Model.editorOf shown) == Just True then
                requestRender shown

            else
                ( shown, Cmd.none )

        Rendered (Err err) ->
            ( Model.mapEditor (\e -> { e | rendering = False }) model
                |> (\m -> problem m ("Could not render the label: " ++ Api.errorToString err))
            , Cmd.none
            )

        FrameLoaded png ->
            -- Drop everything painted before this frame. Keeping the old one
            -- until its replacement has decoded is what stops the canvas
            -- flashing white on every keystroke.
            ( Model.mapEditor (\e -> { e | frames = keepFrom png e.frames }) model, Cmd.none )

        SetTemplate isTemplate ->
            touched ( Model.mapEditor (\e -> { e | label = withTemplate isTemplate e.label }) model, Cmd.none )

        UpdateField name f ->
            touched ( Model.mapEditor (mapParam name f) model, Cmd.none )

        DeleteObject id ->
            touched
                ( Model.mapEditor
                    (\e ->
                        { e
                            | label = mapObjects (List.filter (\o -> o.id /= id)) e.label
                            , selected =
                                if e.selected == Just id then
                                    Nothing

                                else
                                    e.selected
                            , editing =
                                if e.editing == Just id then
                                    Nothing

                                else
                                    e.editing
                        }
                    )
                    model
                , Cmd.none
                )

        OpenCustomSize ->
            ( Model.mapStockDraft (always (Just Model.emptyStockDraft)) model, focus stockWidthId )

        CancelCustomSize ->
            ( Model.mapStockDraft (always Nothing) model
            , Model.newLabelOf model
                |> Maybe.map (\dialog -> focus (sizeTileId dialog.mediaId))
                |> Maybe.withDefault Cmd.none
            )

        SetStockDraft f ->
            ( Model.mapStockDraft (Maybe.map f) model, Cmd.none )

        SubmitStock ->
            case Model.stockDraftOf model |> Maybe.map mediaFromDraft of
                Just (Ok media) ->
                    ( model, Api.createMedia media MediaCreated )

                Just (Err message) ->
                    ( problem model message, Cmd.none )

                Nothing ->
                    ( model, Cmd.none )

        MediaCreated (Ok media) ->
            -- A size defined in the middle of choosing one is the one chosen.
            -- Having to find it in the list afterwards would make defining it
            -- a detour rather than a step.
            ( model
                |> Model.mapNewLabel (\d -> { d | mediaId = media.id })
                |> Model.mapStockDraft (always Nothing)
                |> info ("Added " ++ media.name ++ ".")
            , Cmd.batch [ Api.listMedia GotMedia, focus (sizeTileId media.id) ]
            )

        MediaCreated (Err err) ->
            ( problem model ("Could not add the label size: " ++ Api.errorToString err), Cmd.none )

        RemoveMedia id ->
            ( model, Api.deleteMedia id SettingsChanged )

        RemovePrinter id ->
            ( model, Api.deletePrinter id SettingsChanged )

        SettingsChanged (Ok ()) ->
            ( model, Cmd.batch [ Api.listMedia GotMedia, Api.listPrinters GotPrinters ] )

        SettingsChanged (Err err) ->
            ( problem model ("Could not apply the change: " ++ Api.errorToString err), Cmd.none )

        Print ->
            case Model.editorOf model of
                Just editor ->
                    if editor.dirty && not editor.saving then
                        -- The printer prints the stored label, so the changes
                        -- have to be stored first. Asking the user to do it
                        -- themselves was pure friction: they had already said
                        -- what they wanted by pressing print, and now that a
                        -- field's value lives on the label, typing one is
                        -- enough to make the label unsaved.
                        ( Model.mapEditor (\e -> { e | saving = True, printAfterSave = True }) model
                        , store editor
                        )

                    else
                        startPrint model

                Nothing ->
                    ( model, Cmd.none )

        Printed (Ok ()) ->
            ( info "Sent to the printer." (Model.mapRun (\r -> { r | printing = False }) model), Cmd.none )

        Printed (Err err) ->
            ( problem (Model.mapRun (\r -> { r | printing = False }) model)
                ("Could not print: " ++ Api.errorToString err)
            , Cmd.none
            )

        DismissNotice ->
            ( { model | notice = Nothing }, Cmd.none )

        QuickSetText text ->
            scheduleQuickPreview (Model.mapQuick (\q -> { q | text = text }) model)

        -- The text field keeps the keyboard: clearing is the start of typing
        -- something else.
        QuickClear ->
            previewQuickNow (Model.mapQuick (\q -> { q | text = "" }) model)
                |> withCmd (focus quickTextId)

        QuickSetFont font ->
            changeQuickSettings (\s -> { s | font = font }) (closeQuickSheet model)

        QuickToggleBold ->
            changeQuickSettings (\s -> { s | bold = not s.bold }) model

        QuickToggleWrap ->
            changeQuickSettings (\s -> { s | wrap = not s.wrap }) model

        QuickCycleMargin ->
            changeQuickSettings (\s -> { s | margin = Types.nextMargin s.margin }) model

        QuickPickPrinter id ->
            changeQuickSettings (\s -> { s | printerId = id }) (closeQuickSheet model)

        QuickRotate ->
            previewQuickNow (Model.mapQuick (\q -> { q | rotate = not q.rotate }) model)

        QuickOpenSheet sheet ->
            ( Model.mapQuick (\q -> { q | sheet = sheet }) model, Cmd.none )

        QuickCloseSheet ->
            ( closeQuickSheet model, Cmd.none )

        QuickSetStock mediaId ->
            setQuickStock mediaId model

        QuickDebounced n ->
            case Model.quickOf model of
                Just quick ->
                    if quick.seq == n && quick.sent /= n then
                        sendQuickPreview model

                    else
                        ( model, Cmd.none )

                Nothing ->
                    ( model, Cmd.none )

        QuickPreviewed n result ->
            let
                accepted =
                    Model.mapQuick (acceptQuickPreview n result) model
            in
            case Model.quickOf accepted of
                Just quick ->
                    if quick.queued then
                        sendQuickPreview accepted

                    else
                        ( accepted, Cmd.none )

                Nothing ->
                    ( accepted, Cmd.none )

        QuickPrint ->
            startQuickPrint model

        QuickPrinted result ->
            let
                settled =
                    Model.mapQuick (afterQuickPrint result) model
            in
            case result of
                Ok () ->
                    ( info "Printed." settled, Cmd.none )

                -- Someone changed the stock in the printer since this phone
                -- last looked. Nothing printed; fetching the printers again
                -- brings the new stock in, and printersArrived re-renders the
                -- preview against it so the user sees what would print now.
                Err (Http.BadStatus 409) ->
                    ( problem settled "The label stock in the printer was changed. The preview now shows the new stock: check it and print again."
                    , Api.listPrinters GotPrinters
                    )

                Err err ->
                    ( problem settled ("Could not print: " ++ Api.errorToString err), Cmd.none )

        -- Only the notice the timer was started for. A newer one has its own.
        ExpireNotice notice ->
            if model.notice == Just notice then
                ( { model | notice = Nothing }, Cmd.none )

            else
                ( model, Cmd.none )



-- QUICK PRINT


{-| How long typing has to pause before the preview is asked for, in ms.

Short, because the text is typed onto the sticker itself and has to appear
there as it is typed. What keeps a fast typist from flooding the server is that
only one request is ever out at a time, not the pause.

-}
quickPreviewDelay : Float
quickPreviewDelay =
    120


{-| The id of the text field laid over the sticker.
-}
quickTextId : String
quickTextId =
    "quick-text"


closeQuickSheet : Model -> Model
closeQuickSheet =
    Model.mapQuick (\q -> { q | sheet = Model.NoSheet })


{-| Take the next request number and ask for a preview once typing pauses.

Each keystroke supersedes the last, so only the final one in a burst reaches
the server.

-}
scheduleQuickPreview : Model -> ( Model, Cmd Msg )
scheduleQuickPreview model =
    case Model.quickOf model of
        Just quick ->
            let
                n =
                    quick.seq + 1
            in
            ( Model.mapQuick (\q -> { q | seq = n }) model
            , Process.sleep quickPreviewDelay |> Task.perform (\_ -> QuickDebounced n)
            )

        Nothing ->
            ( model, Cmd.none )


{-| Take the next request number and ask for a preview straight away.

For a tap on a control: it is one deliberate change, not a burst.

-}
previewQuickNow : Model -> ( Model, Cmd Msg )
previewQuickNow model =
    sendQuickPreview (Model.mapQuick (\q -> { q | seq = q.seq + 1 }) model)


{-| Ask for a preview of the current state under the current number, or, with
one already out, queue it to go when that one returns.
-}
sendQuickPreview : Model -> ( Model, Cmd Msg )
sendQuickPreview model =
    case Model.quickOf model of
        Just quick ->
            case ( quick.inFlight, Model.quickRequest (Api.withDefault [] model.printers) quick ) of
                ( True, _ ) ->
                    ( Model.mapQuick (\q -> { q | queued = True }) model, Cmd.none )

                ( False, Just request ) ->
                    ( Model.mapQuick (\q -> { q | inFlight = True, queued = False, sent = q.seq }) model
                    , Api.quickPreview request (QuickPreviewed quick.seq)
                    )

                -- No stock known yet, so there is nothing to fit the text to.
                ( False, Nothing ) ->
                    ( Model.mapQuick (\q -> { q | queued = False, preview = NotAsked }) model, Cmd.none )

        Nothing ->
            ( model, Cmd.none )


{-| Take a preview reply.

Requests go one at a time, so any reply is newer than the picture on screen
and replaces it, keeping the sticker close behind the typing. A failure is only
shown if it is for the latest change: an older request failing says nothing
about what is typed now, and the picture already up is better than an error
that the next reply will clear.

The old picture stays up until the new one replaces it; nothing is dimmed or
blanked in between, so typing does not make the sticker flicker.

-}
acceptQuickPreview : Int -> Result Http.Error Api.QuickPreview -> Model.Quick -> Model.Quick
acceptQuickPreview n result quick =
    let
        settled =
            { quick | inFlight = False }
    in
    case result of
        Ok preview ->
            { settled | preview = Success preview }

        Err _ ->
            if n == quick.seq then
                { settled | preview = Api.fromResult result }

            else
                settled


{-| The screen after a print reply: the text stays, so pressing Print again
prints another.
-}
afterQuickPrint : Result Http.Error () -> Model.Quick -> Model.Quick
afterQuickPrint _ quick =
    { quick | printing = False }


{-| Change a remembered choice: on screen, in the model, and on the phone.
-}
changeQuickSettings : (Model.QuickSettings -> Model.QuickSettings) -> Model -> ( Model, Cmd Msg )
changeQuickSettings f model =
    case Model.quickOf model of
        Just quick ->
            let
                settings =
                    f quick.settings
            in
            previewQuickNow
                (Model.mapQuick (\q -> { q | settings = settings }) { model | quickSettings = settings })
                |> withCmd (Ports.saveQuickSettings settings)

        Nothing ->
            ( model, Cmd.none )


{-| Choose the stock the text is fitted to.

With a printer, the choice is saved on the printer, so every phone sees the
same roll. The list is updated at once rather than after the save, so the
preview that follows is already of the new stock.

-}
setQuickStock : String -> Model -> ( Model, Cmd Msg )
setQuickStock mediaId model =
    let
        printers =
            Api.withDefault [] model.printers

        chosen =
            Model.mapQuick (\q -> { q | mediaId = mediaId, sheet = Model.NoSheet }) model
    in
    case Model.quickOf model |> Maybe.andThen (\q -> Model.quickPrinter printers q.settings) of
        Just printer ->
            let
                loaded =
                    { printer | mediaId = mediaId }
            in
            previewQuickNow { chosen | printers = Success (upsertPrinter loaded printers) }
                |> withCmd (Api.updatePrinter loaded PrinterSaved)

        Nothing ->
            previewQuickNow chosen


{-| Printers have arrived. On the quick print screen, a change in the stock
being printed on means the preview is of the wrong sticker, so it is asked for
again; so is the first preview, which had to wait for the printers to know
what stock there is.
-}
printersArrived : Model -> Model -> ( Model, Cmd Msg )
printersArrived model before =
    case Model.quickOf model of
        Just quick ->
            let
                mediaIn m =
                    Model.quickMediaId (Model.quickPrinter (Api.withDefault [] m.printers) quick.settings) quick
            in
            if mediaIn model /= mediaIn before || (quick.preview == NotAsked && mediaIn model /= "") then
                previewQuickNow model

            else
                ( model, Cmd.none )

        Nothing ->
            ( model, Cmd.none )


startQuickPrint : Model -> ( Model, Cmd Msg )
startQuickPrint model =
    let
        printers =
            Api.withDefault [] model.printers
    in
    case Model.quickOf model of
        Just quick ->
            case ( Model.canQuickPrint printers quick, Model.quickRequest printers quick ) of
                ( True, Just request ) ->
                    ( Model.mapQuick (\q -> { q | printing = True }) model
                    , Api.quickPrint request QuickPrinted
                    )

                _ ->
                    ( model, Cmd.none )

        Nothing ->
            ( model, Cmd.none )


{-| End in-place editing when the press was not inside the edited object.

Pressing somewhere else is how anyone leaves a text field, and leaving it open
would let a drag start underneath the box that is capturing the keyboard.

-}
leaveEditingUnless : Int -> Int -> ( Model, Cmd Msg ) -> ( Model, Cmd Msg )
leaveEditingUnless x y ( model, cmd ) =
    case Model.editorOf model |> Maybe.andThen (\e -> Maybe.map (\id -> ( e, id )) e.editing) of
        Nothing ->
            ( model, cmd )

        Just ( editor, id ) ->
            if Model.textAt editor x y == Just id then
                ( model, cmd )

            else
                ( Model.mapEditor (\e -> { e | editing = Nothing }) model, cmd )


{-| The destination a select value names.

Configured printers and discovered devices share one dropdown, so the value
carries which kind it is.

-}
destinationFromKey : String -> Maybe Api.Destination
destinationFromKey key =
    case String.split ":" key of
        "printer" :: rest ->
            Just (Api.Configured (String.join ":" rest))

        "device" :: rest ->
            Just (Api.Discovered (String.join ":" rest))

        _ ->
            Nothing


{-| Where to print.
-}
chosenDestination : Model -> Editor -> Maybe Api.Destination
chosenDestination model editor =
    printerFor model editor.label editor.destination
        |> Maybe.map (\p -> Api.Configured p.id)


{-| The printer a label goes to: the one picked, or the one it would be.

Printers are named and set up once, in settings, so that making a label is not
also an exercise in choosing where it goes. With nothing picked, a label goes to
the printer loaded with the size it is drawn for, preferring one that is
attached now; failing that, to any attached printer; failing that, to the first
one set up. Choosing is only there for when that is wrong.

-}
printerFor : Model -> Label -> Maybe Api.Destination -> Maybe Printer
printerFor model label picked =
    let
        printers =
            Api.withDefault [] model.printers

        attached p =
            List.any (\d -> d.target == p.transport) (Api.withDefault [] model.devices)

        rank p =
            ( if p.mediaId == label.mediaId then
                0

              else
                1
            , if attached p then
                0

              else
                1
            )
    in
    case picked of
        Just (Api.Configured id) ->
            printers |> List.filter (\p -> p.id == id) |> List.head

        _ ->
            printers |> List.sortBy rank |> List.head


{-| Move the dragged layer to sit just above the one it was dropped on.

The list is shown top-down, newest first, so "before" in the displayed order is
"after" in paint order. Reversing here keeps the reasoning in one place instead
of spreading it through the view.

-}
dropLayer : Editor -> Editor -> Editor
dropLayer snapshot editor =
    case ( snapshot.dragLayer, snapshot.dropBefore ) of
        ( Just dragged, Just target ) ->
            if dragged == target then
                { editor | dragLayer = Nothing, dropBefore = Nothing }

            else
                { editor
                    | label = mapObjects (Model.moveAbove dragged target) editor.label
                    , dragLayer = Nothing
                    , dropBefore = Nothing
                }

        _ ->
            { editor | dragLayer = Nothing, dropBefore = Nothing }


{-| Replace the content of the object being edited in place.
-}
mapEditingText : String -> Editor -> Editor
mapEditingText content editor =
    case editor.editing of
        Nothing ->
            editor

        Just id ->
            { editor
                | label =
                    mapObjects
                        (List.map (applyTo id (setTextContent content)))
                        editor.label
            }


setTextContent : String -> Object -> Object
setTextContent content object =
    case object.props of
        Types.Text data ->
            { object | props = Types.Text { data | content = content } }

        _ ->
            object



-- EDITOR OPERATIONS


{-| Mark the label changed and ask for a fresh render.
-}
touched : ( Model, Cmd Msg ) -> ( Model, Cmd Msg )
touched ( model, cmd ) =
    Model.mapEditor (\e -> { e | dirty = True }) model
        |> requestRender
        |> withCmd cmd


{-| Send the stored label to the printer.

Fields with no value cannot be printed from the editor: the print screen is
where they get filled in, so go there rather than refusing or printing blanks.

-}
startPrint : Model -> ( Model, Cmd Msg )
startPrint model =
    case Model.editorOf model of
        Nothing ->
            ( model, Cmd.none )

        Just editor ->
            if not (List.isEmpty (Types.missingValues editor.label Dict.empty)) then
                ( model, Nav.pushUrl model.key (Route.toPath (Route.Print editor.label.id)) )

            else
                case chosenDestination model editor of
                    Just destination ->
                        ( model
                        , Api.printLabel editor.label.id
                            destination
                            (Maybe.withDefault 1 (String.toInt editor.copies))
                            -- The label carries its own values, and the server
                            -- falls back to them, so there is nothing to send
                            -- alongside.
                            Dict.empty
                            Printed
                        )

                    Nothing ->
                        ( problem model "Choose a printer first.", Cmd.none )


{-| Ask the server to render the label about to be printed.

The same one-in-flight rule as the editor's preview, for the same reason: a
value typed into a field is several keystrokes, and queuing a render for each of
them would build a backlog of pictures nobody is going to look at.

-}
renderRun : Model -> ( Model, Cmd Msg )
renderRun model =
    case Model.runOf model of
        Nothing ->
            ( model, Cmd.none )

        Just run ->
            if run.rendering then
                ( Model.mapRun (\r -> { r | renderPending = True }) model, Cmd.none )

            else
                ( Model.mapRun (\r -> { r | rendering = True, renderPending = False }) model
                , Api.preview run.label 2 (Types.previewValues run.label run.values) RunRendered
                )


{-| Ask the server to render the working copy.

At most one render is ever in flight. An edit arriving while one is running sets
a flag instead of queuing, and the flag fires a single fresh render when the
current one lands. Queuing would build a backlog of renders of states the user
has already left; this way the preview always converges on the current document
and the rate self-adjusts to whatever the machine can manage.

-}
requestRender : Model -> ( Model, Cmd Msg )
requestRender model =
    case Model.editorOf model of
        Nothing ->
            ( model, Cmd.none )

        Just editor ->
            if editor.rendering then
                ( Model.mapEditor (\e -> { e | renderPending = True }) model, Cmd.none )

            else
                ( Model.mapEditor (\e -> { e | rendering = True, renderPending = False }) model
                , Api.preview editor.label editor.scale (Types.previewValues editor.label Dict.empty) Rendered
                )


withCmd : Cmd Msg -> ( Model, Cmd Msg ) -> ( Model, Cmd Msg )
withCmd extra ( model, cmd ) =
    ( model, Cmd.batch [ extra, cmd ] )


mapSelected : (Object -> Object) -> Editor -> Editor
mapSelected f editor =
    case editor.selected of
        Nothing ->
            editor

        Just id ->
            { editor | label = mapObjects (List.map (applyTo id f)) editor.label }


applyTo : ObjectId -> (Object -> Object) -> Object -> Object
applyTo id f object =
    if object.id == id then
        f object

    else
        object


addObject : Props -> Editor -> Editor
addObject props editor =
    let
        object =
            defaultObject props editor.label
    in
    { editor
        | label = mapObjects (\objects -> objects ++ [ object ]) editor.label
        , selected = Just object.id
    }


deleteSelected : Editor -> Editor
deleteSelected editor =
    case editor.selected of
        Nothing ->
            editor

        Just id ->
            { editor
                | label = mapObjects (List.filter (\o -> o.id /= id)) editor.label
                , selected = Nothing
            }


{-| Move the selected object one place up or down the paint order.
-}
reorder : Int -> Editor -> Editor
reorder direction editor =
    case editor.selected of
        Nothing ->
            editor

        Just id ->
            { editor | label = mapObjects (move id direction) editor.label }


move : ObjectId -> Int -> List Object -> List Object
move id direction objects =
    let
        indexed =
            List.indexedMap Tuple.pair objects

        current =
            indexed
                |> List.filter (\( _, o ) -> o.id == id)
                |> List.head
                |> Maybe.map Tuple.first
    in
    case current of
        Nothing ->
            objects

        Just from ->
            let
                to =
                    clamp 0 (List.length objects - 1) (from + direction)
            in
            if to == from then
                objects

            else
                objects
                    |> List.filter (\o -> o.id /= id)
                    |> insertAt to (List.filter (\o -> o.id == id) objects)


insertAt : Int -> List a -> List a -> List a
insertAt index inserted list =
    List.take index list ++ inserted ++ List.drop index list



-- DRAGGING


{-| Begin a drag.

The pointer is hit-tested here rather than by the browser. One overlay receives
every event, so there is a single coordinate system and no dependence on how a
browser reports offsets against nested SVG nodes.

Resize handles are checked before objects, because a handle sits on the object's
own edge and would otherwise always lose.

-}
startDrag : Int -> Int -> Editor -> Editor
startDrag x y editor =
    case Model.selectedObject editor |> Maybe.andThen (\o -> Maybe.map (Tuple.pair o) (Model.handleAt editor.sizes editor.scale o x y)) of
        Just ( object, handle ) ->
            { editor | drag = Just (Model.beginDrag editor.sizes object (Resizing handle) x y) }

        Nothing ->
            case Model.hitTest editor.sizes editor.label.objects x y of
                Just object ->
                    { editor
                        | selected = Just object.id
                        , drag = Just (Model.beginDrag editor.sizes object Moving x y)
                    }

                Nothing ->
                    { editor | selected = Nothing, drag = Nothing }


{-| Continue a drag, snapping unless the user is holding Alt.

Snapping is applied to the object rather than to the pointer so that grabbing a
box anywhere still lands its edge on the grid. Holding Alt suppresses it for as
long as it is held, which is the only way to place something deliberately
off-grid without turning snapping off and back on again.

-}
continueDrag : Int -> Int -> Bool -> Editor -> Editor
continueDrag x y alt editor =
    case editor.drag of
        Nothing ->
            editor

        Just drag ->
            let
                ( moved, guides ) =
                    Model.applyDrag drag x y
                        |> snapping editor alt
            in
            { editor
                | label = mapObjects (List.map (applyTo drag.objectId (always moved))) editor.label
                , pointer = Just ( x, y )
                , guides = guides
            }


snapping : Editor -> Bool -> Object -> ( Object, Model.Guides )
snapping editor alt object =
    if editor.snap && not alt then
        let
            snapped =
                Model.snapObject editor.gridMm
                    editor.label.dpi
                    (Model.inkBoundsOf editor.sizes object)
                    object
        in
        Model.snapToGuides editor.label.widthDots
            editor.label.heightDots
            (Model.inkBoundsOf editor.sizes snapped)
            snapped

    else
        ( object, Model.noGuides )


endDrag : Editor -> Editor
endDrag editor =
    case editor.drag of
        Nothing ->
            editor

        Just _ ->
            { editor | drag = Nothing, dirty = True, guides = Model.noGuides }



{-| Keep the named frame and everything after it.
-}
keepFrom : String -> List Model.Frame -> List Model.Frame
keepFrom png frames =
    case frames of
        [] ->
            []

        first :: rest ->
            if first.png == png then
                { first | loaded = True } :: rest

            else
                keepFrom png rest



-- CONSTRUCTION



{-| Change one field's declaration, declaring it if it was only ever typed.

Giving a field a type is the moment it stops being a piece of text with braces
around it and becomes something the label knows about, so that is the moment to
record it. Requiring a separate "declare" press first would make choosing a type
a two-step operation for no gain.

-}
mapParam : String -> (Types.ParamDef -> Types.ParamDef) -> Editor -> Editor
mapParam name f editor =
    let
        label =
            editor.label

        existing =
            List.filter (\p -> p.name == name) label.params

        params =
            if List.isEmpty existing then
                label.params ++ [ f (Types.newParam name) ]

            else
                List.map
                    (\p ->
                        if p.name == name then
                            f p

                        else
                            p
                    )
                    label.params
    in
    { editor | label = { label | params = params } }


{-| An identifier no object in the label is using.

Counting the objects is not enough: deleting the first of two and adding a third
would hand out the surviving one's name. Walking up until the name is free costs
nothing at these sizes and cannot collide.

-}
freshId : String -> Label -> String
freshId kind label =
    let
        taken id =
            List.any (\o -> o.id == id) label.objects

        try n =
            let
                candidate =
                    "obj-" ++ String.fromInt n ++ "-" ++ kind
            in
            if taken candidate then
                try (n + 1)

            else
                candidate
    in
    try (List.length label.objects + 1)


{-| Copy an object, offset by one grid step so the copy is visible and grabbable
rather than exactly on top of the original.
-}
duplicate : Object -> Editor -> Editor
duplicate object editor =
    let
        step =
            max 1 (round (editor.gridMm * toFloat editor.label.dpi / 25.4))

        copy =
            { object
                | id = freshId (Types.kindOf object.props) editor.label
                , x = object.x + step
                , y = object.y + step
            }
    in
    { editor
        | label = mapObjects (\objects -> objects ++ [ copy ]) editor.label
        , selected = Just copy.id
    }


{-| Put the selected object against an edge or centre line of the label.

By its bounding box, the outline drawn around it when it is selected. Aligning
by its marks instead put the box past the edge — a line of text has leading
above its capitals — and whatever of the object sat in that part of the box was
cut off by the edge of the label.

-}
alignSelected : Align -> Editor -> Editor
alignSelected edge editor =
    let
        label =
            editor.label

        place object =
            let
                b =
                    Model.boundsOf editor.sizes object
            in
            case edge of
                AlignStart ->
                    { object | x = object.x - b.x }

                AlignCentre ->
                    { object | x = object.x - b.x + (label.widthDots - b.w) // 2 }

                AlignEnd ->
                    { object | x = object.x - b.x + label.widthDots - b.w }

                AlignTop ->
                    { object | y = object.y - b.y }

                AlignMiddle ->
                    { object | y = object.y - b.y + (label.heightDots - b.h) // 2 }

                AlignBottom ->
                    { object | y = object.y - b.y + label.heightDots - b.h }
    in
    mapSelected place editor


{-| Zoom is a whole number of screen pixels per printer dot.

Fractional zoom would resample the bitmap and put grey along every edge, which
is the one thing the preview must never show: the printer has no grey.

-}
clampScale : Int -> Int
clampScale scale =
    clamp 1 16 scale


{-| The largest whole zoom at which the label fits the space it is shown in.
-}
fitScale : Editor -> Dom.Element -> Int
fitScale editor box =
    let
        margin =
            48

        across =
            if Types.swapsAxes editor.viewRotation then
                editor.label.heightDots

            else
                editor.label.widthDots

        down =
            if Types.swapsAxes editor.viewRotation then
                editor.label.widthDots

            else
                editor.label.heightDots

        fits available dots =
            floor ((available - margin) / toFloat (max 1 dots))
    in
    clampScale (min (fits box.element.width across) (fits box.element.height down))


{-| Measure the canvas once the editor has been drawn. The element does not
exist until the view that follows this update has rendered, hence the wait.
-}
measureOnOpen : Cmd Msg
measureOnOpen =
    Process.sleep 50
        |> Task.andThen (\_ -> Dom.getElement canvasViewportId)
        |> Task.attempt GotCanvasBoxOnOpen


{-| The scrolling area the canvas sits in. Fit measures this element.
-}
canvasViewportId : String
canvasViewportId =
    "canvas-viewport"


{-| Arrow keys nudge the selection by one grid step, or five with Shift, and
Delete or Backspace removes it.

The listener is on the document because the canvas is a drawing surface with
nothing focusable in it, so there is no element that would otherwise receive the
key. Typing is excluded by looking at what the event was aimed at: a nudge that
fires while someone is editing a text field would move the object out from under
them mid-word.

-}
subscriptions : Model -> Sub Msg
subscriptions model =
    case model.page of
        Browsing (Just dialog) ->
            Browser.Events.onKeyDown
                (D.field "key" D.string
                    |> D.andThen
                        (\key ->
                            if key /= "Escape" then
                                D.fail "not escape"

                            else if dialog.custom == Nothing then
                                D.succeed CloseNewLabel

                            else
                                D.succeed CancelCustomSize
                        )
                )

        _ ->
            editorSubscriptions model


editorSubscriptions : Model -> Sub Msg
editorSubscriptions model =
    case Model.editorOf model of
        Just editor ->
            if editor.editing == Nothing then
                Browser.Events.onKeyDown keyDecoder

            else
                Sub.none

        Nothing ->
            Sub.none


keyDecoder : D.Decoder Msg
keyDecoder =
    D.map3 (\key shift typing -> ( key, shift, typing ))
        (D.field "key" D.string)
        (D.field "shiftKey" D.bool)
        (D.oneOf [ D.at [ "target", "tagName" ] D.string, D.succeed "" ])
        |> D.andThen
            (\( key, shift, tag ) ->
                if List.member tag [ "INPUT", "TEXTAREA", "SELECT" ] then
                    D.fail "typing"

                else
                    let
                        steps =
                            if shift then
                                5

                            else
                                1
                    in
                    case key of
                        "Delete" ->
                            D.succeed DeleteSelected

                        "Backspace" ->
                            D.succeed DeleteSelected

                        "ArrowLeft" ->
                            D.succeed (NudgeSelected -steps 0)

                        "ArrowRight" ->
                            D.succeed (NudgeSelected steps 0)

                        "ArrowUp" ->
                            D.succeed (NudgeSelected 0 -steps)

                        "ArrowDown" ->
                            D.succeed (NudgeSelected 0 steps)

                        _ ->
                            D.fail "not a key we act on"
            )


{-| Put a printer into the list in place of the one it replaces.

Matched on transport rather than id, because a printer being created for the
first time has no id to match on.

-}
upsertPrinter : Printer -> List Printer -> List Printer
upsertPrinter printer printers =
    if List.any (\p -> p.transport == printer.transport) printers then
        List.map
            (\p ->
                if p.transport == printer.transport then
                    printer

                else
                    p
            )
            printers

    else
        printers ++ [ printer ]


mapObjects : (List Object -> List Object) -> Label -> Label
mapObjects f label =
    { label | objects = f label.objects }


withName : String -> Label -> Label
withName name label =
    { label | name = name }


withTemplate : Bool -> Label -> Label
withTemplate isTemplate label =
    { label | isTemplate = isTemplate }


{-| Read a media definition out of a size being defined.

Validation happens here rather than in the view so that the message the user
sees names the field, instead of the server rejecting the whole request with a
constraint they cannot see.

-}
mediaFromDraft : Model.StockDraft -> Result String Media
mediaFromDraft draft =
    let
        number name raw =
            case String.toFloat (String.trim raw) of
                Just value ->
                    Ok value

                Nothing ->
                    Err (name ++ " must be a number, in millimetres")
    in
    Result.map3
        (\width height gap ->
            { id = ""
            , name = nameOr (Types.sizeName width height) draft.name
            , widthMm = width
            , heightMm = height
            , gapMm = gap
            , offsetMm = 0
            , kind = draft.kind
            }
        )
        (number "Width" draft.width)
        (number "Height" draft.height)
        (number "Gap" draft.gap)


nameOr : String -> String -> String
nameOr fallback name =
    if String.trim name == "" then
        fallback

    else
        String.trim name


{-| The size a new label starts on.

The stock loaded in the printer, when the printers agree on one, because
someone making a label is usually making it for the roll that is in the
machine. Two printers loaded with different rolls have no single answer, so
the smallest size is offered rather than one of them being guessed at.

-}
startingSize : Model -> List Media -> String
startingSize model stock =
    let
        loaded =
            Api.withDefault [] model.printers
                |> List.map .mediaId
                |> List.filter (\id -> List.any (\m -> m.id == id) stock)
    in
    case loaded of
        first :: rest ->
            if List.all ((==) first) rest then
                first

            else
                smallest stock

        [] ->
            smallest stock


smallest : List Media -> String
smallest stock =
    Types.bySize stock |> List.head |> Maybe.map .id |> Maybe.withDefault ""


sizeTileId : String -> String
sizeTileId mediaId =
    "size-" ++ mediaId


stockWidthId : String
stockWidthId =
    "stock-width"


focus : String -> Cmd Msg
focus id =
    Task.attempt (\_ -> NoOp) (Dom.focus id)


{-| Write the editor's label: created the first time, updated after that.
-}
store : Editor -> Cmd Msg
store editor =
    if editor.label.id == "" then
        Api.createLabel editor.label Saved

    else
        Api.saveLabel editor.label Saved


{-| The stock chosen in the new label dialog.
-}
chosenMedia : Model -> Maybe Media
chosenMedia model =
    case Model.newLabelOf model of
        Just dialog ->
            Api.withDefault [] model.media
                |> List.filter (\m -> m.id == dialog.mediaId)
                |> List.head

        Nothing ->
            Nothing


{-| An empty label on this stock.

Sized here rather than by the server, because it is not sent to the server until
it is saved, and the editor needs its size before then. The conversion is the
one the server uses, so the two agree to the dot.

-}
blankLabel : Media -> Label
blankLabel media =
    { id = ""
    , name = "Untitled"
    , mediaId = media.id
    , dpi = 203
    , widthDots = Types.mmToDots media.widthMm 203
    , heightDots = Types.mmToDots media.heightMm 203
    , objects = []
    , isTemplate = False
    , params = []
    }


{-| A new object, sized and placed so it lands somewhere visible.

Barcodes and QR codes are given a nominal width because the renderer decides
their real extent from the data; the number here only affects where the
selection outline sits until the first preview comes back.

-}
defaultObject : Props -> Label -> Object
defaultObject props label =
    let
        id =
            freshId (Types.kindOf props) label

        ( w, h ) =
            defaultSize props label
    in
    { id = id
    , name = ""
    , x = 16
    , y = 16
    , w = w
    , h = h
    , rotation = 0
    , locked = False
    , hidden = False
    , props = props
    }


defaultSize : Props -> Label -> ( Int, Int )
defaultSize props label =
    let
        third =
            max 40 (label.widthDots // 3)
    in
    case props of
        Text _ ->
            ( label.widthDots // 2, 32 )

        Rect _ ->
            ( third, third )

        Line _ ->
            ( third, 2 )

        Ellipse _ ->
            ( third, third )

        Image _ ->
            ( third, third )

        Barcode _ ->
            ( third, 60 )

        Qr _ ->
            ( 80, 80 )



-- NOTICES


info : String -> Model -> Model
info message model =
    { model | notice = Just { kind = Info, message = message } }


problem : Model -> String -> Model
problem model message =
    { model | notice = Just { kind = Problem, message = message } }
