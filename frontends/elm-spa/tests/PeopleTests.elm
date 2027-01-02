module PeopleTests exposing (suite)

import Components.Pages.UsersPage as Page exposing (ListedUser(..), UsersResult(..))
import Components.Users.FollowStatusAndButton as Follow
import Components.Users.Resolver as Resolver
import Expect
import Gen.Msg
import Html.Attributes as Attributes
import Http
import Json.Encode as Encode
import Pages.User.UserId_.Followers
import Pages.User.UserId_.Following
import Pages.User.UserId_.Friends
import Pages.UsernameOrCustomTab_.Followers
import Pages.UsernameOrCustomTab_.Following
import Pages.UsernameOrCustomTab_.Friends
import Proto.Rellm exposing (User, defaultAccessTokenResponse, defaultContactMethod, defaultFollow)
import Proto.Rellm.Moderation exposing (Moderation(..))
import Shared
import Shared.AccountsPanel as AccountsPanel
import Shared.AccountsPanel.RellmAccounts as RellmAccounts
import Shared.Federation.Bluesky as Bluesky
import Shared.Federation.Mastodon as Mastodon
import Support.App as App exposing (App)
import Support.World as World exposing (Viewer(..))
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector exposing (class, tag)


accountId : Viewer -> String -> Maybe String
accountId viewer host =
    World.account viewer host |> Maybe.map RellmAccounts.rellmAccountId


send : Page.Msg -> App -> App
send msg =
    App.page (Gen.Msg.People msg)


{-| The server at `host` lists `users` to whoever `viewer` is there.
-}
listed : Viewer -> String -> List User -> Page.Msg
listed viewer host users =
    Page.GotUsers host (accountId viewer host) 0 (UsersLoaded (List.map RellmListedUser users) Nothing)


people : Viewer -> App
people viewer =
    App.open viewer "/people"


card : String -> App.Area
card name =
    App.within [ class "user-card", Selector.containing [ class "user-card-details", Selector.containing [ Selector.text name ] ] ]


hanna : User
hanna =
    World.user "hanna1" "hanna"


ivy : Mastodon.Account
ivy =
    { id = "77"
    , username = "ivy"
    , displayName = Just "Ivy Green"
    , note = Nothing
    , avatarUrl = Nothing
    , followersCount = 1
    , followingCount = 2
    , statusesCount = 3
    , locked = False
    }


jun : Bluesky.ActorProfile
jun =
    { handle = "jun.sky.test"
    , displayName = Nothing
    , avatarUrl = Nothing
    , description = Nothing
    , followersCount = 1
    , followsCount = 2
    , postsCount = 3
    }


suite : Test
suite =
    describe "Lists of people"
        [ describe "the People page" everyone
        , describe "following from the list" following
        , describe "a long list" longList
        , describe "searching" searching
        , describe "who follows whom" relations
        , describe "on other networks" networks
        ]


everyone : List Test
everyone =
    [ test "has nobody to show before the servers answer" <|
        \_ -> people Guest |> App.shows [ "No people yet." ]
    , test "mixes the people of every server, by name" <|
        \_ ->
            people Guest
                |> send (listed Guest World.mainHost [ World.mona, World.ada ])
                |> send (listed Guest World.otherHost [ hanna ])
                |> App.onMain (Query.findAll [ class "user-card" ] >> Expect.all
                    [ Query.index 0 >> Query.has [ Selector.text "Ada Example" ]
                    , Query.index 1 >> Query.has [ Selector.text "Hanna Example" ]
                    , Query.index 2 >> Query.has [ Selector.text "Mona Example" ]
                    , Query.count (Expect.equal 3)
                    ])
    , test "leads to each one's profile on their own server" <|
        \_ ->
            people Guest
                |> send (listed Guest World.mainHost [ World.mona ])
                |> send (listed Guest World.otherHost [ hanna ])
                |> Expect.all
                    [ App.sees [ Selector.attribute (Attributes.href "/mona") ]
                    , App.sees [ Selector.attribute (Attributes.href "/hanna@oak.test") ]
                    ]
    , test "offers the phone number and address someone shares, and marks a verified one" <|
        \_ ->
            people Guest
                |> send
                    (listed Guest
                        World.mainHost
                        [ { hanna
                            | phone = Just { defaultContactMethod | value = Just "tel:+15555550123", verifiedAt = Just (World.timestamp World.now) }
                            , email = Just { defaultContactMethod | value = Just "mailto:hanna@example.test" }
                          }
                        ]
                    )
                |> Expect.all
                    [ (card "Hanna").shows [ "📞 +15555550123 ✅", "✉️ hanna@example.test" ]
                    , (card "Hanna").hides [ "hanna@example.test ✅" ]
                    , (card "Hanna").sees [ Selector.attribute (Attributes.href "tel:+15555550123") ]
                    ]
    , test "offers no link for a contact that isn't a phone number or an address" <|
        \_ ->
            people Guest
                |> send (listed Guest World.mainHost [ { hanna | phone = Just { defaultContactMethod | value = Just "javascript:alert(1)" } } ])
                |> (card "Hanna").lacks [ class "user-card-contact-button" ]
    , test "keeps showing the other server's people when one can't be asked" <|
        \_ ->
            people Guest
                |> send (listed Guest World.mainHost [ World.mona ])
                |> send (Page.GotUsers World.otherHost Nothing 0 (UsersFailed Nothing))
                |> App.shows [ "Mona Example" ]
    , test "ignores what was answered to an account no longer in use" <|
        \_ ->
            people Ada
                |> send (Page.GotUsers World.mainHost (Just "someone else") 0 (UsersLoaded [ RellmListedUser World.mona ] Nothing))
                |> App.hides [ "Mona Example" ]
    , test "but keeps the account's renewed sign-in that came with it" <|
        \_ ->
            case World.account Ada World.mainHost of
                Just account ->
                    people Ada
                        |> send
                            (Page.GotUsers World.mainHost
                                (Just "someone else")
                                0
                                (UsersFailed (Just (AccountsPanel.AccessTokenResponseReceived account { defaultAccessTokenResponse | accessToken = Just { token = "renewed", expiresAt = Nothing } })))
                            )
                        |> App.state
                        |> Result.map (.accounts >> .accounts >> List.filter (.server >> (==) World.mainHost) >> List.map (.accessToken >> .token))
                        |> Expect.equal (Ok [ "renewed" ])

                Nothing ->
                    Expect.fail "Ada has no account"
    , test "asks again as a guest once the account is switched off" <|
        \_ ->
            case World.account Ada World.mainHost of
                Just account ->
                    people Ada
                        |> send (listed Ada World.mainHost [ World.mona ])
                        |> App.shared (Shared.AccountsPanelMsg (AccountsPanel.ToggleAccountEnabled (RellmAccounts.rellmAccountId account)))
                        |> send (listed Ada World.mainHost [ World.mona, hanna ])
                        |> Expect.all
                            [ App.hides [ "Hanna Example" ]
                            , send (listed Guest World.mainHost [ hanna ]) >> App.shows [ "Hanna Example" ]
                            ]

                Nothing ->
                    Expect.fail "Ada has no account"
    , test "counts them per server in the bar under the breadcrumbs" <|
        \_ ->
            people Guest
                |> send (listed Guest World.mainHost [ World.mona, World.ada ])
                |> send (listed Guest World.otherHost [ hanna ])
                |> Expect.all
                    [ App.sees [ class "countabilibar", Selector.containing [ Selector.text "2" ] ]
                    , App.state >> Result.map (.countabilibar >> .serverCounts >> List.map (\counted -> ( counted.host, counted.userCount ))) >> Expect.equal (Ok [ ( World.mainHost, 2 ), ( World.otherHost, 1 ) ])
                    ]
    ]


relation : Maybe Moderation -> Maybe Moderation -> User
relation mine theirs =
    { hanna
        | currentUserFollow = mine |> Maybe.map (\state -> { defaultFollow | userId = "ada1", targetUserId = "hanna1", targetUserModeration = state })
        , targetCurrentUserFollow = theirs |> Maybe.map (\state -> { defaultFollow | userId = "hanna1", targetUserId = "ada1", targetUserModeration = state })
    }


following : List Test
following =
    let
        shown : User -> App
        shown user =
            people Ada |> send (listed Ada World.mainHost [ user ])

        key : String
        key =
            "hanna1@" ++ World.mainHost

        answered : Follow.Msg -> App -> App
        answered =
            Page.FollowStatusAndButtonMsg key >> send
    in
    List.map
        (\( name, user, ( status, buttons ) ) ->
            test name <|
                \_ ->
                    shown user
                        |> Expect.all
                            [ (card "Hanna").shows (status ++ buttons)
                            , App.onMain
                                (Query.findAll [ class "follow-status-button" ]
                                    >> Query.count (Expect.equal (List.length buttons))
                                )
                            ]
        )
        [ ( "someone new can be followed", relation Nothing Nothing, ( [], [ "Follow" ] ) )
        , ( "or asked, if they approve followers", { hanna | defaultFollowModeration = PENDING }, ( [], [ "Request Follow" ] ) )
        , ( "a request can be taken back", relation (Just PENDING) Nothing, ( [ "Follow requested" ], [ "Cancel Follow Request" ] ) )
        , ( "someone followed can be unfollowed", relation (Just APPROVED) Nothing, ( [ "Following" ], [ "Unfollow" ] ) )
        , ( "a follower can be followed back or rejected", relation Nothing (Just UNMODERATED), ( [ "Follows you" ], [ "Follow", "Reject Follower" ] ) )
        , ( "someone who asks can be let in or rejected", relation Nothing (Just PENDING), ( [ "Wants to follow you" ], [ "Follow", "Reject Follower", "Unreject Follower" ] ) )
        , ( "a rejected follower can be let in again", relation Nothing (Just REJECTED), ( [], [ "Follow", "Unreject Follower" ] ) )
        , ( "friends follow each other", relation (Just APPROVED) (Just APPROVED), ( [ "Friends" ], [ "Unfollow", "Reject Follower" ] ) )
        , ( "both can be waiting", relation (Just PENDING) (Just PENDING), ( [ "Mutual Follow Requests" ], [ "Cancel Follow Request", "Reject Follower", "Unreject Follower" ] ) )
        ]
        ++ [ test "nobody can follow themself" <|
                \_ -> shown World.ada |> (card "Ada").hides [ "Follow" ]
           , test "a guest can't follow" <|
                \_ -> people Guest |> send (listed Guest World.mainHost [ hanna ]) |> (card "Hanna").hides [ "Follow" ]
           , test "one press is enough: the button waits for the answer" <|
                \_ ->
                    shown hanna
                        |> App.clickText "Follow"
                        |> (card "Hanna").sees [ tag "button", Selector.containing [ Selector.text "Follow" ], Selector.disabled True ]
           , test "says why following failed, and can be tried again" <|
                \_ ->
                    shown hanna
                        |> App.clickText "Follow"
                        |> answered (Follow.GotFollowResult (Err (World.refused "follow_not_allowed")))
                        |> Expect.all
                            [ (card "Hanna").sees [ class "follow-status-error", Selector.containing [ Selector.text "follow_not_allowed" ] ]
                            , (card "Hanna").sees [ tag "button", Selector.containing [ Selector.text "Follow" ], Selector.disabled False ]
                            ]
           , test "shows the new relationship once the list is read again" <|
                \_ ->
                    shown hanna
                        |> App.clickText "Follow"
                        |> answered (Follow.GotFollowResult (Ok ( Nothing, defaultFollow )))
                        |> send (listed Ada World.mainHost [ relation (Just APPROVED) Nothing ])
                        |> (card "Hanna").shows [ "Following", "Unfollow" ]
           , test "an answer for someone no longer listed changes nothing" <|
                \_ ->
                    people Ada
                        |> send (listed Ada World.mainHost [ World.mona ])
                        |> answered (Follow.GotFollowResult (Err (World.refused "follow_not_allowed")))
                        |> App.hides [ "follow_not_allowed" ]
           ]


longList : List Test
longList =
    let
        many : Int -> App
        many count =
            people Guest
                |> send (listed Guest World.mainHost (List.range 1 count |> List.map (\n -> World.user ("u" ++ String.fromInt n) ("user" ++ String.padLeft 4 '0' (String.fromInt n)))))

        cards : Int -> App -> Expect.Expectation
        cards count =
            App.onMain (Query.findAll [ class "user-card" ] >> Query.count (Expect.equal count))

        bottomSeen : App -> App
        bottomSeen =
            App.simulate (Event.custom "sentinelvisible" Encode.null) (Query.find [ tag "scroll-sentinel" ])
    in
    [ test "is shown a part at a time" <|
        \_ -> many 250 |> Expect.all [ cards 100, App.shows [ "Show more (150 left)" ] ]
    , test "grows as the end comes into view" <|
        \_ -> many 250 |> bottomSeen |> Expect.all [ cards 200, App.shows [ "Show more (50 left)" ] ]
    , test "says when it is all there" <|
        \_ ->
            many 250
                |> App.clickText "Show more"
                |> App.clickText "Show more"
                |> Expect.all [ cards 250, App.shows [ "All 250 shown" ], App.lacks [ tag "scroll-sentinel" ] ]
    , test "has no button when it is short" <|
        \_ -> many 20 |> Expect.all [ cards 20, App.hides [ "Show more", "shown" ] ]
    ]


searching : List Test
searching =
    let
        box : List Selector.Selector
        box =
            [ class "filter-search-input" ]

        holding : String -> App -> Expect.Expectation
        holding typed =
            App.onMain (Query.find box >> Query.has [ Selector.attribute (Attributes.value typed) ])

        found : Int -> String -> List ListedUser -> Page.Msg
        found generation source users =
            Page.GotUsers source Nothing generation (UsersLoaded users Nothing)
    in
    [ test "starts with the search in the address" <|
        \_ -> App.open Guest "/people?search_text=hann" |> holding "hann"
    , test "shows what the servers found" <|
        \_ ->
            people Guest
                |> send (listed Guest World.mainHost [ World.mona, hanna ])
                |> App.typeNth 0 "hann" box
                |> send (Page.SearchDebounceElapsed 1)
                |> send (found 1 World.mainHost [ RellmListedUser hanna ])
                |> Expect.all
                    [ (card "Hanna").sees []
                    , -- on her way out
                      App.sees [ Selector.attribute (Attributes.style "pointer-events" "none"), Selector.containing [ Selector.text "Mona Example" ] ]
                    ]
    , test "ignores the answer to an earlier search" <|
        \_ ->
            people Guest
                |> App.typeNth 0 "h" box
                |> App.typeNth 0 "hann" box
                |> send (Page.SearchDebounceElapsed 1)
                |> send (Page.SearchDebounceElapsed 2)
                |> send (found 1 World.mainHost [ RellmListedUser World.mona ])
                |> send (found 2 World.mainHost [ RellmListedUser hanna ])
                |> Expect.all [ App.hides [ "Mona Example" ], App.shows [ "Hanna Example" ] ]
    , test "looks on Mastodon and Bluesky too" <|
        \_ ->
            let
                setup : App.Setup
                setup =
                    App.setup Guest
            in
            App.openWith { setup | stored = World.networks } "/people"
                |> App.typeNth 0 "i" box
                |> send (Page.SearchDebounceElapsed 1)
                |> send (found 1 "mastodon:masto.test" [ MastodonListedUser { instanceHost = "masto.test", account = ivy } ])
                |> send (found 1 "bluesky:search" [ BlueskyListedUser jun ])
                |> Expect.all
                    [ App.sees [ tag "a", Selector.attribute (Attributes.href "/ivy@mastodon:masto.test"), Selector.containing [ Selector.text "⇄ Ivy Green" ], Selector.containing [ Selector.text "@ivy@masto.test" ] ]
                    , App.sees [ tag "a", Selector.containing [ Selector.text "⇄ @jun.sky.test" ] ]
                    ]
    , test "but not before something is typed" <|
        \_ ->
            let
                setup : App.Setup
                setup =
                    App.setup Guest
            in
            App.openWith { setup | stored = World.networks } "/people"
                |> send (found 0 "mastodon:masto.test" [ MastodonListedUser { instanceHost = "masto.test", account = ivy } ])
                |> App.hides [ "Ivy Green" ]
    , test "can be cleared with its button" <|
        \_ ->
            people Guest
                |> App.typeNth 0 "hann" box
                |> App.clickTitled "Clear search"
                |> Expect.all
                    [ holding ""
                    , App.lacks [ Selector.attribute (Attributes.title "Clear search") ]
                    ]
    , test "or with Escape" <|
        \_ ->
            people Guest
                |> App.typeNth 0 "hann" box
                |> App.simulate (Event.custom "keydown" (Encode.object [ ( "key", Encode.string "Escape" ) ])) (Query.find [ tag "main" ] >> Query.find box)
                |> holding ""
    ]


relations : List Test
relations =
    let
        answer : Resolver.Msg
        answer =
            Resolver.GotUser Nothing (Ok ( Nothing, { users = [ World.ada ], hasNextPage = Nothing } ))

        listing : Page.Msg
        listing =
            listed Guest World.mainHost [ hanna ]
    in
    List.concatMap
        (\( path, heading, ( resolved, found ) ) ->
            [ test (path ++ " says it is loading until the person is known") <|
                \_ -> App.open Guest path |> App.shows [ "Loading…" ]
            , test (path ++ " lists them under \"" ++ heading ++ "\" and the person's name") <|
                \_ ->
                    App.open Guest path
                        |> App.page (resolved answer)
                        |> App.page (found listing)
                        |> Expect.all
                            [ App.sees [ class "posts-page-heading", Selector.containing [ tag "h2", Selector.containing [ Selector.text heading ] ], Selector.containing [ Selector.text "Ada Example" ], Selector.containing [ Selector.attribute (Attributes.href "/ada") ] ]
                            , (card "Hanna").shows [ "Hanna Example" ]
                            ]
            , test (path ++ " stays loading while the person can't be read") <|
                \_ ->
                    App.open Guest path
                        |> App.page (resolved (Resolver.GotUser Nothing (Err (World.refused "not_found"))))
                        |> App.shows [ "Loading…" ]
            ]
        )
        [ ( "/ada/followers"
          , "Followers"
          , ( Pages.UsernameOrCustomTab_.Followers.ResolverMsg >> Gen.Msg.UsernameOrCustomTab___Followers
            , Pages.UsernameOrCustomTab_.Followers.ListingMsg >> Gen.Msg.UsernameOrCustomTab___Followers
            )
          )
        , ( "/ada/following"
          , "Following"
          , ( Pages.UsernameOrCustomTab_.Following.ResolverMsg >> Gen.Msg.UsernameOrCustomTab___Following
            , Pages.UsernameOrCustomTab_.Following.ListingMsg >> Gen.Msg.UsernameOrCustomTab___Following
            )
          )
        , ( "/ada/friends"
          , "Friends"
          , ( Pages.UsernameOrCustomTab_.Friends.ResolverMsg >> Gen.Msg.UsernameOrCustomTab___Friends
            , Pages.UsernameOrCustomTab_.Friends.ListingMsg >> Gen.Msg.UsernameOrCustomTab___Friends
            )
          )
        , ( "/user/ada1/followers"
          , "Followers"
          , ( Pages.User.UserId_.Followers.ResolverMsg >> Gen.Msg.User__UserId___Followers
            , Pages.User.UserId_.Followers.ListingMsg >> Gen.Msg.User__UserId___Followers
            )
          )
        , ( "/user/ada1/following"
          , "Following"
          , ( Pages.User.UserId_.Following.ResolverMsg >> Gen.Msg.User__UserId___Following
            , Pages.User.UserId_.Following.ListingMsg >> Gen.Msg.User__UserId___Following
            )
          )
        , ( "/user/ada1/friends"
          , "Friends"
          , ( Pages.User.UserId_.Friends.ResolverMsg >> Gen.Msg.User__UserId___Friends
            , Pages.User.UserId_.Friends.ListingMsg >> Gen.Msg.User__UserId___Friends
            )
          )
        ]
        ++ List.map
            (\path -> test (path ++ " is nobody's: the name is a page's") <| \_ -> App.open Guest path |> App.shows [ "\"sessions\" isn't a user." ])
            [ "/sessions/followers", "/sessions/following", "/sessions/friends" ]


networks : List Test
networks =
    let
        followers : Pages.UsernameOrCustomTab_.Followers.Msg -> App -> App
        followers =
            Gen.Msg.UsernameOrCustomTab___Followers >> App.page

        followed : Pages.UsernameOrCustomTab_.Following.Msg -> App -> App
        followed =
            Gen.Msg.UsernameOrCustomTab___Following >> App.page

        others : List ListedUser
        others =
            [ MastodonListedUser { instanceHost = "masto.test", account = { ivy | id = "78", username = "kai", displayName = Nothing } } ]

        heading : String -> String -> App -> Expect.Expectation
        heading word name =
            App.sees [ class "posts-page-heading", Selector.containing [ Selector.text word ], Selector.containing [ Selector.text name ] ]
    in
    [ test "a Mastodon account's followers" <|
        \_ ->
            App.open Guest "/ivy@mastodon:masto.test/followers"
                |> followers (Pages.UsernameOrCustomTab_.Followers.GotMastodonAccount "masto.test" (Ok ivy))
                |> followers (Pages.UsernameOrCustomTab_.Followers.ListingMsg (Page.GotUsers "mastodon:masto.test" Nothing 0 (UsersLoaded others Nothing)))
                |> Expect.all
                    [ heading "Followers" "@ivy@masto.test"
                    , App.shows [ "⇄ @kai@masto.test" ]
                    , App.onMain (Query.hasNot [ class "filter-search-input" ])
                    ]
    , test "whom a Mastodon account follows" <|
        \_ ->
            App.open Guest "/ivy@mastodon:masto.test/following"
                |> followed (Pages.UsernameOrCustomTab_.Following.GotMastodonAccount "masto.test" (Ok ivy))
                |> followed (Pages.UsernameOrCustomTab_.Following.ListingMsg (Page.GotUsers "mastodon:masto.test" Nothing 0 (UsersLoaded others Nothing)))
                |> Expect.all [ heading "Following" "@ivy@masto.test", App.shows [ "⇄ @kai@masto.test" ] ]
    , test "says so when there is no such Mastodon account" <|
        \_ ->
            Expect.all
                [ \_ ->
                    App.open Guest "/ivy@mastodon:masto.test/followers"
                        |> followers (Pages.UsernameOrCustomTab_.Followers.GotMastodonAccount "masto.test" (Err (Http.BadStatus 404)))
                        |> App.shows [ "\"ivy\" isn't a user." ]
                , \_ ->
                    App.open Guest "/ivy@mastodon:masto.test/following"
                        |> followed (Pages.UsernameOrCustomTab_.Following.GotMastodonAccount "masto.test" (Err (Http.BadStatus 404)))
                        |> App.shows [ "\"ivy\" isn't a user." ]
                ]
                ()
    , test "a Bluesky account's followers and follows need no lookup" <|
        \_ ->
            Expect.all
                [ \_ ->
                    App.open Guest "/jun.sky.test@bluesky/followers"
                        |> followers (Pages.UsernameOrCustomTab_.Followers.ListingMsg (Page.GotUsers "bluesky:jun.sky.test" Nothing 0 (UsersLoaded [ BlueskyListedUser { jun | handle = "lee.sky.test", displayName = Just "Lee" } ] Nothing)))
                        |> Expect.all [ heading "Followers" "@jun.sky.test", App.shows [ "⇄ Lee", "@lee.sky.test" ] ]
                , \_ -> App.open Guest "/jun.sky.test@bluesky/following" |> heading "Following" "@jun.sky.test"
                ]
                ()
    ]
