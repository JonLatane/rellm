module ProfileReactionsTests exposing (suite)

{-| How an open profile takes what happens elsewhere in the app: links to one of its sections, another account taking over, a server
that had to be connected first, and its own events and posts.
-}

import Components.Pages.EventsPage as EventsPage
import Components.Pages.PostsPage as PostsPage
import Components.Pages.UserProfilePage as Page
import Components.Users.FollowStatusAndButton as Follow
import Components.Users.Resolver as Resolver
import Expect
import Gen.Msg
import Html.Attributes as Attributes
import Json.Encode as Encode
import Pages.UsernameOrCustomTab_
import Proto.Rellm exposing (Follow, User, defaultContactMethod, defaultFollow, defaultSyncSource)
import Proto.Rellm.ContactConsentState exposing (ContactConsentState(..))
import Proto.Rellm.Moderation exposing (Moderation(..))
import Proto.Rellm.Permission exposing (Permission(..))
import Proto.Rellm.SyncSource.Configuration as Source
import Shared
import Shared.AccountsPanel as AccountsPanel
import Shared.AccountsPanel.RellmAccounts as RellmAccounts
import Shared.MyMediaPanel as MyMediaPanel
import Shared.AccountsPanel.RellmServers as RellmServers
import Support.App as App exposing (App)
import Support.World as World exposing (Viewer(..))
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector
import Time


suite : Test
suite =
    describe "An open profile"
        [ describe "section links" (List.map sectionTest sections ++ [ otherPersonTest ])
        , describe "what it does next" reactionTests
        , describe "the follow buttons" followTests
        , describe "its own events and posts" feedTests
        ]


send : Page.Msg -> App -> App
send =
    Pages.UsernameOrCustomTab_.ProfileMsg >> Gen.Msg.UsernameOrCustomTab_ >> App.page


profile : Viewer -> User -> App
profile viewer user =
    App.open viewer "/ada" |> answered viewer user


answered : Viewer -> User -> App -> App
answered viewer user =
    send
        (Page.ResolverMsg
            (Resolver.GotUser (World.account viewer World.mainHost |> Maybe.map .userId)
                (Ok ( Nothing, { users = [ user ], hasNextPage = Nothing } ))
            )
        )


ada : User
ada =
    World.ada


{-| Ada with something in each of her profile's sections.
-}
busyAda : User
busyAda =
    { ada
        | phone = Just { defaultContactMethod | value = Just "tel:+15551234", supportedByServer = True, consentState = CONTACTCONSENTREVOKED }
        , permissions = [ VIEWUSERS, CREATEMEDIA, SYNCEVENTSFROMICS ]
        , syncSources = [ { defaultSyncSource | id = "s1", configuration = Just (Source.IcsSubscriptionUrl "https://a.test/cal.ics") } ]
    }


adaId : String
adaId =
    RellmAccounts.rellmAccountId (World.accountOf ada World.mainHost)


opensSection : User -> String -> App -> App
opensSection user section =
    App.shared (Shared.ProfileSectionLinkClicked (World.accountOf user World.mainHost) section)


openSections : Int -> App -> Expect.Expectation
openSections count =
    App.onMain (Query.findAll [ Selector.classes [ "expandable-section-arrow", "is-open" ] ] >> Query.count (Expect.equal count))


sections : List String
sections =
    [ "contact-methods", "subscriptions", "sync-sources", "sync-destinations", "ai-providers", "ai-models" ]


sectionTest : String -> Test
sectionTest section =
    test ("a link to " ++ section ++ " unfolds it") <|
        \_ ->
            profile Ada busyAda
                |> Expect.all
                    [ openSections 0
                    , opensSection ada section >> openSections 1
                    ]


otherPersonTest : Test
otherPersonTest =
    test "a link to another person's section, or to none that exists, unfolds nothing" <|
        \_ ->
            profile Ada busyAda
                |> Expect.all
                    [ opensSection World.mona "sync-sources" >> openSections 0
                    , opensSection ada "nonsense" >> openSections 0
                    , \_ -> App.open Ada "/ada" |> opensSection ada "sync-sources" |> App.shows [ "Loading…" ]
                    ]


choose : String -> App -> App
choose value =
    App.simulate (Event.custom "input" (Encode.object [ ( "target", Encode.object [ ( "value", Encode.string value ) ] ) ]))
        (Query.find [ Selector.tag "main" ] >> Query.findAll [ Selector.tag "select" ] >> Query.first)


reactionTests : List Test
reactionTests =
    [ test "an open editor closes when another account takes over" <|
        \_ ->
            profile Ada ada
                |> App.clickText "Edit Name"
                |> Expect.all
                    [ App.shows [ "Save", "Cancel" ]
                    , App.shared (Shared.AccountsPanelMsg (AccountsPanel.ToggleAccountEnabled adaId)) >> answered Guest ada >> App.hides [ "Save", "Cancel", "Edit Name" ]
                    ]
    , test "a picture tapped in My Media is the new avatar, once one is being chosen" <|
        \_ ->
            let
                tapped : App -> App
                tapped =
                    App.shared (Shared.MyMediaPanelMsg (MyMediaPanel.MediaItemClicked "m9"))

                picture : App -> Expect.Expectation
                picture =
                    App.onMain (Query.findAll [ Selector.tag "img" ] >> Query.count (Expect.equal 1))

                none : App -> Expect.Expectation
                none =
                    App.onMain (Query.findAll [ Selector.tag "img" ] >> Query.count (Expect.equal 0))
            in
            profile Ada ada |> Expect.all [ tapped >> none, App.clickText "Edit Avatar" >> tapped >> picture ]
    , test "a number being edited is put away when it is deleted" <|
        \_ ->
            profile Ada busyAda
                |> send Page.ContactMethodsExpandedToggled
                |> App.clickText "Edit Phone"
                |> Expect.all
                    [ App.shows [ "Save" ]
                    , App.shared (Shared.GotPhoneDeleteResult World.mainHost (Ok ( Nothing, ada ))) >> answered Ada ada >> Expect.all [ App.hides [ "Save" ], App.shows [ "Edit Phone" ] ]
                    ]
    , test "a new number or email is being saved" <|
        \_ ->
            profile Ada busyAda
                |> send Page.ContactMethodsExpandedToggled
                |> Expect.all
                    [ App.clickText "Edit Phone" >> send (Page.PhoneInputChanged "+15559999") >> App.clickText "Save" >> App.shows [ "Saving…" ]
                    , App.clickText "Edit Email" >> send (Page.EmailInputChanged "ada@a.test") >> App.clickText "Save" >> App.shows [ "Saving…" ]
                    ]
    , test "the quota can be given in any unit" <|
        \_ ->
            profile Admin ada
                |> App.clickText "Edit Quota"
                |> send Page.StorageQuotaUnlimitedToggled
                |> Expect.all
                    (List.map
                        (\unit -> send (Page.StorageQuotaUnitChanged unit) >> App.sees [ Selector.tag "option", Selector.selected True, Selector.containing [ Selector.text unit ] ])
                        [ "KB", "MB", "GB" ]
                    )
    , test "the owner's account on another server is offered to link" <|
        \_ ->
            profile Ada ada
                |> App.clickText "Edit Federated Profiles"
                |> Expect.all
                    [ App.shows [ "Link Account" ]
                    , choose "nobody" >> App.onMain (Query.find [ Selector.tag "button", Selector.containing [ Selector.text "Link Account" ] ] >> Query.has [ Selector.disabled True ])
                    ]
    , test "a person of a server that isn't connected is read once it is" <|
        \_ ->
            App.open Guest "/grace@new.test"
                |> Expect.all
                    [ send (Page.GotConnectResult (Err (World.refused "no such place"))) >> App.shows [ "no such place" ]
                    , send (Page.GotConnectResult (Ok (RellmServers.rellmServerFrom (World.connection "new.test") True (World.configuration "new.test"))))
                        >> send (Page.ResolverMsg (Resolver.GotUser Nothing (Ok ( Nothing, { users = [ World.user "g1" "grace" ], hasNextPage = Nothing } ))))
                        >> App.shows [ "grace" ]
                    ]
    ]


followTests : List Test
followTests =
    let
        follow : Moderation -> Follow
        follow moderation =
            { defaultFollow | userId = World.admin.id, targetUserId = ada.id, targetUserModeration = moderation }

        waiting : Bool -> App -> Expect.Expectation
        waiting isWaiting =
            App.onMain (Query.findAll [ Selector.class "follow-status-button" ] >> Query.each (Query.has [ Selector.disabled isWaiting ]))

        answer : Follow.Msg -> App -> App
        answer =
            Page.FollowStatusAndButtonMsg >> send
    in
    List.map
        (\( situation, change, expected ) ->
            test situation <|
                \_ ->
                    profile Admin (change ada)
                        |> App.onMain
                            (Query.find [ Selector.class "follow-status-and-button" ]
                                >> Expect.all (List.map (\label -> Query.has [ Selector.exactText label ]) expected)
                            )
        )
        [ ( "neither follows", identity, [ "Follow" ] )
        , ( "someone who wants to be asked first", \user -> { user | defaultFollowModeration = PENDING }, [ "Request Follow" ] )
        , ( "following", \user -> { user | currentUserFollow = Just (follow APPROVED) }, [ "Following", "Unfollow" ] )
        , ( "asked to follow", \user -> { user | currentUserFollow = Just (follow PENDING) }, [ "Follow requested", "Cancel Follow Request" ] )
        , ( "followed", \user -> { user | targetCurrentUserFollow = Just (follow UNMODERATED) }, [ "Follows you", "Follow", "Reject Follower" ] )
        , ( "asked by them", \user -> { user | targetCurrentUserFollow = Just (follow PENDING) }, [ "Wants to follow you", "Reject Follower", "Unreject Follower" ] )
        , ( "turned away", \user -> { user | targetCurrentUserFollow = Just (follow REJECTED) }, [ "Follow", "Unreject Follower" ] )
        , ( "both follow", \user -> { user | currentUserFollow = Just (follow APPROVED), targetCurrentUserFollow = Just (follow APPROVED) }, [ "Friends", "Unfollow", "Reject Follower" ] )
        , ( "both asked", \user -> { user | currentUserFollow = Just (follow PENDING), targetCurrentUserFollow = Just (follow PENDING) }, [ "Mutual Follow Requests", "Cancel Follow Request" ] )
        ]
        ++ [ test "the buttons wait for an answer, and a refusal says why" <|
                \_ ->
                    profile Admin { ada | targetCurrentUserFollow = Just (follow PENDING) }
                        |> Expect.all
                            [ App.clickText "Follow" >> waiting True
                            , App.clickText "Follow" >> answer (Follow.GotFollowResult (Err (World.refused "not today"))) >> Expect.all [ waiting False, App.shows [ "not today" ] ]
                            , App.clickText "Follow" >> answer (Follow.GotFollowResult (Ok ( Nothing, follow APPROVED ))) >> waiting False
                            , App.clickText "Reject Follower" >> waiting True
                            , App.clickText "Reject Follower" >> answer (Follow.GotModerationResult (Err (World.refused "not today"))) >> App.shows [ "not today" ]
                            , App.clickText "Unreject Follower" >> waiting True
                            , App.clickText "Unreject Follower" >> answer (Follow.GotModerationResult (Ok ( Nothing, follow APPROVED ))) >> waiting False
                            , answer Follow.UnfollowClicked >> waiting True
                            , answer (Follow.GotUnfollowResult (Err (World.refused "not today"))) >> App.shows [ "not today" ]
                            , answer Follow.UnfollowClicked >> answer (Follow.GotUnfollowResult (Ok ( Nothing, {} ))) >> waiting False
                            ]
           , test "a guest and the person themself are offered nothing" <|
                \_ ->
                    Expect.all
                        [ \_ -> profile Guest ada |> answer Follow.FollowClicked |> App.lacks [ Selector.class "follow-status-button" ]
                        , \_ -> profile Ada ada |> App.lacks [ Selector.class "follow-status-button" ]
                        ]
                        ()
           ]


feedTests : List Test
feedTests =
    let
        every : (Int -> Page.Msg) -> App -> App
        every message app =
            List.foldl (message >> send) app (List.range 0 15)

        posts : String -> Int -> Page.Msg
        posts id request =
            Page.PostsMsg (PostsPage.GotFeedPosts World.mainHost request (PostsPage.FeedLoaded [ World.post id ada "Hello there" ] Nothing Nothing))

        listed : App
        listed =
            profile Guest ada
                |> every (posts "p1")
                |> send (Page.EventsMsg (EventsPage.GotStartNow (Time.millisToPosix World.now)))
                |> every (\request -> Page.EventsMsg (EventsPage.GotServerEvents World.mainHost Nothing request (Ok ( Nothing, World.eventsResponse [ World.event "ev" ada "Block party" [ World.days 1 ] ] ))))
                |> send (Page.EventsMsg (EventsPage.DisplayModeChanged EventsPage.Grid))
    in
    [ test "each is listed in its own section" <|
        \_ ->
            listed
                |> Expect.all
                    [ App.sees [ Selector.tag "a", Selector.attribute (Attributes.href "/post/p1") ]
                    , App.shows [ "Block party" ]
                    ]
    , test "a search of one covers the other" <|
        \_ ->
            listed
                |> send (Page.EventsMsg (EventsPage.searchTextChanged "cake"))
                |> every (PostsPage.SearchDebounceElapsed >> Page.PostsMsg)
                |> every (posts "p2")
                |> App.sees [ Selector.tag "a", Selector.attribute (Attributes.href "/post/p2") ]
    ]
