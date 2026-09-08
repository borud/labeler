module Update exposing (Align(..), Msg(..), canvasViewportId, init, update, subscriptions)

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
    | GotFonts (Result Http.Error (List String))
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
    | CreateLabel String
    | LabelCreated (Result Http.Error Label)
    | DeleteLabel String
    | LabelDeleted (Result Http.Error ())
      -- editing
    | Save
    | Saved (Result Http.Error Label)
    | AddObject Props
    | ChooseImage
    | GotImageFile File
    | GotImageUrl String
    | DeleteSelected
    | RotateSelected
    | SelectObject (Maybe ObjectId)
    | RaiseSelected
    | LowerSelected
    | SetScale Int
    | ZoomBy Int
    | ZoomFit
    | GotCanvasBox (Result Dom.Error Dom.Element)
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
    | SetForm (Model.Forms -> Model.Forms)
    | SubmitMedia
    | MediaCreated (Result Http.Error Media)
    | RemoveMedia String
    | SubmitPrinter
    | PrinterCreated (Result Http.Error Printer)
    | RemovePrinter String
    | EditPrinter Printer
    | CloseModal
    | SetDraft (Model.PrinterDraft -> Model.PrinterDraft)
    | SavePrinter
    | PrinterSaved (Result Http.Error Printer)
    | SettingsChanged (Result Http.Error ())
      -- printing
    | SelectDestination String
    | GotDevices (Result Http.Error (List Api.Device))
    | ScanPrinters
    | UseDevice Api.Device
    | SetCopies String
    | Print
    | Printed (Result Http.Error ())
    | DismissNotice


init : () -> Url -> Nav.Key -> ( Model, Cmd Msg )
init _ url key =
    let
        model =
            { key = key
            , labels = Loading
            , media = Loading
            , printers = Loading
            , devices = NotAsked
            , fonts = Loading
            , page = Browsing
            , notice = Nothing
            }

        ( routed, routeCmd ) =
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
            ( { model | page = Browsing }, Api.listLabels GotLabels )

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


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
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
            ( { model | printers = Api.fromResult result }, Cmd.none )

        GotFonts result ->
            ( { model | fonts = Api.fromResult result }, Cmd.none )

        OpenLabel id ->
            ( model, Nav.pushUrl model.key (Route.toPath (Route.Editor id)) )

        GotLabel (Ok label) ->
            requestRender { model | page = Editing (Model.newEditor label), devices = Loading }
                |> withCmd (Api.discoverPrinters GotDevices)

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
                    case run.destination of
                        Just destination ->
                            ( Model.mapRun (\r -> { r | printing = True }) model
                            , Api.printLabel run.label.id
                                destination
                                (max 1 (Maybe.withDefault 1 (String.toInt run.copies)))
                                run.values
                                Printed
                            )

                        Nothing ->
                            ( problem model "Choose a printer first.", Cmd.none )

                Nothing ->
                    ( model, Cmd.none )

        GotLabel (Err err) ->
            ( problem model ("Could not open the label: " ++ Api.errorToString err), Cmd.none )

        CloseEditor ->
            ( model, Nav.pushUrl model.key (Route.toPath Route.Browse) )

        CreateLabel mediaId ->
            ( model, Api.createLabel (blankLabel mediaId) LabelCreated )

        LabelCreated (Ok label) ->
            requestRender { model | page = Editing (Model.newEditor label) }
                |> withCmd (Nav.replaceUrl model.key (Route.toPath (Route.Editor label.id)))

        LabelCreated (Err err) ->
            ( problem model ("Could not create the label: " ++ Api.errorToString err), Cmd.none )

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
                    , Api.saveLabel editor.label Saved
                    )

                Nothing ->
                    ( model, Cmd.none )

        Saved (Ok label) ->
            let
                stored =
                    Model.mapEditor (\e -> { e | label = label, saving = False, dirty = False }) model
            in
            if Model.editorOf model |> Maybe.map .printAfterSave |> Maybe.withDefault False then
                -- The press was for printing, so finish what it asked for
                -- rather than reporting a save nobody wanted on its own.
                startPrint (Model.mapEditor (\e -> { e | printAfterSave = False }) stored)

            else
                ( info "Saved." stored, Cmd.none )

        Saved (Err err) ->
            ( Model.mapEditor (\e -> { e | saving = False }) model
                |> (\m -> problem m ("Could not save: " ++ Api.errorToString err))
            , Cmd.none
            )

        ChooseImage ->
            ( model, Select.file [ "image/png", "image/jpeg", "image/gif", "image/webp" ] GotImageFile )

        GotImageFile file ->
            ( model, File.toUrl file |> Task.perform GotImageUrl )

        GotImageUrl dataUrl ->
            touched
                ( Model.mapEditor
                    (addObject
                        (Image
                            { data = base64Of dataUrl
                            , fit = Types.FitContain

                            -- Floyd-Steinberg by default: a photograph
                            -- thresholded is a silhouette, and a line drawing
                            -- dithered is still a line drawing.
                            , dither = Types.DitherFloydSteinberg
                            , threshold = 128
                            , invert = False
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
            touched ( Model.mapEditor (mapSelected (\o -> { o | rotation = Types.nextRotation o.rotation })) model, Cmd.none )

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

        EditPrinter printer ->
            ( Model.mapForms (\f -> { f | editing = Just (Model.draftOf printer) }) model, Cmd.none )

        CloseModal ->
            ( Model.mapForms (\f -> { f | editing = Nothing }) model, Cmd.none )

        SetDraft f ->
            ( Model.mapForms (\forms -> { forms | editing = Maybe.map f forms.editing }) model, Cmd.none )

        SavePrinter ->
            case Model.formsOf model |> Maybe.andThen .editing of
                Just draft ->
                    ( Model.mapForms (\f -> { f | editing = Maybe.map (\d -> { d | saving = True }) f.editing }) model
                    , Api.updatePrinter (printerFromDraft draft) PrinterSaved
                    )

                Nothing ->
                    ( model, Cmd.none )

        PrinterSaved (Ok _) ->
            ( Model.mapForms (\f -> { f | editing = Nothing }) model |> info "Printer saved."
            , Api.listPrinters GotPrinters
            )

        PrinterSaved (Err err) ->
            ( problem
                (Model.mapForms (\f -> { f | editing = Maybe.map (\d -> { d | saving = False }) f.editing }) model)
                ("Could not save the printer: " ++ Api.errorToString err)
            , Cmd.none
            )

        SelectDestination key ->
            ( Model.mapEditor (\e -> { e | destination = destinationFromKey key }) model, Cmd.none )

        GotDevices result ->
            ( { model | devices = Api.fromResult result }, Cmd.none )

        ScanPrinters ->
            ( { model | devices = Loading }, Api.discoverPrinters GotDevices )

        UseDevice device ->
            ( Model.mapForms (\f -> { f | printerName = Api.deviceName device, printerTransport = Api.deviceTarget device }) model
            , Cmd.none
            )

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

        SetForm f ->
            ( Model.mapForms f model, Cmd.none )

        SubmitMedia ->
            case model.page of
                Settings forms ->
                    case mediaFromForm forms of
                        Ok media ->
                            ( model, Api.createMedia media MediaCreated )

                        Err message ->
                            ( problem model message, Cmd.none )

                _ ->
                    ( model, Cmd.none )

        MediaCreated (Ok media) ->
            -- Stock defined from inside the printer modal is selected there
            -- straight away. Having to find it in the dropdown afterwards would
            -- make defining it a detour rather than a step.
            ( Model.mapForms
                (\f ->
                    { f
                        | mediaName = ""
                        , mediaWidth = ""
                        , mediaHeight = ""
                        , editing =
                            Maybe.map
                                (\draft ->
                                    if draft.addingMedia then
                                        { draft | mediaId = media.id, addingMedia = False }

                                    else
                                        draft
                                )
                                f.editing
                    }
                )
                model
                |> info "Stock added."
            , Api.listMedia GotMedia
            )

        MediaCreated (Err err) ->
            ( problem model ("Could not add the stock: " ++ Api.errorToString err), Cmd.none )

        RemoveMedia id ->
            ( model, Api.deleteMedia id SettingsChanged )

        SubmitPrinter ->
            case model.page of
                Settings forms ->
                    case printerFromForm forms of
                        Ok printer ->
                            ( model, Api.createPrinter printer PrinterCreated )

                        Err message ->
                            ( problem model message, Cmd.none )

                _ ->
                    ( model, Cmd.none )

        PrinterCreated (Ok _) ->
            ( Model.mapForms (\f -> { f | printerName = "" }) model |> info "Printer added."
            , Api.listPrinters GotPrinters
            )

        PrinterCreated (Err err) ->
            ( problem model ("Could not add the printer: " ++ Api.errorToString err), Cmd.none )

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
                        , Api.saveLabel editor.label Saved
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

Nothing chosen falls back to the only thing available, which is the common
installation. Past one candidate the user has to say, because guessing wrong
wastes a label.

-}
chosenDestination : Model -> Editor -> Maybe Api.Destination
chosenDestination model editor =
    case editor.destination of
        Just destination ->
            Just destination

        Nothing ->
            case ( model.printers, model.devices ) of
                ( Success [ only ], _ ) ->
                    Just (Api.Configured only.id)

                ( Success [], Success [ only ] ) ->
                    Just (Api.Discovered only.id)

                _ ->
                    Nothing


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


{-| The payload of a data URL.

The browser hands back `data:image/png;base64,iVBOR…` and the server's field is
a byte slice, which JSON carries as bare base64. Sending the whole URL fails to
decode at the fourth character — "data" is not base64 — and takes the entire
render down with it, so the image never appears and nothing says why.

-}
base64Of : String -> String
base64Of dataUrl =
    case String.split "," dataUrl of
        _ :: rest ->
            String.join "," rest

        [] ->
            dataUrl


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

Against its marks, not its box. A barcode aligned by its box sits a quiet zone
away from the edge it was aligned to, and next to a QR code aligned the same way
it sits a different distance away, because the two quiet zones are not the same
width.

-}
alignSelected : Align -> Editor -> Editor
alignSelected edge editor =
    let
        label =
            editor.label

        place object =
            let
                b =
                    Model.inkBoundsOf editor.sizes object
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


{-| A draft back into a printer.

A number left unparseable keeps the printer's current value rather than becoming
zero: a heat of 0 prints nothing at all, and losing a digit while typing should
not be able to do that silently.

-}
printerFromDraft : Model.PrinterDraft -> Printer
printerFromDraft draft =
    { id = draft.id
    , name = String.trim draft.name
    , transport = String.trim draft.transport
    , dpi = 203
    , density = clamp 0 15 (Maybe.withDefault 8 (String.toInt draft.density))
    , speed = clamp 1 12 (Maybe.withDefault 4 (String.toInt draft.speed))
    , rotate180 = draft.rotate180
    , mediaId = draft.mediaId
    }


mapObjects : (List Object -> List Object) -> Label -> Label
mapObjects f label =
    { label | objects = f label.objects }


withName : String -> Label -> Label
withName name label =
    { label | name = name }


withTemplate : Bool -> Label -> Label
withTemplate isTemplate label =
    { label | isTemplate = isTemplate }


{-| Read a media definition out of the settings form.

Validation happens here rather than in the view so that the message the user
sees names the field, instead of the server rejecting the whole request with a
constraint they cannot see.

-}
mediaFromForm : Model.Forms -> Result String Media
mediaFromForm forms =
    let
        number name raw =
            case String.toFloat (String.trim raw) of
                Just value ->
                    Ok value

                Nothing ->
                    Err (name ++ " must be a number, in millimetres")
    in
    if String.trim forms.mediaName == "" then
        Err "The stock needs a name"

    else
        Result.map3
            (\width height gap ->
                { id = ""
                , name = String.trim forms.mediaName
                , widthMm = width
                , heightMm = height
                , gapMm = gap
                , offsetMm = 0
                , kind = forms.mediaKind
                }
            )
            (number "Width" forms.mediaWidth)
            (number "Height" forms.mediaHeight)
            (number "Gap" forms.mediaGap)


printerFromForm : Model.Forms -> Result String Printer
printerFromForm forms =
    if String.trim forms.printerName == "" then
        Err "The printer needs a name"

    else if not (String.contains "://" forms.printerTransport) then
        Err "The transport must be a URL, such as file:///dev/usb/lp0 or tcp://printer.local:9100"

    else
        Ok
            { id = ""
            , name = String.trim forms.printerName
            , transport = String.trim forms.printerTransport
            , dpi = 203
            , density = Maybe.withDefault 8 (String.toInt forms.printerDensity)
            , speed = Maybe.withDefault 4 (String.toInt forms.printerSpeed)
            , rotate180 = forms.printerRotate180
            , mediaId = forms.printerMediaId
            }


blankLabel : String -> Label
blankLabel mediaId =
    { id = ""
    , name = "Untitled"
    , mediaId = mediaId
    , dpi = 203
    , widthDots = 0
    , heightDots = 0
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
    , rotation = Types.Rotate0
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
