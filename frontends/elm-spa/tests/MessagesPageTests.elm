module MessagesPageTests exposing (suite)

{-| The Messages page and the nav bar's dropdown of it: conversations, tags to approve, subscriptions, and the orders an admin
fulfills, all arriving on the inbox stream.
-}

import Components.FulfillmentThreads as Fulfillment
import Components.Messages as Messages
import Components.Pages.MessagesPage as MessagesPage
import Components.TagApprovals as TagApprovals
import Expect
import Gen.Msg
import Grpc
import Html.Attributes as Attributes
import Json.Encode as Encode
import Pages.Messages
import Proto.Rellm exposing (GetMessagesResponse, Inbox, MarketSubscription, Message, Tag, User, defaultGetMessagesResponse, defaultInbox, defaultInboxEvent, defaultInboxFrame, defaultTag, wrapPost)
import Proto.Rellm.FulfillmentStatus exposing (FulfillmentStatus(..))
import Proto.Rellm.InboxEventKind exposing (InboxEventKind(..))
import Proto.Rellm.Moderation exposing (Moderation(..))
import Shared
import Shared.AccountsPanel as AccountsPanel
import Shared.AccountsPanel.RellmAccounts exposing (RellmAccount, rellmAccountId)
import Shared.InboxStreams as InboxStreams
import Shared.MessagingPanel as MessagingPanel
import Support.App as App exposing (App)
import Support.World as World exposing (Viewer(..))
import Test exposing (Test, describe, test)
import Test.Html.Selector as Selector exposing (Selector)


suite : Test
suite =
    describe "Messages"
        [ describe "conversations" conversationTests
        , describe "searching" searchTests
        , describe "tags" tagTests
        , describe "subscriptions" subscriptionTests
        , describe "orders" orderTests
        , describe "the dropdown" dropdownTests
        , describe "the stream" streamTests
        ]


adaId : String
adaId =
    rellmAccountId ada


ada : RellmAccount
ada =
    World.accountOf World.ada World.mainHost


admin : RellmAccount
admin =
    World.accountOf World.admin World.mainHost


bob : User
bob =
    World.user "bob1" "bob"


messages : List Message
messages =
    [ World.message "m3" "g1" bob [ World.ada ] 1 "Are you coming?"
    , World.message "m2" "g1" bob [ World.ada ] 2 "Tonight at eight"
    , World.message "m1" "g2" (World.user "cy1" "cy") [ World.ada, bob ] 30 "Old news"
    ]


snapshot : RellmAccount -> Inbox -> App -> App
snapshot account inbox =
    App.streamed account { defaultInboxFrame | snapshot = Just inbox }


changed : Message -> App -> App
changed message =
    App.streamed ada { defaultInboxFrame | event = Just { defaultInboxEvent | kind = INBOXEVENTKINDMESSAGE, entityId = message.id, message = Just message } }


page : MessagesPage.Msg -> App -> App
page msg =
    App.page (Gen.Msg.Messages (Pages.Messages.PageMsg msg))


opened : App
opened =
    App.open Ada "/messages" |> snapshot ada { defaultInbox | messages = messages }


withBob : Messages.Conversation
withBob =
    Messages.MessagingGroup World.mainHost "g1"


thread : List Message -> Result Grpc.Error ( Maybe AccountsPanel.Msg, GetMessagesResponse )
thread found =
    Ok ( Nothing, { defaultGetMessagesResponse | messages = found } )


read : App -> App
read =
    page (MessagesPage.GroupSelected withBob)
        >> page (MessagesPage.GotGroupMessages (Messages.conversationKey withBob) (Just World.ada.id) (thread (List.take 2 messages)))


editor : List Selector
editor =
    [ Selector.class "markdown-panel", Selector.class "is-open", Selector.containing [ Selector.text "Choose at least one recipient." ] ]


{-| The row of this conversation, folding away.
-}
leaving : String -> List Selector
leaving name =
    [ Selector.class "flip-collapsed", Selector.containing [ Selector.text name ] ]


badge : Int -> List Selector
badge count =
    [ Selector.class "messaging-menu", Selector.containing [ Selector.text (String.fromInt count) ] ]


conversationTests : List Test
conversationTests =
    [ test "an empty inbox says so" <|
        \_ ->
            App.open Ada "/messages"
                |> snapshot ada defaultInbox
                |> snapshot (World.accountOf World.ada World.otherHost) defaultInbox
                |> App.shows [ "No messages yet." ]
    , test "a guest has none" <|
        \_ -> App.open Guest "/messages" |> App.hides [ "Compose" ]
    , test "are listed by who is in them, newest first" <|
        \_ -> opened |> Expect.all [ App.shows [ "bob", "cy", "Compose" ], App.sees (badge 3) ]
    , test "one is read on the right" <|
        \_ -> opened |> read |> App.shows [ "Are you coming?", "Tonight at eight", "Reply" ]
    , test "says it is loading, and what went wrong" <|
        \_ ->
            opened
                |> page (MessagesPage.GroupSelected withBob)
                |> Expect.all
                    [ App.shows [ "Loading messages…" ]
                    , page (MessagesPage.GotGroupMessages (Messages.conversationKey withBob) (Just World.ada.id) (Err Grpc.NetworkError)) >> App.hides [ "Loading messages…", "Are you coming?" ]
                    ]
    , test "an answer meant for another account is dropped" <|
        \_ ->
            opened
                |> page (MessagesPage.GroupSelected withBob)
                |> page (MessagesPage.GotGroupMessages (Messages.conversationKey withBob) (Just "someone") (thread messages))
                |> App.shows [ "Loading messages…" ]
    , test "are marked read after a while on screen, and can be marked unread again" <|
        \_ ->
            opened
                |> read
                |> Expect.all
                    [ App.hides [ "Mark unread" ]
                    , page (MessagesPage.DelayedMarkGroupRead (Messages.conversationKey withBob))
                        >> Expect.all
                            [ App.shows [ "Mark unread" ]
                            , App.sees (badge 1)
                            , page (MessagesPage.MarkUnreadClicked World.mainHost "m3") >> App.sees (badge 2)
                            ]
                    ]
    , test "one that was left before then stays unread" <|
        \_ ->
            opened
                |> read
                |> page (MessagesPage.GroupSelected (Messages.MessagingGroup World.mainHost "g2"))
                |> page (MessagesPage.DelayedMarkGroupRead (Messages.conversationKey withBob))
                |> App.sees (badge 3)
    , test "one is unfolded in the list, a few messages at a time" <|
        \_ ->
            let
                long : List Message
                long =
                    List.range 1 12 |> List.map (\n -> World.message ("l" ++ String.fromInt n) "g1" bob [ World.ada ] n ("Line " ++ String.fromInt n ++ "."))

                unfolded : App
                unfolded =
                    opened
                        |> App.clickTitled "Expand"
                        |> page (MessagesPage.GotGroupMessages (Messages.conversationKey withBob) (Just World.ada.id) (thread long))
            in
            unfolded
                |> Expect.all
                    [ App.shows [ "Line 1.", "Show" ]
                    , App.hides [ "Line 12." ]
                    , page (MessagesPage.ShowMoreClicked withBob) >> App.shows [ "Line 12." ]
                    , App.clickTitled "Collapse" >> App.sees [ Selector.attribute (Attributes.title "Expand") ]
                    ]
    , test "one message can be picked out of the list" <|
        \_ ->
            opened
                |> page (MessagesPage.MessageSelected withBob "m2")
                |> page (MessagesPage.GotGroupMessages (Messages.conversationKey withBob) (Just World.ada.id) (thread (List.take 2 messages)))
                |> Expect.all
                    [ App.shows [ "Tonight at eight" ]
                    , App.sees [ Selector.id "message-m2" ]
                    ]
    , test "a message just sent opens its conversation at it" <|
        \_ ->
            opened
                |> page (MessagesPage.MessageSent withBob "m2")
                |> page (MessagesPage.GotGroupMessages (Messages.conversationKey withBob) (Just World.ada.id) (thread (List.take 2 messages)))
                |> Expect.all [ App.shows [ "Tonight at eight", "Reply" ], App.sees [ Selector.id "message-m2", Selector.class "background-color-accent-5" ] ]
    , test "one that may no longer be read is taken off the screen, one that couldn't be read again stays" <|
        \_ ->
            let
                again : Grpc.Error -> App -> App
                again error =
                    page (MessagesPage.GotGroupMessages (Messages.conversationKey withBob) (Just World.ada.id) (Err error))
            in
            opened
                |> read
                |> Expect.all
                    [ again Grpc.NetworkError >> App.shows [ "Are you coming?" ]
                    , again (World.refusedAs Grpc.PermissionDenied "no") >> App.lacks [ Selector.id "message-m3" ]
                    ]
    , test "a new message shows in the list at once" <|
        \_ -> opened |> changed (World.message "m4" "g3" (World.user "dee1" "dee") [ World.ada ] 0 "New here") |> Expect.all [ App.shows [ "dee" ], App.sees (badge 4) ]
    , test "a conversation named in the address is opened" <|
        \_ -> App.open Ada "/messages?messaging_group=g1" |> snapshot ada { defaultInbox | messages = messages } |> App.shows [ "Loading messages…" ]
    , test "replying and composing open the editor" <|
        \_ ->
            opened
                |> read
                |> Expect.all
                    [ App.clickText "Reply" >> App.sees [ Selector.class "markdown-panel", Selector.class "is-open", Selector.containing [ Selector.text "bob" ] ]
                    , App.clickText "Compose" >> App.sees editor
                    ]
    , test "an email's sender is a conversation of its own" <|
        \_ ->
            let
                sent : Message
                sent =
                    World.message "e1" "" bob [] 1 "Dear Ada"
            in
            App.open Ada "/messages"
                |> snapshot ada { defaultInbox | messages = [ { sent | sender = Nothing, messagingGroup = Nothing, from = Just "pen@pal.test", subject = Just "A letter" } ] }
                |> App.shows [ "pen@pal.test" ]
    ]


searchTests : List Test
searchTests =
    let
        searched : Result Grpc.Error ( Maybe AccountsPanel.Msg, GetMessagesResponse ) -> App
        searched result =
            List.foldl (\generation -> page (MessagesPage.GotServerMessages World.mainHost generation result))
                (opened |> page (MessagesPage.SearchTextChanged "eight") |> page (MessagesPage.SearchDebounceElapsed 1))
                (List.range 0 3)
    in
    [ test "lists only what the server found" <|
        \_ -> searched (thread [ World.message "m9" "g9" (World.user "eve1" "eve") [ World.ada ] 90 "At eight" ]) |> Expect.all [ App.shows [ "eve" ], App.sees (leaving "cy") ]
    , test "finds nothing" <|
        \_ -> searched (thread []) |> Expect.all [ App.sees (leaving "bob"), App.sees (leaving "cy") ]
    , test "cleared, everything is back" <|
        \_ -> searched (thread []) |> page MessagesPage.ClearSearchClicked |> Expect.all [ App.shows [ "bob", "cy" ], App.lacks [ Selector.attribute (Attributes.value "eight") ] ]
    ]


tagTests : List Test
tagTests =
    let
        tag : Moderation -> Tag
        tag moderation =
            { defaultTag
                | postId = "p9"
                , taggedUser = Just (World.author World.ada)
                , taggedBy = Just (World.author bob)
                , moderation = moderation
                , post = Just (wrapPost (World.post "p9" bob "Group photo"))
                , createdAt = Just (World.timestamp 0)
            }

        with : List Tag -> App
        with tags =
            App.open Ada "/messages" |> snapshot ada { defaultInbox | tags = tags, friendTagModeration = PENDING } |> App.clickText "Tags"

        friendsMayTag : App.Area
        friendsMayTag =
            App.within [ Selector.class "tag-approvals-feed", Selector.containing [ Selector.text "ada on rellm.test" ] ]

        approvals : TagApprovals.Msg -> App -> App
        approvals =
            MessagesPage.TagsMsg >> page
    in
    [ test "wait for a yes or no" <|
        \_ -> with [ tag PENDING ] |> Expect.all [ App.shows [ "Group photo", "Tagged by", "bob", "awaiting your approval", "Approve", "Decline" ], App.sees (badge 1) ]
    , test "one that was approved can still be taken off" <|
        \_ -> with [ tag APPROVED ] |> App.shows [ "shown on the post", "Remove tag" ]
    , test "one that was declined can still be approved" <|
        \_ -> with [ tag REJECTED ] |> Expect.all [ App.shows [ "declined", "Approve" ], App.hides [ "Remove tag" ] ]
    , test "nobody has been tagged" <|
        \_ -> with [] |> App.shows [ "Nobody has tagged you yet." ]
    , test "one is approved" <|
        \_ ->
            with [ tag PENDING ]
                |> App.clickText "Approve"
                |> approvals (TagApprovals.GotDecided adaId "p9|ada1" (Ok ( Nothing, tag APPROVED )))
                |> App.shows [ "shown on the post", "Remove tag" ]
    , test "says why it couldn't be" <|
        \_ ->
            with [ tag PENDING ]
                |> App.clickText "Approve"
                |> approvals (TagApprovals.GotDecided adaId "p9|ada1" (Err Grpc.NetworkError))
                |> App.shows [ "Couldn't save that decision. Please try again.", "Approve" ]
    , test "friends' tags can go through by themselves" <|
        \_ ->
            with []
                |> approvals (TagApprovals.FriendSettingToggled adaId True)
                |> Expect.all
                    [ friendsMayTag.sees [ Selector.checked True ]
                    , approvals (TagApprovals.GotFriendSetting adaId (Err Grpc.NetworkError)) >> friendsMayTag.lacks [ Selector.checked True ]
                    ]
    , test "a guest is asked to sign in" <|
        \_ -> App.open Guest "/messages" |> App.clickText "Tags" |> App.shows [ "Sign in to a server to see the posts and events you're tagged in." ]
    ]


order : FulfillmentStatus -> List ( User, Int, String ) -> MarketSubscription
order =
    World.subscription "oakhost" World.ada


fulfillment : Fulfillment.Msg -> App -> App
fulfillment =
    MessagesPage.FulfillmentMsg >> page


composer : List Selector
composer =
    [ Selector.attribute (Attributes.placeholder "Write a note…") ]


subscriptionTests : List Test
subscriptionTests =
    let
        with : MarketSubscription -> App
        with subscription =
            App.open Ada "/messages" |> snapshot ada { defaultInbox | subscriptions = [ subscription ] } |> App.clickText "Subscriptions"

        started : MarketSubscription
        started =
            order FULFILLMENTSTATUSINPROGRESS [ ( World.admin, 3, "On it" ) ]
    in
    [ test "have a tab only when there are any" <|
        \_ -> opened |> App.hides [ "Subscriptions" ]
    , test "say how far along each is" <|
        \_ -> with started |> App.shows [ "Rellm Hosting · oakhost.example", "Active", "In Progress", "On it" ]
    , test "one is opened to read its notes" <|
        \_ ->
            with started
                |> page (MessagesPage.ThreadSelected "rellm.test/oakhost")
                |> Expect.all
                    [ App.shows [ "Host admin", "On it", "Rellm hosting is set up by hand by a host admin." ]
                    , App.lacks composer
                    ]
    , test "notes are read once the server says so" <|
        \_ ->
            with started
                |> Expect.all
                    [ App.sees (badge 1)
                    , fulfillment (Fulfillment.GotMarkedRead "rellm.test/oakhost" (Ok ( Nothing, order FULFILLMENTSTATUSINPROGRESS [] ))) >> App.hides [ "On it" ]
                    ]
    ]


orderTests : List Test
orderTests =
    let
        key : String
        key =
            "admin/rellm.test/oakhost"

        waiting : App
        waiting =
            App.open Admin "/messages"
                |> snapshot admin { defaultInbox | fulfillmentSubscriptions = [ order FULFILLMENTSTATUSAWAITINGHOSTADMIN [ ( World.ada, 3, "Hello?" ) ] ] }
                |> App.clickText "Fulfillment"

        chat : App
        chat =
            waiting |> page (MessagesPage.ThreadSelected key)
    in
    [ test "are listed with who ordered and what state they are in" <|
        \_ -> waiting |> App.shows [ "ada", "Awaiting Host Admin", "Hello?" ]
    , test "an admin writes back, and the order moves on" <|
        \_ ->
            chat
                |> Expect.all
                    [ App.sees composer
                    , App.sees [ Selector.attribute (Attributes.title "Send (Enter)"), Selector.disabled True ]
                    , fulfillment (Fulfillment.DraftChanged key "Your site is up") >> App.sees [ Selector.attribute (Attributes.title "Send (Enter)"), Selector.disabled False ]
                    , fulfillment (Fulfillment.DraftChanged key "Your site is up")
                        >> App.clickText "Send and mark as Fulfilled"
                        >> fulfillment (Fulfillment.GotNoteSaved key (Ok ( Nothing, order FULFILLMENTSTATUSFULFILLED [ ( World.admin, 0, "Your site is up" ) ] )))
                        >> App.shows [ "Fulfilled", "Your site is up" ]
                    ]
    , test "a note that couldn't be saved is kept" <|
        \_ ->
            chat
                |> fulfillment (Fulfillment.DraftChanged key "Your site is up")
                |> App.clickTitled "Send (Enter)"
                |> fulfillment (Fulfillment.GotNoteSaved key (Err (World.refused "not today")))
                |> App.sees (Selector.attribute (Attributes.value "Your site is up") :: composer)
    , test "opening an order that waits starts it" <|
        \_ ->
            chat
                |> fulfillment (Fulfillment.GotAutoProgressSaved key (Ok ( Nothing, order FULFILLMENTSTATUSINPROGRESS [ ( World.ada, 3, "Hello?" ) ] )))
                |> App.shows [ "In Progress" ]
    , test "one named in the address is opened" <|
        \_ ->
            App.open Admin "/messages?fulfillment_order=oakhost"
                |> snapshot admin { defaultInbox | fulfillmentSubscriptions = [ order FULFILLMENTSTATUSINPROGRESS [] ] }
                |> App.sees composer
    ]


dropdownTests : List Test
dropdownTests =
    let
        dropdown : App.Area
        dropdown =
            App.within [ Selector.class "messaging-panel" ]

        panel : MessagesPage.Msg -> App -> App
        panel =
            MessagingPanel.PageMsg >> Shared.MessagingPanelMsg >> App.shared

        shown : App
        shown =
            App.open Ada "/about"
                |> snapshot ada { defaultInbox | messages = messages }
                |> App.shared (Shared.MessagingPanelMsg MessagingPanel.ToggleOpen)
    in
    [ test "lists the same conversations" <|
        \_ -> shown |> Expect.all [ dropdown.sees [ Selector.class "is-open" ], dropdown.shows [ "bob", "cy" ] ]
    , test "marks what it unfolds read at once" <|
        \_ ->
            shown
                |> dropdown.click [ Selector.attribute (Attributes.title "Expand") ]
                |> panel (MessagesPage.GotGroupMessages (Messages.conversationKey withBob) (Just World.ada.id) (thread (List.take 2 messages)))
                |> Expect.all [ dropdown.shows [ "Are you coming?" ], App.sees (badge 1) ]
    , test "marks nothing read that was closed meanwhile" <|
        \_ ->
            shown
                |> dropdown.click [ Selector.attribute (Attributes.title "Expand") ]
                |> App.shared (Shared.MessagingPanelMsg MessagingPanel.CloseMessagingPanel)
                |> panel (MessagesPage.GotGroupMessages (Messages.conversationKey withBob) (Just World.ada.id) (thread (List.take 2 messages)))
                |> App.sees (badge 3)
    , test "its conversation opens on the page beneath" <|
        \_ ->
            opened
                |> panel (MessagesPage.EmbeddedGroupLinkClicked withBob)
                |> App.shows [ "Loading messages…" ]
    ]


streamTests : List Test
streamTests =
    let
        status : App -> Result String (List Bool)
        status =
            App.state >> Result.map (\shared -> [ InboxStreams.refreshing shared.inboxStreams ])

        stream : InboxStreams.Msg -> App -> App
        stream =
            Shared.InboxStreamsMsg >> App.shared

        all : App
        all =
            opened |> snapshot (World.accountOf World.ada World.otherHost) defaultInbox

        retried : App -> App
        retried app =
            List.foldl (\generation -> stream (InboxStreams.RetryElapsed adaId generation)) app (List.range 0 5)

        ended : Maybe Int -> App -> App
        ended code =
            App.streamEvent ada [ ( "type", Encode.string "end" ), ( "status", Maybe.withDefault Encode.null (Maybe.map Encode.int code) ), ( "reason", Encode.string "closed" ) ]
    in
    [ test "spins until every account's stream has delivered" <|
        \_ -> Expect.all [ \_ -> status opened |> Expect.equal (Ok [ True ]), \_ -> status all |> Expect.equal (Ok [ False ]) ] ()
    , test "one that ends after delivering keeps what it brought" <|
        \_ -> all |> ended (Just 0) |> App.shows [ "bob", "cy" ]
    , test "a server without streams is left alone" <|
        \_ ->
            App.open Ada "/messages"
                |> ended (Just 12)
                |> snapshot (World.accountOf World.ada World.otherHost) defaultInbox
                |> Expect.all [ status >> Expect.equal (Ok [ False ]), retried >> status >> Expect.equal (Ok [ False ]) ]
    , describe "one that is broken off is tried again after a while"
        (List.map
            (\( name, event ) ->
                test name <|
                    \_ -> event all |> Expect.all [ status >> Expect.equal (Ok [ False ]), retried >> status >> Expect.equal (Ok [ True ]) ]
            )
            [ ( "too many streams", ended (Just 8) )
            , ( "rubbish", App.streamEvent ada [ ( "type", Encode.string "frame" ), ( "data", Encode.string "%%%" ) ] )
            ]
        )
    , test "a hidden tab lets go of its streams, and takes them up again" <|
        \_ ->
            let
                hidden : App
                hidden =
                    List.foldl (\generation -> stream (InboxStreams.HiddenTooLong generation)) (stream (InboxStreams.VisibilityChanged False) all) (List.range 0 4)
            in
            hidden |> Expect.all [ App.shows [ "bob" ], stream (InboxStreams.VisibilityChanged True) >> status >> Expect.equal (Ok [ True ]) ]
    , test "one that was broken off goes on from where it was, or starts over if it had nothing yet" <|
        \_ ->
            let
                everyGeneration : (Int -> InboxStreams.Msg) -> App -> App
                everyGeneration msg app =
                    List.foldl (msg >> stream) app (List.range 0 5)

                -- A new connection, which the server has accepted but not said anything on.
                accepted : App -> App
                accepted =
                    everyGeneration (\generation -> InboxStreams.GotConnection adaId generation (Ok ( Nothing, { url = "https://rellm.test", token = "t" } )))
                        >> App.streamEvent ada [ ( "type", Encode.string "open" ) ]
            in
            Expect.all
                [ \_ -> all |> App.streamed ada { defaultInboxFrame | cursor = Just (World.timestamp 0) } |> ended (Just 0) |> accepted |> status |> Expect.equal (Ok [ False ])
                , \_ -> opened |> ended (Just 8) |> retried |> accepted |> status |> Expect.equal (Ok [ True ])
                ]
                ()
    , test "one that can't get a token waits" <|
        \_ ->
            List.foldl (\generation -> stream (InboxStreams.GotConnection adaId generation (Err (World.refused "not today")))) (all |> ended (Just 0)) (List.range 0 5)
                |> Expect.all [ status >> Expect.equal (Ok [ False ]), retried >> status >> Expect.equal (Ok [ True ]) ]
    ]
