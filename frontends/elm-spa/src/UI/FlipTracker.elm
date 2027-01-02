module UI.FlipTracker exposing
    ( Config
    , Entry
    , Item
    , Msg(..)
    , Tracker
    , init
    , innerAttributes
    , levelEntries
    , mergeOrder
    , reconcile
    , subscriptions
    , update
    , wrapperAttributes
    )

{-| FLIP animation for *data-driven* keyed lists -- ones whose items arrive, leave and change place because a server
answered (a polled refresh), not because the user pressed a move button -- nested to any depth: a list of accounts, each
holding a list of sessions, say. The caller hands `reconcile` what the lists should now contain (in display order, one
list per `level`), and every item that is new fades in (`UI.Flip.enter`), every one that is gone fades out and collapses
(`UI.Flip.remove`) while the rest slide into the gap, and every one that merely changed place slides from where it was to
where it is (`UI.Flip.startMove`) -- all the way down, at once.

The recipe for a slide is the one `Shared.Countabilibar` uses (see its `MeasurePhase`), generalised: the old positions
have to be measured *before* the new order paints, so `reconcile` keeps rendering the old order (`frozen`) until
`Ports.measureElements` has answered; then it lets the new order through, waits a frame for it to paint, measures again
and animates the difference away. A nested item's slide is computed relative to its `parent`'s (the parent's own slide
carries it already -- animating both would move it twice), so an account moving to the top carries its sessions with it
and only a session that changed place *within* its account slides inside it.

A leaving item keeps its place in the order, at the index it had, with the data it last had (`UI.Flip.remove` explains why
relocating it would cancel its collapse); `mergeOrder` is that rule. Everything is keyed by `Item.key`, which becomes
the element's DOM `id` (`domId`), so keys must not hold anything private (a token); `level` names the list an item
belongs to.

The caller renders each level with `levelEntries`, wrapping each item as

    div (wrapperAttributes entry)
        [ div [] -- classless: `flip.css` clips and pads it
            [ div (innerAttributes config entry) content ]
        ]

inside a `.flip-animated-column`, and batches `subscriptions` and maps `update`'s `Cmd` with its own message type.

-}

import Animation
import Browser.Dom as Dom
import Dict exposing (Dict)
import Html exposing (Attribute)
import Html.Attributes exposing (id)
import Json.Decode as Decode
import Ports
import Set
import Task
import UI.Flip


{-| One thing in a list: its unique `key`, the `level` (list) it is in, the `parent` item it is nested in (if any), and
whatever the caller wants to render it from.
-}
type alias Item data =
    { key : String
    , level : String
    , parent : Maybe String
    , data : data
    }


{-| An item and its animation state.
-}
type alias Entry data =
    { item : Item data
    , flip : UI.Flip.State Msg
    , move : UI.Flip.MoveState Msg
    }


{-| `owner` names the component, so its `Ports.measureElements` results can be told from another's (see
`UI.Flip.measuredResults`), and prefixes every element's `id`.
-}
type alias Config =
    { owner : String
    }


type Tracker data
    = Tracker
        { entries : Dict String (Entry data)

        -- Each level's keys in the order they are rendered in, leaving ones included.
        , order : Dict String (List String)

        -- While the old positions are being measured: the order to keep rendering.
        , frozen : Maybe (Dict String (List String))
        , phase : Phase
        }


type Phase
    = Idle
    | AwaitingOldRects
    | AwaitingNewRects (Dict String UI.Flip.Rect)


type Msg
    = Animate Animation.Msg
    | Removed String
    | MoveSettled String
    | GotMeasured Decode.Value
    | ReadyToMeasureNew


init : Tracker data
init =
    Tracker { entries = Dict.empty, order = Dict.empty, frozen = Nothing, phase = Idle }


{-| The `id` of an item's moving element (`innerAttributes`).
-}
domId : Config -> String -> String
domId config key =
    "flip-" ++ config.owner ++ "-" ++ String.map idChar key


idChar : Char -> Char
idChar c =
    if Char.isAlphaNum c || c == '-' || c == '_' then
        c

    else
        '_'


{-| The entries of one level in the order to render them in -- the old order while the old positions are being
measured, leaving ones in their place.
-}
levelEntries : String -> Tracker data -> List (Entry data)
levelEntries level (Tracker tracker) =
    let
        current : List String
        current =
            Dict.get level tracker.order |> Maybe.withDefault []

        keys : List String
        keys =
            case tracker.frozen |> Maybe.andThen (Dict.get level) of
                Just frozen ->
                    -- (Items that arrived since have no old place: they go after those that have.)
                    frozen ++ List.filter (\key -> not (List.member key frozen)) current

                Nothing ->
                    current
    in
    List.filterMap (\key -> Dict.get key tracker.entries) keys


{-| Attributes for an item's outer wrapper (`.flip-animated-item`): its collapse, and fade/scale.
-}
wrapperAttributes : Entry data -> List (Attribute msg)
wrapperAttributes entry =
    UI.Flip.itemAttributes UI.Flip.Vertical entry.flip entry.move.moving


{-| Attributes for the element that slides: its `id` and `transform`.
-}
innerAttributes : Config -> Entry data -> List (Attribute msg)
innerAttributes config entry =
    id (domId config entry.item.key) :: UI.Flip.moveAttributes entry.move


{-| Puts `removing` -- leaving keys with the index each had -- back into `desired`, each at its old index (or the end if
the list is now shorter), so a leaving item stays exactly where it was while it collapses and everything else is in its new
place.
-}
mergeOrder : List String -> List ( Int, String ) -> List String
mergeOrder desired removing =
    removing
        |> List.sortBy Tuple.first
        |> List.foldl
            (\( index, key ) keys ->
                let
                    at : Int
                    at =
                        min index (List.length keys)
                in
                List.take at keys ++ [ key ] ++ List.drop at keys
            )
            desired


{-| Brings the tracker in line with `items` (every item that should now exist, each level's in display order): starts the
fade in of new ones and the fade out of gone ones, updates the data of the rest and -- if some level's remaining items
changed relative order -- starts measuring for the slide (returning the `Cmd` that does). Safe to call after every
change: with nothing different it does nothing.
-}
reconcile : Config -> List (Item data) -> Tracker data -> ( Tracker data, Cmd Msg )
reconcile config items (Tracker tracker) =
    let
        current : Dict String (Item data)
        current =
            items |> List.map (\item -> ( item.key, item )) |> Dict.fromList

        desired : Dict String (List String)
        desired =
            List.foldr
                (\item acc -> Dict.update item.level (\keys -> Just (item.key :: Maybe.withDefault [] keys)) acc)
                Dict.empty
                items

        entries : Dict String (Entry data)
        entries =
            UI.Flip.syncAnimations
                Removed
                (\item -> { item = item, flip = UI.Flip.enter, move = UI.Flip.atRest })
                (\item entry -> { entry | item = item })
                current
                tracker.entries

        levels : List String
        levels =
            Set.toList (Set.union (Set.fromList (Dict.keys desired)) (Set.fromList (Dict.keys tracker.order)))

        -- What was on screen and isn't leaving, per level.
        before : Dict String (List String)
        before =
            Dict.map
                (\_ keys -> List.filter (\key -> Dict.member key tracker.entries && not (isLeaving tracker.entries key)) keys)
                tracker.order

        newOrder : Dict String (List String)
        newOrder =
            levels
                |> List.filterMap
                    (\level ->
                        let
                            wanted : List String
                            wanted =
                                Dict.get level desired |> Maybe.withDefault []

                            old : List String
                            old =
                                Dict.get level tracker.order |> Maybe.withDefault []

                            leaving : List ( Int, String )
                            leaving =
                                old
                                    |> List.indexedMap Tuple.pair
                                    |> List.filter (\( _, key ) -> not (List.member key wanted) && Dict.member key entries)

                            merged : List String
                            merged =
                                mergeOrder wanted leaving
                        in
                        if List.isEmpty merged then
                            Nothing

                        else
                            Just ( level, merged )
                    )
                |> Dict.fromList

        -- Per level: what stays, in its old and its new order.
        staying : List ( List String, List String )
        staying =
            levels
                |> List.map
                    (\level ->
                        let
                            wanted : List String
                            wanted =
                                Dict.get level desired |> Maybe.withDefault []

                            was : List String
                            was =
                                Dict.get level before |> Maybe.withDefault []
                        in
                        ( List.filter (\key -> List.member key wanted) was
                        , List.filter (\key -> List.member key was) wanted
                        )
                    )

        reordered : Bool
        reordered =
            List.any (\( was, now ) -> List.length was >= 2 && was /= now) staying

        changed : Tracker data
        changed =
            Tracker { tracker | entries = entries, order = newOrder }
    in
    if reordered && tracker.phase == Idle then
        ( case changed of
            Tracker t ->
                Tracker { t | phase = AwaitingOldRects, frozen = Just tracker.order }
        , UI.Flip.measureElementsCmd config.owner (domId config) (List.concatMap Tuple.first staying)
        )

    else
        ( changed, Cmd.none )


isLeaving : Dict String (Entry data) -> String -> Bool
isLeaving entries key =
    Dict.get key entries |> Maybe.map (.flip >> .removing) |> Maybe.withDefault False


update : Config -> Msg -> Tracker data -> ( Tracker data, Cmd Msg )
update config msg (Tracker tracker) =
    case msg of
        Animate animMsg ->
            let
                step : String -> Entry data -> ( Dict String (Entry data), List (Cmd Msg) ) -> ( Dict String (Entry data), List (Cmd Msg) )
                step key entry ( entries, cmds ) =
                    let
                        ( newFlip, flipCmd ) =
                            UI.Flip.animate animMsg entry.flip

                        ( newMove, moveCmd ) =
                            UI.Flip.moveAnimate animMsg entry.move
                    in
                    ( Dict.insert key { entry | flip = newFlip, move = newMove } entries, flipCmd :: moveCmd :: cmds )

                ( entries2, cmds2 ) =
                    Dict.foldl step ( Dict.empty, [] ) tracker.entries
            in
            ( Tracker { tracker | entries = entries2 }, Cmd.batch cmds2 )

        Removed key ->
            ( Tracker
                { tracker
                    | entries = Dict.remove key tracker.entries
                    , order = Dict.map (\_ keys -> List.filter ((/=) key) keys) tracker.order |> Dict.filter (\_ keys -> not (List.isEmpty keys))
                    , frozen = tracker.frozen |> Maybe.map (Dict.map (\_ keys -> List.filter ((/=) key) keys))
                }
            , Cmd.none
            )

        MoveSettled key ->
            ( Tracker
                { tracker
                    | entries =
                        Dict.update key (Maybe.map (\entry -> { entry | move = settled entry.move })) tracker.entries
                }
            , Cmd.none
            )

        GotMeasured payload ->
            case UI.Flip.measuredResults config.owner payload of
                Nothing ->
                    ( Tracker tracker, Cmd.none )

                Just results ->
                    case ( Decode.decodeValue UI.Flip.rectsDecoder results, tracker.phase ) of
                        ( Ok rects, AwaitingOldRects ) ->
                            -- Let the new order through, and measure once it has painted (Elm paints a changed model on the
                            -- next frame, so measuring at once would see the old layout twice).
                            ( Tracker { tracker | phase = AwaitingNewRects rects, frozen = Nothing }
                            , Task.attempt (\_ -> ReadyToMeasureNew) Dom.getViewport
                            )

                        ( Ok newRects, AwaitingNewRects oldRects ) ->
                            ( Tracker (startMoves oldRects newRects { tracker | phase = Idle }), Cmd.none )

                        _ ->
                            ( Tracker { tracker | phase = Idle, frozen = Nothing }, Cmd.none )

        ReadyToMeasureNew ->
            case tracker.phase of
                AwaitingNewRects oldRects ->
                    ( Tracker tracker, UI.Flip.measureElementsCmd config.owner (domId config) (Dict.keys oldRects) )

                _ ->
                    ( Tracker tracker, Cmd.none )


settled : UI.Flip.MoveState Msg -> UI.Flip.MoveState Msg
settled move =
    { move | moving = False }


{-| The "Invert" and "Play" of FLIP: starts each item that is somewhere else sliding from where it was. A nested item's
distance is measured against its parent's (see the module doc); one whose parent wasn't measured (it is new, or leaving)
doesn't slide -- it is moving with its parent's own fade, or not at all.
-}
startMoves :
    Dict String UI.Flip.Rect
    -> Dict String UI.Flip.Rect
    -> { r | entries : Dict String (Entry data) }
    -> { r | entries : Dict String (Entry data) }
startMoves oldRects newRects tracker =
    let
        shift : String -> Maybe ( Float, Float )
        shift key =
            Maybe.map2 (\old new -> ( old.x - new.x, old.y - new.y )) (Dict.get key oldRects) (Dict.get key newRects)

        slide : String -> Entry data -> Entry data
        slide key entry =
            let
                relative : Maybe ( Float, Float )
                relative =
                    case ( shift key, entry.item.parent ) of
                        ( Just own, Nothing ) ->
                            Just own

                        ( Just ( x, y ), Just parent ) ->
                            shift parent |> Maybe.map (\( px, py ) -> ( x - px, y - py ))

                        _ ->
                            Nothing
            in
            case relative of
                Just ( dx, dy ) ->
                    if abs dx < 0.5 && abs dy < 0.5 then
                        entry

                    else
                        { entry | move = UI.Flip.startMove (MoveSettled key) ( dx, dy ) entry.move }

                Nothing ->
                    entry
    in
    { tracker | entries = Dict.map slide tracker.entries }


subscriptions : Tracker data -> Sub Msg
subscriptions (Tracker tracker) =
    let
        entries : List (Entry data)
        entries =
            Dict.values tracker.entries
    in
    Sub.batch
        [ Animation.subscription Animate (List.map (.flip >> .style) entries ++ List.map (.move >> .style) entries)
        , if tracker.phase == Idle then
            Sub.none

          else
            Ports.elementsMeasured GotMeasured
        ]
