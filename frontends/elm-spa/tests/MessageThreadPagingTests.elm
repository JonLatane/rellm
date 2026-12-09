module MessageThreadPagingTests exposing (suite)

{-| `Components.Messages.threadNextCursor`: when reading a whole thread goes on to another page.
-}

import Components.Messages as Messages
import Bytes.Encode
import Dict
import Expect
import Grpc
import Proto.Rellm exposing (GetMessagesResponse, defaultGetMessagesResponse)
import Test exposing (Test, describe, test)


suite : Test
suite =
    describe "Messages thread reading"
        [ threadNextCursorTests
        , definitiveDenialTests
        ]


badStatus : Grpc.GrpcStatus -> String -> Grpc.Error
badStatus status message =
    Grpc.BadStatus
        { metadata = { url = "https://rellm.example/rellm.Rellm/GetMessages", statusCode = 200, statusText = "OK", headers = Dict.empty }
        , response = Bytes.Encode.encode (Bytes.Encode.sequence [])
        , errMessage = message
        , status = status
        }


definitiveDenialTests : Test
definitiveDenialTests =
    describe "Messages.isDefinitiveDenial"
        [ test "a thread that is gone or not the account's is final" <|
            \_ ->
                [ badStatus Grpc.NotFound "messaging_group_not_found", badStatus Grpc.PermissionDenied "" ]
                    |> List.map Messages.isDefinitiveDenial
                    |> Expect.equal [ True, True ]
        , test "a refused refresh token (signed out) is final" <|
            \_ -> Messages.isDefinitiveDenial (badStatus Grpc.Unauthenticated "not_authorized") |> Expect.equal True
        , test "an access token that ran out, a server hiccup and a dead network are retried" <|
            \_ ->
                [ badStatus Grpc.Unauthenticated "invalid_auth_token"
                , badStatus Grpc.Internal "error_loading_messages"
                , Grpc.Timeout
                , Grpc.NetworkError
                ]
                    |> List.map Messages.isDefinitiveDenial
                    |> Expect.equal [ False, False, False, False ]
        ]


threadNextCursorTests : Test
threadNextCursorTests =
    describe "Messages.threadNextCursor"
        [ test "goes on with the server's cursor while it says another page follows" <|
            \_ ->
                Messages.threadNextCursor 0 { defaultGetMessagesResponse | hasNextPage = Just True, nextPageCursor = Just "1700000000000000.42" }
                    |> Expect.equal (Just "1700000000000000.42")
        , test "stops when the server says no page follows" <|
            \_ ->
                Messages.threadNextCursor 3 { defaultGetMessagesResponse | hasNextPage = Just False, nextPageCursor = Nothing }
                    |> Expect.equal Nothing
        , test "stops at a server that predates paging (nothing said, no cursor)" <|
            \_ ->
                Messages.threadNextCursor 0 defaultGetMessagesResponse
                    |> Expect.equal Nothing
        , test "stops when a page follows but there is no cursor to continue from" <|
            \_ ->
                Messages.threadNextCursor 0 { defaultGetMessagesResponse | hasNextPage = Just True }
                    |> Expect.equal Nothing
        , test "stops after 50 pages (10,000 messages)" <|
            \_ ->
                let
                    more : GetMessagesResponse
                    more =
                        { defaultGetMessagesResponse | hasNextPage = Just True, nextPageCursor = Just "1.1" }
                in
                ( Messages.threadNextCursor 48 more, Messages.threadNextCursor 49 more )
                    |> Expect.equal ( Just "1.1", Nothing )
        ]
