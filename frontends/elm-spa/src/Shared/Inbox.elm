module Shared.Inbox exposing
    ( AccountInbox
    , Model
    , applyEvent
    , applySnapshot
    , empty
    , forAccount
    )

{-| The signed-in accounts' inbox -- their messages, tags, subscriptions and (for server admins) every
subscription awaiting fulfillment -- exactly as `Shared.InboxStreams` last heard it from each server's
`StreamInbox`. Pure data plus the two ways it changes (a whole `Inbox` snapshot, or one `InboxEvent`), so
the reduction is unit-tested (`tests/InboxTests.elm`) without any connection.

Keyed by `RellmAccounts.rellmAccountId`: an account has an entry from its snapshot on, and not before --
"no entry" is how the pages tell "still loading" from "nothing there".

The data is a pure value, so `Shared` hands the very same `Model` to both `MessagesPage` instances (the nav
panel's and the routed page's) without either copying it.

-}

import Dict exposing (Dict)
import Proto.Rellm exposing (Inbox, InboxEvent, MarketSubscription, Message, Tag)
import Proto.Rellm.InboxEventKind exposing (InboxEventKind(..))
import Proto.Rellm.Moderation exposing (Moderation)
import Protobuf.Types.Int64 as Int64
import Shared.Conversions exposing (timestampToPosix)
import Time


type alias AccountInbox =
    { -- Newest first, like `GetMessages`' listing.
      messages : List Message

    -- Newest first.
    , tags : List Tag
    , friendTagModeration : Moderation

    -- The account's own subscriptions, newest first.
    , subscriptions : List MarketSubscription

    -- Every subscription on the server (admins only; empty for everyone else), newest first.
    , fulfillment : List MarketSubscription
    }


type alias Model =
    Dict String AccountInbox


empty : Model
empty =
    Dict.empty


forAccount : String -> Model -> Maybe AccountInbox
forAccount =
    Dict.get


{-| The most messages kept per account. The server's snapshot is one page (200); events only ever add to that,
so a long-open tab is capped rather than growing for ever. Older messages are still reachable through the
on-demand thread fetches.
-}
maxMessages : Int
maxMessages =
    1000


{-| A snapshot replaces everything for the account -- it is what a (re)connection starts from when the server
can't replay what was missed.
-}
applySnapshot : String -> Inbox -> Model -> Model
applySnapshot accountId inbox =
    Dict.insert accountId
        { messages = inbox.messages
        , tags = inbox.tags
        , friendTagModeration = inbox.friendTagModeration
        , subscriptions = inbox.subscriptions
        , fulfillment = inbox.fulfillmentSubscriptions
        }


{-| One change. An event whose entity is absent means it was removed (or is no longer visible to the account).
An event for an account with no snapshot yet is dropped: the stream always starts with one (or a replay of
changes on top of a snapshot this tab already has), so that can only be a stale frame.
-}
applyEvent : String -> InboxEvent -> Model -> Model
applyEvent accountId event =
    Dict.update accountId (Maybe.map (applyEventTo event))


applyEventTo : InboxEvent -> AccountInbox -> AccountInbox
applyEventTo event inbox =
    case event.kind of
        INBOXEVENTKINDMESSAGE ->
            { inbox
                | messages =
                    upsert .id millisOfMessage event.entityId event.message inbox.messages
                        |> List.take maxMessages
            }

        INBOXEVENTKINDTAG ->
            { inbox | tags = upsert .postId millisOfTag event.entityId event.tag inbox.tags }

        INBOXEVENTKINDSUBSCRIPTION ->
            { inbox | subscriptions = upsert .id millisOfSubscription event.entityId event.subscription inbox.subscriptions }

        INBOXEVENTKINDFULFILLMENT ->
            { inbox | fulfillment = upsert .id millisOfSubscription event.entityId event.fulfillmentSubscription inbox.fulfillment }

        _ ->
            inbox


{-| Replaces the item with this id in place, adds it in its newest-first position if it is new, or drops it if
`replacement` is `Nothing`.
-}
upsert : (a -> String) -> (a -> Int) -> String -> Maybe a -> List a -> List a
upsert idOf millisOf entityId replacement items =
    case replacement of
        Nothing ->
            List.filter (\item -> idOf item /= entityId) items

        Just new ->
            if List.any (\item -> idOf item == entityId) items then
                List.map
                    (\item ->
                        if idOf item == entityId then
                            new

                        else
                            item
                    )
                    items

            else
                let
                    ( newer, older ) =
                        List.partition (\item -> millisOf item >= millisOf new) items
                in
                newer ++ (new :: older)


millisOfMessage : Message -> Int
millisOfMessage message =
    millis message.createdAt


millisOfTag : Tag -> Int
millisOfTag tag =
    millis tag.createdAt


millisOfSubscription : MarketSubscription -> Int
millisOfSubscription subscription =
    millis subscription.createdAt


millis : Maybe { seconds : Int64.Int64, nanos : Int } -> Int
millis =
    Maybe.map (timestampToPosix >> Time.posixToMillis) >> Maybe.withDefault 0
