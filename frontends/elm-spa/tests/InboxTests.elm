module InboxTests exposing (suite)

{-| `Shared.Inbox` (how a snapshot and the stream's events reduce into what the Messages panel shows) and the pure
part of `Shared.InboxStreams` (its reconnect back-off).
-}

import Expect
import Proto.Google.Protobuf
import Proto.Rellm exposing (InboxEvent, Message, Tag, defaultInbox, defaultInboxEvent, defaultMarketSubscription, defaultMessage, defaultTag)
import Proto.Rellm.InboxEventKind exposing (InboxEventKind(..))
import Proto.Rellm.Moderation exposing (Moderation(..))
import Protobuf.Types.Int64 as Int64
import Shared.Inbox as Inbox
import Shared.InboxStreams as InboxStreams
import Test exposing (Test, describe, test)


at : Int -> Maybe Proto.Google.Protobuf.Timestamp
at seconds =
    Just { seconds = Int64.fromInts 0 seconds, nanos = 0 }


message : String -> Int -> Message
message id seconds =
    { defaultMessage | id = id, createdAt = at seconds }


tag : String -> Int -> Moderation -> Tag
tag postId seconds moderation =
    { defaultTag | postId = postId, createdAt = at seconds, moderation = moderation }


messageEvent : String -> Maybe Message -> InboxEvent
messageEvent id maybeMessage =
    { defaultInboxEvent | kind = INBOXEVENTKINDMESSAGE, entityId = id, message = maybeMessage }


ids : Inbox.Model -> List String
ids model =
    Inbox.forAccount "srv|me" model
        |> Maybe.map (.messages >> List.map .id)
        |> Maybe.withDefault []


withMessages : List Message -> Inbox.Model
withMessages messages =
    Inbox.applySnapshot "srv|me" { defaultInbox | messages = messages } Inbox.empty


suite : Test
suite =
    describe "Shared.Inbox"
        [ describe "applySnapshot"
            [ test "an account has no entry until its snapshot arrives" <|
                \_ ->
                    Inbox.forAccount "srv|me" Inbox.empty |> Expect.equal Nothing
            , test "a snapshot replaces everything held for the account, and only that account" <|
                \_ ->
                    let
                        before : Inbox.Model
                        before =
                            withMessages [ message "old" 1 ]
                                |> Inbox.applySnapshot "other|you" { defaultInbox | messages = [ message "theirs" 1 ] }

                        after : Inbox.Model
                        after =
                            Inbox.applySnapshot "srv|me" { defaultInbox | messages = [ message "new" 2 ] } before
                    in
                    ( ids after, Inbox.forAccount "other|you" after |> Maybe.map (.messages >> List.length) )
                        |> Expect.equal ( [ "new" ], Just 1 )
            ]
        , describe "message events"
            [ test "a new message lands at its newest-first position" <|
                \_ ->
                    withMessages [ message "c" 30, message "a" 10 ]
                        |> Inbox.applyEvent "srv|me" (messageEvent "b" (Just (message "b" 20)))
                        |> ids
                        |> Expect.equal [ "c", "b", "a" ]
            , test "a newer message goes first" <|
                \_ ->
                    withMessages [ message "b" 20, message "a" 10 ]
                        |> Inbox.applyEvent "srv|me" (messageEvent "c" (Just (message "c" 30)))
                        |> ids
                        |> Expect.equal [ "c", "b", "a" ]
            , test "a message already held is replaced in place (a read-state change keeps its position)" <|
                \_ ->
                    withMessages [ message "b" 20, message "a" 10 ]
                        |> Inbox.applyEvent "srv|me" (messageEvent "b" (Just { defaultMessage | id = "b", createdAt = at 20, currentUserRead = Just { readAt = at 25, userId = "me", messageId = "b" } }))
                        |> Inbox.forAccount "srv|me"
                        |> Maybe.map (.messages >> List.map (\m -> ( m.id, m.currentUserRead /= Nothing )))
                        |> Expect.equal (Just [ ( "b", True ), ( "a", False ) ])
            , test "an event with no message removes it" <|
                \_ ->
                    withMessages [ message "b" 20, message "a" 10 ]
                        |> Inbox.applyEvent "srv|me" (messageEvent "b" Nothing)
                        |> ids
                        |> Expect.equal [ "a" ]
            , test "removing something not held changes nothing" <|
                \_ ->
                    withMessages [ message "a" 10 ]
                        |> Inbox.applyEvent "srv|me" (messageEvent "zzz" Nothing)
                        |> ids
                        |> Expect.equal [ "a" ]
            , test "an event for an account with no snapshot is dropped" <|
                \_ ->
                    Inbox.applyEvent "srv|me" (messageEvent "a" (Just (message "a" 10))) Inbox.empty
                        |> Inbox.forAccount "srv|me"
                        |> Expect.equal Nothing
            , test "only the most recent messages are kept" <|
                \_ ->
                    let
                        full : Inbox.Model
                        full =
                            withMessages (List.range 1 1000 |> List.reverse |> List.map (\n -> message (String.fromInt n) (n + 100)))
                    in
                    full
                        |> Inbox.applyEvent "srv|me" (messageEvent "new" (Just (message "new" 5000)))
                        |> ids
                        |> (\kept -> ( List.length kept, List.head kept, List.reverse kept |> List.head ))
                        |> Expect.equal ( 1000, Just "new", Just "2" )
            ]
        , describe "tag, subscription and fulfillment events"
            [ test "a tag is keyed by its post, so a decision replaces the pending one" <|
                \_ ->
                    Inbox.applySnapshot "srv|me" { defaultInbox | tags = [ tag "p1" 10 PENDING ] } Inbox.empty
                        |> Inbox.applyEvent "srv|me" { defaultInboxEvent | kind = INBOXEVENTKINDTAG, entityId = "p1", tag = Just (tag "p1" 10 APPROVED) }
                        |> Inbox.forAccount "srv|me"
                        |> Maybe.map (.tags >> List.map .moderation)
                        |> Expect.equal (Just [ APPROVED ])
            , test "a subscription and a fulfillment event each go to their own list" <|
                \_ ->
                    let
                        subscription : Proto.Rellm.MarketSubscription
                        subscription =
                            { defaultMarketSubscription | id = "s1", createdAt = at 10 }

                        inbox : Maybe Inbox.AccountInbox
                        inbox =
                            Inbox.applySnapshot "srv|me" defaultInbox Inbox.empty
                                |> Inbox.applyEvent "srv|me" { defaultInboxEvent | kind = INBOXEVENTKINDSUBSCRIPTION, entityId = "s1", subscription = Just subscription }
                                |> Inbox.applyEvent "srv|me" { defaultInboxEvent | kind = INBOXEVENTKINDFULFILLMENT, entityId = "s1", fulfillmentSubscription = Just subscription }
                                |> Inbox.applyEvent "srv|me" { defaultInboxEvent | kind = INBOXEVENTKINDFULFILLMENT, entityId = "s1", fulfillmentSubscription = Nothing }
                                |> Inbox.forAccount "srv|me"
                    in
                    inbox
                        |> Maybe.map (\i -> ( List.map .id i.subscriptions, List.map .id i.fulfillment ))
                        |> Expect.equal (Just ( [ "s1" ], [] ))
            , test "an event of a kind this client doesn't know leaves the inbox alone" <|
                \_ ->
                    let
                        before : Inbox.Model
                        before =
                            withMessages [ message "a" 10 ]
                    in
                    Inbox.applyEvent "srv|me" { defaultInboxEvent | kind = INBOXEVENTKINDUNSPECIFIED, entityId = "a" } before
                        |> Expect.equal before
            ]
        , describe "InboxStreams.backoffMillis"
            [ test "doubles from a second up to a half-minute cap, stretched by at most 20%" <|
                \_ ->
                    List.range 0 8
                        |> List.map (\failures -> InboxStreams.backoffMillis failures 1)
                        |> List.all (\millis -> millis >= 1000 && millis <= 30000 * 1.2)
                        |> Expect.equal True
            , test "each retry waits longer, until the cap" <|
                \_ ->
                    [ 0, 1, 2, 3 ]
                        |> List.map (\failures -> InboxStreams.backoffMillis failures 3)
                        |> (\waits -> List.map2 (<) waits (List.drop 1 waits))
                        |> Expect.equal [ True, True, True ]
            , test "streams are spread out: the jitter differs by generation" <|
                \_ ->
                    InboxStreams.backoffMillis 2 1
                        |> Expect.notEqual (InboxStreams.backoffMillis 2 2)
            ]
        ]
