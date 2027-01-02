module Shared.InboxStreams exposing
    ( Model
    , Msg(..)
    , Update
    , backoffMillis
    , init
    , refreshing
    , subscriptions
    , sync
    , update
    )

{-| One `Rellm.StreamInbox` stream per signed-in account, kept in `Shared`: everything the Messages nav panel and
the `/messages` page show -- messages, tags, the user's subscriptions and, for admins, every subscription awaiting
fulfillment -- arrives on it and is reduced into `Shared.Inbox`. Nothing polls and nothing reloads on a page
change; the pages are handed the current `Shared.Inbox.Model` whenever it changes.

**Protocol** (see `StreamInbox` in `protos/rellm.proto` and `public/rellm-inbox-stream.js`): the first frame is a
whole snapshot -- or, when this tab already holds data from an earlier connection (`Stream.cursor`) and the server
still has what was missed, just those changes. Every frame carries the server-clock `cursor` to resume from. The
server also ends a stream when the session's tokens run out, and sends a frame every ~25 s so a dead connection
is noticed.

**Reconnecting** (`Closed`): a stream that got somewhere (it delivered a frame) is reopened at once -- a clean end,
a lost network and an expired token are all just "open another, resuming from `cursor`" (the token is refreshed by
`AccountsPanel.performWithAccountServer`; if that fails, it is a failed attempt like any other). One that never got
anywhere backs off 1 s, 2 s, 4 s ... up to 30 s (`backoffMillis`, with a little deterministic jitter so the tabs
of one deployment don't all return in the same instant). `ResourceExhausted` (too many streams for the user) waits
a minute. A server that doesn't know `StreamInbox` (gRPC `Unimplemented`, or an HTTP 404/405/501) is marked
`Unsupported` and left alone.

**Hidden tabs**: after 60 s hidden every stream is closed (`Paused`, keeping its data and cursor), and reopened,
resuming, the moment the tab is visible again. A glance at another tab never costs a reconnect.

A generation number goes with every connection attempt, and everything that comes back from one (its token, its
frames, its end, its retry timer) is checked against the stream's current generation, so a stale answer can never
touch a newer connection.

-}

import Base64
import Dict exposing (Dict)
import Grpc
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Process
import Proto.Google.Protobuf
import Proto.Rellm.Rellm as Rellm
import Proto.Rellm exposing (InboxFrame, defaultStreamInboxRequest)
import Protobuf.Decode
import Protobuf.Encode
import Ports
import Shared.AccountsPanel as AccountsPanel
import Shared.AccountsPanel.RellmAccounts as RellmAccounts
import Shared.AccountsPanel.RellmServers as RellmServers
import Shared.Inbox as Inbox
import Task


type alias Timestamp =
    Proto.Google.Protobuf.Timestamp


type Status
    = -- Asked for a token or waiting on the server's first frame.
      Connecting
    | Live
      -- Between connections, until the retry timer for this generation fires.
    | Waiting
      -- Closed on purpose (the tab was hidden for a while); reopened when visible.
    | Paused
      -- The server doesn't have `StreamInbox`.
    | Unsupported


type alias Stream =
    { status : Status
    , generation : Int

    -- Where to resume from (the last frame's cursor), if this tab has anything of the account's to resume.
    , cursor : Maybe Timestamp

    -- Consecutive connections that delivered nothing (drives `backoffMillis`).
    , failures : Int

    -- Whether the connection of the current `generation` has delivered a frame.
    , gotFrame : Bool
    , resuming : Bool

    -- The last connection ended `Unauthenticated`: the server doesn't honor the token this tab thinks is good (signed out
    -- elsewhere, a permission or clock quirk). The next attempt checks the token with a cheap request first, which refreshes
    -- it (`performWithRellmAccountNotifying`) when the server rejects it, rather than reusing it until it looks expired.
    , unauthenticated : Bool
    }


type alias Model =
    { inbox : Inbox.Model
    , streams : Dict String Stream
    , visible : Bool

    -- Bumped whenever visibility flips, so a stale "hidden for a minute" timer can be told from the live one.
    , visibilityGeneration : Int
    }


type Msg
    = GotConnection String Int (Result Grpc.Error ( Maybe AccountsPanel.Msg, { url : String, token : String } ))
    | GotStreamEvent Encode.Value
    | RetryElapsed String Int
    | VisibilityChanged Bool
    | HiddenTooLong Int


{-| What a `Msg` leaves for `Shared` to do: the new model, commands, an `AccountsPanel.Msg` to forward (a token
refresh to store) and whether `Shared.Inbox` changed (so the pages need the new data).
-}
type alias Update =
    { model : Model
    , cmd : Cmd Msg
    , accountsMsg : Maybe AccountsPanel.Msg
    , inboxChanged : Bool
    }


init : Model
init =
    { inbox = Inbox.empty
    , streams = Dict.empty
    , visible = True
    , visibilityGeneration = 0
    }


subscriptions : Sub Msg
subscriptions =
    Sub.batch
        [ Ports.inboxStreamEvent GotStreamEvent
        , Ports.pageVisibilityChanged VisibilityChanged
        ]


{-| The nav button's one refresh indicator: some account's stream is (re)connecting and hasn't delivered anything yet.
-}
refreshing : Model -> Bool
refreshing model =
    model.streams
        |> Dict.values
        |> List.any (\stream -> stream.status == Connecting)


{-| How long to wait before connection attempt number `failures` (0 = the first retry) for the stream
`generation`: doubles from a second to a half-minute cap, stretched by up to 20% (derived from `generation`, so
it is deterministic and two streams don't line up).
-}
backoffMillis : Int -> Int -> Float
backoffMillis failures generation =
    let
        base : Float
        base =
            min 30000 (1000 * toFloat (2 ^ min 5 failures))

        jitter : Float
        jitter =
            toFloat (modBy 21 (generation * 7919)) / 100
    in
    base * (1 + jitter)


{-| Makes the open streams match the signed-in accounts: opens one for each enabled, connected account that has
none, closes (and forgets the data of) those whose account is gone. Called by `Shared` whenever accounts or
their connections change; harmless to call any time.
-}
sync : AccountsPanel.Model -> Model -> Update
sync accountsPanelModel model =
    let
        wanted : Dict String RellmAccounts.RellmAccount
        wanted =
            AccountsPanel.enabledAccounts accountsPanelModel
                |> List.filter (\account -> RellmServers.knownConnectedRellmServer accountsPanelModel.servers account.server /= Nothing)
                |> List.map (\account -> ( RellmAccounts.rellmAccountId account, account ))
                |> Dict.fromList

        gone : List String
        gone =
            Dict.keys model.streams |> List.filter (\id -> not (Dict.member id wanted))

        kept : Model
        kept =
            { model
                | streams = List.foldl Dict.remove model.streams gone
                , inbox = List.foldl Dict.remove model.inbox gone
            }

        ( opened, openCmds ) =
            Dict.foldl
                (\id account ( accModel, cmds ) ->
                    if Dict.member id accModel.streams || not accModel.visible then
                        ( accModel, cmds )

                    else
                        let
                            ( withStream, cmd ) =
                                connect accountsPanelModel id account accModel
                        in
                        ( withStream, cmd :: cmds )
                )
                ( kept, [] )
                wanted
    in
    { model = opened
    , cmd = Cmd.batch (List.map Ports.closeInboxStream gone ++ openCmds)
    , accountsMsg = Nothing
    , inboxChanged = not (List.isEmpty gone)
    }


{-| Starts connection attempt number `generation + 1` for the account: gets a fresh access token first.
-}
connect : AccountsPanel.Model -> String -> RellmAccounts.RellmAccount -> Model -> ( Model, Cmd Msg )
connect accountsPanelModel id account model =
    let
        previous : Maybe Stream
        previous =
            Dict.get id model.streams

        generation : Int
        generation =
            1 + (previous |> Maybe.map .generation |> Maybe.withDefault 0)

        stream : Stream
        stream =
            { status = Connecting
            , generation = generation
            , cursor = previous |> Maybe.andThen .cursor
            , failures = previous |> Maybe.map .failures |> Maybe.withDefault 0
            , gotFrame = False
            , resuming = False
            , unauthenticated = False
            }

        verify : Bool
        verify =
            previous |> Maybe.map .unauthenticated |> Maybe.withDefault False
    in
    ( { model | streams = Dict.insert id stream model.streams }
    , AccountsPanel.performWithAccountServer
        accountsPanelModel
        ( Just account.userId, account.server )
        (\server token ->
            let
                url : String
                url =
                    RellmServers.rellmServerUrl server
            in
            if verify then
                Grpc.new Rellm.getCurrentUser {}
                    |> Grpc.setHost url
                    |> RellmServers.withAccessToken (Just token)
                    |> Grpc.toTask
                    |> Task.map (\_ -> { url = url, token = token })

            else
                Task.succeed { url = url, token = token }
        )
        |> Task.attempt (GotConnection id generation)
    )


update : AccountsPanel.Model -> Msg -> Model -> Update
update accountsPanelModel msg model =
    case msg of
        GotConnection id generation (Ok ( maybeAccountsMsg, { url, token } )) ->
            case Dict.get id model.streams of
                Just stream ->
                    if stream.generation == generation && stream.status == Connecting then
                        let
                            -- Resuming only makes sense if this tab still holds that account's data.
                            cursor : Maybe Timestamp
                            cursor =
                                if Dict.member id model.inbox then
                                    stream.cursor

                                else
                                    Nothing
                        in
                        { model = { model | streams = Dict.insert id { stream | resuming = cursor /= Nothing } model.streams }
                        , cmd = Ports.openInboxStream (openArgs id generation url token cursor)
                        , accountsMsg = maybeAccountsMsg
                        , inboxChanged = False
                        }

                    else
                        unchanged model maybeAccountsMsg

                Nothing ->
                    unchanged model maybeAccountsMsg

        GotConnection id generation (Err _) ->
            case Dict.get id model.streams of
                Just stream ->
                    if stream.generation == generation then
                        scheduleRetry id { stream | failures = stream.failures + 1 } model

                    else
                        unchanged model Nothing

                Nothing ->
                    unchanged model Nothing

        GotStreamEvent value ->
            case Decode.decodeValue streamEventDecoder value of
                Ok event ->
                    gotStreamEvent accountsPanelModel event model

                Err _ ->
                    unchanged model Nothing

        RetryElapsed id generation ->
            case ( Dict.get id model.streams, accountFor accountsPanelModel id ) of
                ( Just stream, Just account ) ->
                    if stream.generation == generation && stream.status == Waiting then
                        if model.visible then
                            let
                                ( newModel, cmd ) =
                                    connect accountsPanelModel id account model
                            in
                            { model = newModel, cmd = cmd, accountsMsg = Nothing, inboxChanged = False }

                        else
                            { model = { model | streams = Dict.insert id { stream | status = Paused } model.streams }
                            , cmd = Cmd.none
                            , accountsMsg = Nothing
                            , inboxChanged = False
                            }

                    else
                        unchanged model Nothing

                _ ->
                    unchanged model Nothing

        VisibilityChanged True ->
            let
                shown : Model
                shown =
                    { model | visible = True, visibilityGeneration = model.visibilityGeneration + 1 }

                ( reopened, cmds ) =
                    Dict.foldl
                        (\id stream ( accModel, acc ) ->
                            case ( stream.status, accountFor accountsPanelModel id ) of
                                ( Paused, Just account ) ->
                                    let
                                        ( newModel, cmd ) =
                                            connect accountsPanelModel id account accModel
                                    in
                                    ( newModel, cmd :: acc )

                                _ ->
                                    ( accModel, acc )
                        )
                        ( shown, [] )
                        shown.streams

                opened : Update
                opened =
                    sync accountsPanelModel reopened
            in
            { opened | cmd = Cmd.batch (opened.cmd :: cmds) }

        VisibilityChanged False ->
            let
                hidden : Model
                hidden =
                    { model | visible = False, visibilityGeneration = model.visibilityGeneration + 1 }
            in
            { model = hidden
            , cmd = Process.sleep hiddenGraceMillis |> Task.perform (\_ -> HiddenTooLong hidden.visibilityGeneration)
            , accountsMsg = Nothing
            , inboxChanged = False
            }

        HiddenTooLong generation ->
            if generation == model.visibilityGeneration && not model.visible then
                { model =
                    { model
                        | streams =
                            Dict.map
                                (\_ stream ->
                                    if stream.status == Unsupported then
                                        stream

                                    else
                                        { stream | status = Paused }
                                )
                                model.streams
                    }
                , cmd = Ports.closeInboxStream ""
                , accountsMsg = Nothing
                , inboxChanged = False
                }

            else
                unchanged model Nothing


{-| How long a tab may stay hidden before its streams are closed.
-}
hiddenGraceMillis : Float
hiddenGraceMillis =
    60000


unchanged : Model -> Maybe AccountsPanel.Msg -> Update
unchanged model accountsMsg =
    { model = model, cmd = Cmd.none, accountsMsg = accountsMsg, inboxChanged = False }


accountFor : AccountsPanel.Model -> String -> Maybe RellmAccounts.RellmAccount
accountFor accountsPanelModel id =
    AccountsPanel.enabledAccounts accountsPanelModel
        |> List.filter (\account -> RellmAccounts.rellmAccountId account == id)
        |> List.head


scheduleRetry : String -> Stream -> Model -> Update
scheduleRetry id stream model =
    { model = { model | streams = Dict.insert id { stream | status = Waiting } model.streams }
    , cmd =
        Process.sleep (backoffMillis (stream.failures - 1) stream.generation)
            |> Task.perform (\_ -> RetryElapsed id stream.generation)
    , accountsMsg = Nothing
    , inboxChanged = False
    }



-- STREAM EVENTS


type StreamEvent
    = Opened
    | Frame String
    | Ended { status : Maybe Int, reason : String }


type alias Tagged =
    { key : String, generation : Int, event : StreamEvent }


streamEventDecoder : Decoder Tagged
streamEventDecoder =
    Decode.map3 Tagged
        (Decode.field "key" Decode.string)
        (Decode.field "generation" Decode.int)
        (Decode.field "type" Decode.string
            |> Decode.andThen
                (\kind ->
                    case kind of
                        "open" ->
                            Decode.succeed Opened

                        "frame" ->
                            Decode.map Frame (Decode.field "data" Decode.string)

                        "end" ->
                            Decode.map2 (\status reason -> Ended { status = status, reason = reason })
                                (Decode.field "status" (Decode.nullable Decode.int))
                                (Decode.field "reason" Decode.string)

                        other ->
                            Decode.fail ("unknown inbox stream event " ++ other)
                )
        )


gotStreamEvent : AccountsPanel.Model -> Tagged -> Model -> Update
gotStreamEvent accountsPanelModel { key, generation, event } model =
    case Dict.get key model.streams of
        Just stream ->
            if stream.generation /= generation then
                unchanged model Nothing

            else
                case event of
                    Opened ->
                        -- A resume has nothing to wait for (an empty replay sends nothing); a snapshot is still coming.
                        { model = { model | streams = Dict.insert key (openedStream stream) model.streams }
                        , cmd = Cmd.none
                        , accountsMsg = Nothing
                        , inboxChanged = False
                        }

                    Frame data ->
                        case decodeFrame data of
                            Just frame ->
                                gotFrame key stream frame model

                            Nothing ->
                                -- Undecodable: treat the connection as bad rather than carrying on with a gap.
                                closeAndRetry key stream model

                    Ended outcome ->
                        ended accountsPanelModel key stream outcome model

        Nothing ->
            unchanged model Nothing


openedStream : Stream -> Stream
openedStream stream =
    if stream.resuming then
        { stream | status = Live }

    else
        stream


gotFrame : String -> Stream -> InboxFrame -> Model -> Update
gotFrame key stream frame model =
    let
        ( inbox, changed ) =
            case ( frame.snapshot, frame.event ) of
                ( Just snapshot, _ ) ->
                    ( Inbox.applySnapshot key snapshot model.inbox, True )

                ( Nothing, Just event ) ->
                    ( Inbox.applyEvent key event model.inbox, True )

                ( Nothing, Nothing ) ->
                    -- A heartbeat: only the cursor moves.
                    ( model.inbox, False )

        newStream : Stream
        newStream =
            { stream
                | status = Live
                , cursor = frame.cursor |> Maybe.map Just |> Maybe.withDefault stream.cursor
                , gotFrame = True
                , failures = 0
            }
    in
    { model = { model | inbox = inbox, streams = Dict.insert key newStream model.streams }
    , cmd = Cmd.none
    , accountsMsg = Nothing
    , inboxChanged = changed
    }


{-| The connection is over (the server ended it, or it failed): decide what happens next. See the module doc.
-}
ended : AccountsPanel.Model -> String -> Stream -> { status : Maybe Int, reason : String } -> Model -> Update
ended accountsPanelModel key streamBefore { status, reason } model =
    let
        stream : Stream
        stream =
            { streamBefore | unauthenticated = status == Just 16 }

        unimplemented : Bool
        unimplemented =
            -- gRPC `Unimplemented` (12), or an HTTP 404/405/501 (`public/rellm-inbox-stream.js` reports those with
            -- no status and `http-<code>` as the reason).
            status == Just 12 || List.member reason [ "http-404", "http-405", "http-501" ]
    in
    if unimplemented then
        { model = { model | streams = Dict.insert key { stream | status = Unsupported } model.streams }
        , cmd = Cmd.none
        , accountsMsg = Nothing
        , inboxChanged = False
        }

    else if status == Just 8 then
        -- `ResourceExhausted`: too many streams for the user; try again in a minute.
        waitThen 60000 key stream model

    else if stream.gotFrame then
        -- It got somewhere: just open another, resuming.
        case accountFor accountsPanelModel key of
            Just account ->
                if model.visible then
                    let
                        ( newModel, cmd ) =
                            connect accountsPanelModel key account { model | streams = Dict.insert key { stream | status = Waiting } model.streams }
                    in
                    { model = newModel, cmd = cmd, accountsMsg = Nothing, inboxChanged = False }

                else
                    { model = { model | streams = Dict.insert key { stream | status = Paused } model.streams }
                    , cmd = Cmd.none
                    , accountsMsg = Nothing
                    , inboxChanged = False
                    }

            Nothing ->
                unchanged model Nothing

    else
        scheduleRetry key { stream | failures = stream.failures + 1 } model


waitThen : Float -> String -> Stream -> Model -> Update
waitThen millis key stream model =
    { model = { model | streams = Dict.insert key { stream | status = Waiting } model.streams }
    , cmd = Process.sleep millis |> Task.perform (\_ -> RetryElapsed key stream.generation)
    , accountsMsg = Nothing
    , inboxChanged = False
    }


closeAndRetry : String -> Stream -> Model -> Update
closeAndRetry key stream model =
    let
        retry : Update
        retry =
            scheduleRetry key { stream | failures = stream.failures + 1, cursor = Nothing } model
    in
    { retry | cmd = Cmd.batch [ Ports.closeInboxStream key, retry.cmd ] }



-- WIRE


openArgs : String -> Int -> String -> String -> Maybe Timestamp -> Encode.Value
openArgs key generation url token cursor =
    Encode.object
        [ ( "key", Encode.string key )
        , ( "generation", Encode.int generation )
        , ( "url", Encode.string url )
        , ( "token", Encode.string token )
        , ( "request"
          , { defaultStreamInboxRequest | resumeFrom = cursor }
                |> Proto.Rellm.encodeStreamInboxRequest
                |> Protobuf.Encode.encode
                |> Base64.fromBytes
                |> Maybe.withDefault ""
                |> Encode.string
          )
        ]


decodeFrame : String -> Maybe InboxFrame
decodeFrame data =
    Base64.toBytes data
        |> Maybe.andThen (Protobuf.Decode.decode Proto.Rellm.decodeInboxFrame)
