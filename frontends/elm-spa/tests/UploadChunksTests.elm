module UploadChunksTests exposing (suite)

import Expect
import Shared.Uploads.Chunks as Chunks exposing (Answer(..), Next(..), Step(..))
import Test exposing (Test, describe, test)


mb : Int
mb =
    1024 * 1024


started : Chunks.Started
started =
    { uploadId = "u", chunkBytes = 16 * mb, chunkCount = 3 }


startedJson : String
startedJson =
    """{"upload_id":"u","chunk_bytes":16777216,"chunk_count":3}"""


{-| `next` for a 40 MB file's first failure of a step.
-}
after : Step -> Answer -> Next
after step answer =
    Chunks.next (40 * mb) step 0 answer


unreachable : Next
unreachable =
    Failed "Couldn't reach the server. Check your connection, then try again."


{-| The native apps' `ChunkedUploadTests` hold the same rules: change them in all three or in none.
-}
suite : Test
suite =
    describe "Uploading in chunks"
        [ test "only large files go in chunks" <|
            \_ ->
                List.map Chunks.firstStep [ 32 * mb, 32 * mb + 1 ]
                    |> Expect.equal [ Whole, Start ]
        , test "the steps follow each other" <|
            \_ ->
                [ after Start (Answered 200 startedJson)
                , after (Chunk started 1) (Answered 200 "")
                , after (Chunk started 3) (Answered 200 "")
                , after (Finish started) (Answered 200 "5Kx\n")
                , after Whole (Answered 200 "5Kx")
                ]
                    |> Expect.equal [ Go (Chunk started 1), Go (Chunk started 2), Go (Finish started), Done "5Kx", Done "5Kx" ]
        , test "the chunks cover the file" <|
            \_ ->
                List.map (Chunks.range started (40 * mb)) [ 1, 2, 3 ]
                    |> Expect.equal [ ( 0, 16 * mb ), ( 16 * mb, 32 * mb ), ( 32 * mb, 40 * mb ) ]
        , test "the meter covers the whole file" <|
            \_ ->
                Chunks.fraction (Chunk started 3) (40 * mb) 0.5
                    |> Expect.within (Expect.Absolute 0.0001) 0.9
        , test "each step has its address" <|
            \_ ->
                List.map Chunks.path [ Whole, Start, Chunk started 3, Finish started ]
                    |> Expect.equal [ "/media", "/media/uploads", "/media/uploads/u/chunks/3", "/media/uploads/u/finish" ]
        , test "what may pass is tried again" <|
            \_ ->
                (Unanswered :: List.map (\status -> Answered status "") [ 401, 408, 409, 429, 500, 503, 524 ])
                    |> List.map (after (Chunk started 2))
                    |> List.filter ((/=) (Again { after = 1000, counts = True }))
                    |> Expect.equal []
        , test "ever later, and not forever" <|
            \_ ->
                List.map (\failures -> Chunks.next (40 * mb) (Chunk started 2) failures Unanswered) [ 3, 6, 7 ]
                    |> Expect.equal [ Again { after = 8000, counts = True }, Again { after = 30000, counts = True }, unreachable ]
        , test "a server still putting the file together is waited for" <|
            \_ ->
                Chunks.next (40 * mb) (Finish started) 7 (Answered 409 "")
                    |> Expect.equal (Again { after = 5000, counts = False })
        , test "a whole file isn't sent twice: it may have arrived" <|
            \_ ->
                after Whole Unanswered |> Expect.equal unreachable
        , test "refusals are told in the server's words, if it has any" <|
            \_ ->
                [ after Start (Answered 413 "This upload (750 MB) would exceed your storage limit.")
                , after Start (Answered 429 "Too many uploads at once.")
                , after (Chunk started 1) (Answered 404 "This upload was canceled or has expired.")
                , after Whole (Answered 413 "<html>cloudflare</html>")
                , after Whole (Answered 403 "")
                , after Whole (Answered 422 "")
                , after Whole (Answered 502 "")
                ]
                    |> Expect.equal
                        (List.map Failed
                            [ "This upload (750 MB) would exceed your storage limit."
                            , "Too many uploads at once."
                            , "This upload was canceled or has expired."
                            , "That file is too large for this server."
                            , "You're not allowed to upload here."
                            , "The server refused that file."
                            , "The upload failed. Try again."
                            ]
                        )
        , test "a server from before chunks gets the whole file, if it can take it" <|
            \_ ->
                [ after Start (Answered 404 "")
                , after Start (Answered 405 "")
                , after Start (Answered 200 "<!DOCTYPE html>")
                , Chunks.next (251 * mb) Start 0 (Answered 404 "")
                ]
                    |> Expect.equal [ Go Whole, Go Whole, Go Whole, Failed "This server can't take files over 250 MB until it is updated." ]
        ]
