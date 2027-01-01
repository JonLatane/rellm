module Shared.Uploads exposing (Job, Model, Msg(..), Picked, filesDecoder, init, statusFor, subscriptions, update)

{-| The files on their way to a server's media (`Shared.MyMediaPanel` adds them and shows how they do). They are `Shared`'s, not the
panel's, so that a large one goes on while its reader closes the panel or moves to another page.

One file is sent at a time, the smallest first, so small files aren't stuck behind a big one. A large one goes in chunks; what is sent
when is `Shared.Uploads.Chunks`' to say. Every request gets its access token just before it is sent, since tokens last 15 minutes and a
large upload longer. Elm can't cut a `File`, so each is kept as the JS object it is too (`Picked.raw`), which `Ports.sliceFile` cuts.

-}

import File exposing (File)
import Grpc
import Http
import Json.Decode as Decode
import Json.Encode as Encode
import Ports
import Process
import Shared.AccountsPanel as AccountsPanel
import Shared.AccountsPanel.RellmAccounts as RellmAccounts
import Shared.AccountsPanel.RellmServers as RellmServers exposing (RellmServer)
import Shared.Uploads.Chunks as Chunks exposing (Step)
import Task


{-| A file the reader chose or dropped.
-}
type alias Picked =
    { file : File
    , raw : Decode.Value
    }


type alias Job =
    { host : String
    , userId : String
    , picked : Picked

    -- The media chooser it was picked in, if any (`MyMediaPanel.Model.opening`): only that one selects it once it is there.
    , chooser : Maybe Int
    }


type alias Current =
    { job : Job
    , step : Step
    , failures : Int

    -- How much of `step` is sent, 0 to 1.
    , sent : Float

    -- Names this attempt, so that whatever still comes back from an earlier one (or from an upload since canceled) is ignored.
    , attempt : Int

    -- Where to send the chunk being cut (`Ports.sliceFile`).
    , access : Maybe Access

    -- Our name for this upload, the same each time we ask to start it, so that the server doesn't start one twice when its answer is lost.
    , key : Maybe String
    }


type alias Access =
    { server : RellmServer, token : String }


type alias Model =
    { current : Maybe Current
    , pending : List Job

    -- The batch's bytes, for the overall meter.
    , totalBytes : Int
    , doneBytes : Int
    , failure : Maybe { job : Job, reason : String }
    , attempts : Int

    -- Random for each page load (`public/index.html`), which makes `Current.key` ours alone, also among an account's tabs and devices.
    , pageId : String
    }


type Msg
    = Add { host : String, userId : String, chooser : Maybe Int } (List Picked)
    | GotCredentials Int (Result Grpc.Error ( Maybe AccountsPanel.Msg, ( RellmServer, String ) ))
    | GotSlice Decode.Value
    | Progressed Http.Progress
    | GotAnswer Int Chunks.Answer
    | RetryDue Int
      -- Only the file on its way; those waiting go on.
    | CancelClicked
      -- This host's waiting files.
    | CancelWaitingClicked String
    | Canceled
      -- A file is in `host`'s media, under this ID. The one message of these that pages hear of (`Shared.notifiesPages`).
    | Finished { host : String, userId : String, chooser : Maybe Int } String


init : Decode.Value -> Model
init flags =
    { current = Nothing
    , pending = []
    , totalBytes = 0
    , doneBytes = 0
    , failure = Nothing
    , attempts = 0
    , pageId = Decode.decodeValue (Decode.field "pageId" Decode.string) flags |> Result.withDefault ""
    }


{-| What to show about `host`'s uploads.
-}
statusFor :
    String
    -> Model
    ->
        { uploading : Maybe { name : String, fraction : Float, overall : Maybe { fraction : Float, waiting : Int }, canCancel : Bool }

        -- Of this host's files, also while another host's is on its way.
        , waitingHere : Int
        , failure : Maybe { name : String, reason : String }
        }
statusFor host model =
    { uploading =
        model.current
            |> ofHost (.job >> .host) host
            |> Maybe.map
                (\current ->
                    let
                        bytes : Int
                        bytes =
                            File.size current.job.picked.file

                        fraction : Float
                        fraction =
                            Chunks.fraction current.step bytes current.sent
                    in
                    { name = File.name current.job.picked.file
                    , fraction = fraction
                    , overall =
                        if (List.isEmpty model.pending && model.doneBytes == 0) || model.totalBytes <= 0 then
                            Nothing

                        else
                            Just
                                { fraction = (toFloat model.doneBytes + fraction * toFloat bytes) / toFloat model.totalBytes
                                , waiting = List.length model.pending
                                }
                    , canCancel = not (isCommitted current)
                    }
                )
    , waitingHere = List.length (List.filter (\job -> job.host == host) model.pending)
    , failure =
        model.failure
            |> ofHost (.job >> .host) host
            |> Maybe.map (\{ job, reason } -> { name = File.name job.picked.file, reason = reason })
    }


ofHost : (a -> String) -> String -> Maybe a -> Maybe a
ofHost hostOf host =
    Maybe.andThen
        (\item ->
            if hostOf item == host then
                Just item

            else
                Nothing
        )


{-| A file input's or a drop's `FileList`.
-}
filesDecoder : Decode.Decoder (List Picked)
filesDecoder =
    Decode.list (Decode.map2 Picked File.decoder Decode.value)


subscriptions : Model -> Sub Msg
subscriptions model =
    case model.current of
        Just _ ->
            Sub.batch [ Http.track tracker Progressed, Ports.fileSliced GotSlice ]

        Nothing ->
            Sub.none


update : AccountsPanel.Model -> Msg -> Model -> ( Model, Cmd Msg, Maybe AccountsPanel.Msg )
update accounts msg model =
    let
        keep : ( Model, Cmd Msg, Maybe AccountsPanel.Msg )
        keep =
            ( model, Cmd.none, Nothing )

        ifCurrent : Int -> (Current -> ( Model, Cmd Msg, Maybe AccountsPanel.Msg )) -> ( Model, Cmd Msg, Maybe AccountsPanel.Msg )
        ifCurrent attempt handle =
            case model.current of
                Just current ->
                    if current.attempt == attempt then
                        handle current

                    else
                        keep

                Nothing ->
                    keep
    in
    case msg of
        Add { host, userId, chooser } files ->
            if List.isEmpty files then
                keep

            else
                let
                    isNewBatch : Bool
                    isNewBatch =
                        model.current == Nothing

                    addedBytes : Int
                    addedBytes =
                        List.sum (List.map (.file >> File.size) files)
                in
                { model
                    | pending = model.pending ++ List.map (\picked -> { host = host, userId = userId, picked = picked, chooser = chooser }) files
                    , failure = Nothing
                    , totalBytes =
                        if isNewBatch then
                            addedBytes

                        else
                            model.totalBytes + addedBytes
                    , doneBytes =
                        if isNewBatch then
                            0

                        else
                            model.doneBytes
                }
                    |> takeNext accounts

        GotCredentials attempt result ->
            ifCurrent attempt
                (\current ->
                    case result of
                        Ok ( accountsMsg, ( server, token ) ) ->
                            let
                                access : Access
                                access =
                                    { server = server, token = token }

                                ready : Current
                                ready =
                                    { current
                                        | access = Just access
                                        , key = Just (Maybe.withDefault (model.pageId ++ "-" ++ String.fromInt attempt) current.key)
                                    }
                            in
                            ( { model | current = Just ready }, send access ready, accountsMsg )

                        Err Grpc.NetworkError ->
                            afterAnswer accounts Chunks.Unanswered current model

                        Err Grpc.Timeout ->
                            afterAnswer accounts Chunks.Unanswered current model

                        Err error ->
                            fail (AccountsPanel.grpcErrorToString error) current model
                )

        GotSlice value ->
            case Decode.decodeValue (Decode.map2 Tuple.pair (Decode.field "attempt" Decode.int) (Decode.field "slice" File.decoder)) value of
                Ok ( attempt, slice ) ->
                    ifCurrent attempt
                        (\current ->
                            case current.access of
                                Just access ->
                                    ( model, request access current (Http.fileBody slice), Nothing )

                                Nothing ->
                                    keep
                        )

                Err _ ->
                    keep

        Progressed progress ->
            case ( model.current, progress ) of
                ( Just current, Http.Sending { sent, size } ) ->
                    if size == 0 then
                        keep

                    else
                        ( { model | current = Just { current | sent = toFloat sent / toFloat size } }, Cmd.none, Nothing )

                _ ->
                    keep

        GotAnswer attempt answer ->
            ifCurrent attempt (\current -> afterAnswer accounts answer current model)

        RetryDue attempt ->
            ifCurrent attempt (\current -> attemptStep accounts current model)

        CancelClicked ->
            case model.current of
                Just current ->
                    if isCommitted current then
                        -- Too late: the server goes on with it.
                        keep

                    else
                        let
                            ( next, cmd, accountsMsg ) =
                                { model | current = Nothing, totalBytes = model.totalBytes - File.size current.job.picked.file }
                                    |> takeNext accounts
                        in
                        ( next, Cmd.batch [ Http.cancel tracker, cancelOnServer accounts current, cmd ], accountsMsg )

                Nothing ->
                    keep

        CancelWaitingClicked host ->
            let
                ( dropped, kept ) =
                    List.partition (\job -> job.host == host) model.pending
            in
            ( { model | pending = kept, totalBytes = model.totalBytes - List.sum (List.map (.picked >> .file >> File.size) dropped) }
            , Cmd.none
            , Nothing
            )

        Canceled ->
            keep

        Finished _ _ ->
            keep


{-| Whether the server has the whole file by now, and makes it media whatever we do.
-}
isCommitted : Current -> Bool
isCommitted current =
    case current.step of
        Chunks.Finish _ ->
            True

        Chunks.Whole ->
            current.sent >= 1

        _ ->
            False


{-| Starts the smallest waiting file, unless one is under way.
-}
takeNext : AccountsPanel.Model -> Model -> ( Model, Cmd Msg, Maybe AccountsPanel.Msg )
takeNext accounts model =
    case ( model.current, List.sortBy (.picked >> .file >> File.size) model.pending ) of
        ( Nothing, smallest :: rest ) ->
            attemptStep accounts
                { job = smallest
                , step = Chunks.firstStep (File.size smallest.picked.file)
                , failures = 0
                , sent = 0
                , attempt = 0
                , access = Nothing
                , key = Nothing
                }
                { model | pending = rest }

        _ ->
            ( model, Cmd.none, Nothing )


{-| (Re)starts `current`'s step, beginning with a usable access token.
-}
attemptStep : AccountsPanel.Model -> Current -> Model -> ( Model, Cmd Msg, Maybe AccountsPanel.Msg )
attemptStep accounts current model =
    if isSignedIn accounts current.job then
        let
            attempt : Int
            attempt =
                model.attempts + 1
        in
        ( { model | current = Just { current | attempt = attempt, sent = 0, access = Nothing }, attempts = attempt }
        , credentials accounts current.job |> Task.attempt (GotCredentials attempt)
        , Nothing
        )

    else
        fail "You're not signed in on that server." current model


isSignedIn : AccountsPanel.Model -> Job -> Bool
isSignedIn accounts job =
    (RellmServers.rellmServerForHost accounts.servers job.host |> Maybe.map .enabled |> Maybe.withDefault False)
        && (RellmAccounts.enabledRellmAccountForServer accounts.accounts job.host |> Maybe.map .userId)
        == Just job.userId


credentials : AccountsPanel.Model -> Job -> Task.Task Grpc.Error ( Maybe AccountsPanel.Msg, ( RellmServer, String ) )
credentials accounts job =
    AccountsPanel.performWithAccountServer accounts ( Just job.userId, job.host ) (\server token -> Task.succeed ( server, token ))


{-| A chunk is cut first (`GotSlice`); everything else is sent at once.
-}
send : Access -> Current -> Cmd Msg
send access current =
    case current.step of
        Chunks.Whole ->
            request access current (Http.fileBody current.job.picked.file)

        Chunks.Chunk started number ->
            let
                ( from, to ) =
                    Chunks.range started (File.size current.job.picked.file) number
            in
            Ports.sliceFile
                (Encode.object
                    [ ( "attempt", Encode.int current.attempt )
                    , ( "file", current.job.picked.raw )
                    , ( "from", Encode.int from )
                    , ( "to", Encode.int to )
                    ]
                )

        _ ->
            request access current Http.emptyBody


request : Access -> Current -> Http.Body -> Cmd Msg
request access current body =
    let
        file : File
        file =
            current.job.picked.file

        aboutTheFile : List Http.Header
        aboutTheFile =
            case current.step of
                Chunks.Whole ->
                    [ Http.header "Filename" (File.name file) ]

                Chunks.Start ->
                    [ Http.header "Filename" (File.name file)
                    , Http.header "Upload-Length" (String.fromInt (File.size file))
                    , Http.header "Upload-Key" (Maybe.withDefault "" current.key)
                    , Http.header "Content-Type" (mimeOf file)
                    ]

                _ ->
                    []
    in
    post access (Chunks.path current.step) aboutTheFile body (GotAnswer current.attempt)


mimeOf : File -> String
mimeOf file =
    if File.mime file == "" then
        "application/octet-stream"

    else
        File.mime file


post : Access -> String -> List Http.Header -> Http.Body -> (Chunks.Answer -> Msg) -> Cmd Msg
post { server, token } path headers body toMsg =
    case RellmServers.connectionOf server of
        -- (`performWithAccountServer` only ever resolves to a connected server.)
        Nothing ->
            Task.perform toMsg (Task.succeed Chunks.Unanswered)

        Just connection ->
            Http.request
                { method = "POST"
                , headers = Http.header "Authorization" token :: headers
                , url = RellmServers.mediaBaseUrl connection ++ path
                , body = body
                , expect = Http.expectStringResponse (Result.withDefault Chunks.Unanswered >> toMsg) (toAnswer >> Ok)
                , timeout = Nothing
                , tracker = Just tracker
                }


toAnswer : Http.Response String -> Chunks.Answer
toAnswer response =
    case response of
        Http.BadStatus_ metadata body ->
            Chunks.Answered metadata.statusCode body

        Http.GoodStatus_ metadata body ->
            Chunks.Answered metadata.statusCode body

        _ ->
            Chunks.Unanswered


afterAnswer : AccountsPanel.Model -> Chunks.Answer -> Current -> Model -> ( Model, Cmd Msg, Maybe AccountsPanel.Msg )
afterAnswer accounts answer current model =
    case Chunks.next (File.size current.job.picked.file) current.step current.failures answer of
        Chunks.Go step ->
            attemptStep accounts { current | step = step, failures = 0 } model

        Chunks.Again { after, counts } ->
            ( { model
                | current =
                    Just
                        { current
                            | sent = 0
                            , failures =
                                if counts then
                                    current.failures + 1

                                else
                                    current.failures
                        }
              }
            , Process.sleep after |> Task.perform (\_ -> RetryDue current.attempt)
            , Nothing
            )

        Chunks.Done mediaId ->
            let
                ( nextModel, nextCmd, accountsMsg ) =
                    takeNext accounts
                        { model | current = Nothing, doneBytes = model.doneBytes + File.size current.job.picked.file }
            in
            ( nextModel
            , Cmd.batch
                [ Task.perform (Finished { host = current.job.host, userId = current.job.userId, chooser = current.job.chooser }) (Task.succeed mediaId)
                , nextCmd
                ]
            , accountsMsg
            )

        Chunks.Failed reason ->
            fail reason current model


{-| What the server already has of a failed upload, it sweeps away by itself.
-}
fail : String -> Current -> Model -> ( Model, Cmd Msg, Maybe AccountsPanel.Msg )
fail reason current model =
    ( { model | current = Nothing, pending = [], failure = Just { job = current.job, reason = reason } }, Cmd.none, Nothing )


{-| Lets the server drop what it has of a canceled upload. Best effort: it sweeps up by itself in the end.
-}
cancelOnServer : AccountsPanel.Model -> Current -> Cmd Msg
cancelOnServer accounts current =
    let
        cancel : Chunks.Started -> Cmd Msg
        cancel { uploadId } =
            credentials accounts current.job
                |> Task.andThen
                    (\( _, ( server, token ) ) ->
                        case RellmServers.connectionOf server of
                            Just connection ->
                                Http.task
                                    { method = "POST"
                                    , headers = [ Http.header "Authorization" token ]
                                    , url = RellmServers.mediaBaseUrl connection ++ "/media/uploads/" ++ uploadId ++ "/cancel"
                                    , body = Http.emptyBody
                                    , resolver = Http.stringResolver (\_ -> Ok ())
                                    , timeout = Just 30000
                                    }

                            Nothing ->
                                Task.succeed ()
                    )
                |> Task.attempt (\_ -> Canceled)
    in
    case current.step of
        Chunks.Chunk started _ ->
            cancel started

        _ ->
            Cmd.none


tracker : String
tracker =
    "media-upload"
