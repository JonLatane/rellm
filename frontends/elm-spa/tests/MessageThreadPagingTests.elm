module MessageThreadPagingTests exposing (suite)

{-| `Components.Messages.threadNextCursor`: when reading a whole thread goes on to another page.
-}

import Components.Messages as Messages
import Expect
import Proto.Rellm exposing (GetMessagesResponse, defaultGetMessagesResponse)
import Test exposing (Test, describe, test)


suite : Test
suite =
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
