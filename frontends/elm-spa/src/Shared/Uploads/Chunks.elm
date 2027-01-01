module Shared.Uploads.Chunks exposing (Answer(..), Next(..), Started, Step(..), firstStep, fraction, next, path, range)

{-| The rules of uploading a file in chunks (`protos/rellm.proto`, _HTTP-based media endpoints_): what is sent, in which order, and
what follows from each answer. `Shared.Uploads` does the sending. The native apps' `ChunkedUpload` are its twins: keep the three, and
their tests, in step.
-}

import Json.Decode as Decode


{-| What the server said about an upload it started.
-}
type alias Started =
    { uploadId : String
    , chunkBytes : Int
    , chunkCount : Int
    }


type Step
    = -- The file in one request (`POST /media`).
      Whole
    | Start
    | Chunk Started Int
    | Finish Started


type Answer
    = Answered Int String
      -- No answer: the connection failed.
    | Unanswered


type Next
    = Go Step
      -- The same step again, after so many milliseconds. `counts`: whether it was a failure (as opposed to "still working on it").
    | Again { after : Float, counts : Bool }
    | Done String
    | Failed String


{-| Files up to this size go in one request, as they always have. Larger ones may not get through a CDN that way.
-}
wholeFileBytes : Int
wholeFileBytes =
    32 * 1024 * 1024


{-| The most a server takes in one request.
-}
singleRequestBytes : Int
singleRequestBytes =
    250 * 1024 * 1024


{-| How many failures in a row end an upload: with the pauses between them, about two minutes without a connection.
-}
maxFailures : Int
maxFailures =
    8


firstStep : Int -> Step
firstStep fileBytes =
    if fileBytes > wholeFileBytes then
        Start

    else
        Whole


startedDecoder : Decode.Decoder Started
startedDecoder =
    Decode.map3 Started
        (Decode.field "upload_id" Decode.string)
        (Decode.field "chunk_bytes" Decode.int)
        (Decode.field "chunk_count" Decode.int)
        |> Decode.andThen
            (\started ->
                if started.chunkBytes > 0 && started.chunkCount > 0 then
                    Decode.succeed started

                else
                    Decode.fail "not an upload"
            )


{-| Where chunk `number` (from 1) starts and ends in the file.
-}
range : Started -> Int -> Int -> ( Int, Int )
range started fileBytes number =
    ( (number - 1) * started.chunkBytes, min fileBytes (number * started.chunkBytes) )


path : Step -> String
path step =
    case step of
        Whole ->
            "/media"

        Start ->
            "/media/uploads"

        Chunk { uploadId } number ->
            "/media/uploads/" ++ uploadId ++ "/chunks/" ++ String.fromInt number

        Finish { uploadId } ->
            "/media/uploads/" ++ uploadId ++ "/finish"


{-| How much of the file is there, 0 to 1, when `sent` (0 to 1) of the current step is.
-}
fraction : Step -> Int -> Float -> Float
fraction step fileBytes sent =
    case step of
        Whole ->
            sent

        Start ->
            0

        Chunk started number ->
            if fileBytes <= 0 then
                0

            else
                let
                    ( from, to ) =
                        range started fileBytes number
                in
                (toFloat from + sent * toFloat (to - from)) / toFloat fileBytes

        Finish _ ->
            1


{-| What to do about the answer to `step`, after `failures` failures of it in a row.
-}
next : Int -> Step -> Int -> Answer -> Next
next fileBytes step failures answer =
    case ( step, answer ) of
        ( Whole, Answered status body ) ->
            if isOk status then
                Done (String.trim body)

            else
                Failed (reason status body)

        ( Whole, Unanswered ) ->
            -- It may have arrived: sending it again could make a second copy.
            Failed (reason 0 "")

        ( Start, Answered status body ) ->
            if isOk status then
                case Decode.decodeString startedDecoder body of
                    Ok started ->
                        Go (Chunk started 1)

                    Err _ ->
                        withoutChunks fileBytes

            else if status == 404 || status == 405 then
                withoutChunks fileBytes

            else if status == 429 then
                Failed (reason status body)

            else
                retry failures status body

        ( Chunk started number, Answered status body ) ->
            if not (isOk status) then
                retry failures status body

            else if number < started.chunkCount then
                Go (Chunk started (number + 1))

            else
                Go (Finish started)

        ( Finish _, Answered status body ) ->
            if isOk status then
                Done (String.trim body)

            else if status == 409 then
                -- An earlier request, cut off on its way back, is still at it.
                Again { after = 5000, counts = False }

            else
                retry failures status body

        ( _, Unanswered ) ->
            retry failures 0 ""


{-| A server from before it took chunks.
-}
withoutChunks : Int -> Next
withoutChunks fileBytes =
    if fileBytes <= singleRequestBytes then
        Go Whole

    else
        Failed "This server can't take files over 250 MB until it is updated."


isOk : Int -> Bool
isOk status =
    status >= 200 && status < 300


{-| 401: the next try gets a fresh access token.
-}
retry : Int -> Int -> String -> Next
retry failures status body =
    if (status == 0 || status >= 500 || List.member status [ 401, 408, 409, 429 ]) && failures + 1 < maxFailures then
        Again { after = min 30000 (1000 * toFloat (2 ^ failures)), counts = True }

    else
        Failed (reason status body)


{-| The server's own words if it gave any (a CDN's error page isn't), else what the status means.
-}
reason : Int -> String -> String
reason status body =
    if status == 0 then
        "Couldn't reach the server. Check your connection, then try again."

    else
        let
            words : String
            words =
                String.trim body
        in
        if words /= "" && String.length words <= 300 && not (String.startsWith "<" words) && not (String.startsWith "{" words) then
            words

        else if status == 413 then
            "That file is too large for this server."

        else if status == 401 || status == 403 then
            "You're not allowed to upload here."

        else if status < 500 then
            "The server refused that file."

        else
            "The upload failed. Try again."
