module NetworkPagesTests exposing (suite)

{-| Bluesky's and Mastodon's posts and profiles, as this app shows them.
-}

import Components.Bluesky.BlueskyPostPage as BlueskyPost
import Components.Bluesky.BlueskyUserProfilePage as BlueskyProfile
import Components.Mastodon.MastodonPostPage as MastodonPost
import Components.Mastodon.MastodonUserProfilePage as MastodonProfile
import Expect
import Gen.Msg
import Html.Attributes as Attributes
import Http
import Pages.Post.PostId_ as PostRoute
import Pages.UsernameOrCustomTab_ as ProfileRoute
import Proto.Rellm exposing (Post)
import Shared.Federation.Bluesky exposing (ActorProfile)
import Shared.Federation.Mastodon exposing (Account)
import Support.App as App exposing (App)
import Support.World as World exposing (Viewer(..))
import Test exposing (Test, describe, test)
import Test.Html.Selector as Selector


suite : Test
suite =
    describe "Other networks' pages"
        [ describe "a Bluesky post" blueskyPostTests
        , describe "a Mastodon post" mastodonPostTests
        , describe "a Bluesky profile" blueskyProfileTests
        , describe "a Mastodon profile" mastodonProfileTests
        ]


{-| Ada, with her Bluesky and Mastodon accounts connected.
-}
connected : String -> App
connected =
    let
        ada : App.Setup
        ada =
            App.setup Ada
    in
    App.openWith { ada | stored = World.networks }


networkPost : String -> String -> String -> Maybe String -> Post
networkPost id username text link =
    let
        plain : Post
        plain =
            World.post id (World.user username username) ""
    in
    { plain | title = Nothing, content = Just text, link = link, createdAt = Just (World.timestamp -60000) }


withPicture : Post -> Post
withPicture post =
    { post | media = [ World.mediaReference (World.media "https://cdn.test/cat.png" World.ada "image/png") ] }


offline : Result Http.Error a
offline =
    Err Http.NetworkError


blueskyPostTests : List Test
blueskyPostTests =
    let
        send : BlueskyPost.Msg -> App -> App
        send =
            PostRoute.BlueskyPostMsg >> Gen.Msg.Post__PostId_ >> App.page

        skyPost : String -> Post
        skyPost author =
            networkPost "at://did:plc:ada/app.bsky.feed.post/r1" author "From the sky" Nothing

        got : Post -> Bool -> List Post -> List Post -> App -> App
        got post sensitive ancestors replies =
            send (BlueskyPost.GotPost ( "", "" ) (Ok ( Nothing, ( post, sensitive ), { ancestors = ancestors, replies = replies } )))
    in
    [ test "is read by anyone, with what it answers and its replies" <|
        \_ ->
            App.open Guest "/post/did:plc:ada~r1@bluesky"
                |> got (skyPost "bo.sky.test")
                    False
                    [ networkPost "at://did:plc:bo/app.bsky.feed.post/r0" "bo.sky.test" "Before" Nothing ]
                    [ networkPost "at://did:plc:bo/app.bsky.feed.post/r2" "bo.sky.test" "After" Nothing ]
                |> Expect.all
                    [ App.shows [ "⇄ Bluesky", "bo.sky.test", "Replies" ]
                    , App.reads "From the sky"
                    , App.reads "Before"
                    , App.reads "After"
                    , App.hides [ "Reply", "Edit", "Delete" ]
                    ]
    , test "can be answered from a connected account" <|
        \_ ->
            connected "/post/did:plc:ada~r1@bluesky"
                |> got (skyPost "bo.sky.test") False [] []
                |> Expect.all [ App.shows [ "Reply" ], App.hides [ "Edit", "Delete" ], App.clickText "Reply" >> App.sees [ Selector.class "markdown-panel", Selector.containing [ Selector.text "Reply" ] ] ]
    , test "one's own can be edited within five minutes, and deleted" <|
        \_ ->
            let
                mine : Post
                mine =
                    skyPost "ada.sky.test"
            in
            Expect.all
                [ \open -> open |> got mine False [] [] |> App.shows [ "Edit", "Delete" ]
                , \open -> open |> got { mine | createdAt = Just (World.timestamp -360000) } False [] [] |> Expect.all [ App.hides [ "Edit" ], App.shows [ "Delete" ] ]
                , \open -> open |> got { mine | updatedAt = mine.createdAt } False [] [] |> App.hides [ "Edit" ]
                , \open -> open |> got mine False [] [] |> App.clickText "Delete" |> App.sees [ Selector.text "Delete Post?" ]
                ]
                (connected "/post/did:plc:ada~r1@bluesky")
    , test "sensitive pictures wait to be asked for" <|
        \_ ->
            App.open Guest "/post/did:plc:ada~r1@bluesky"
                |> got (withPicture (skyPost "bo.sky.test")) True [] []
                |> Expect.all
                    [ App.shows [ "This post contains sensitive media. Click to view." ]
                    , send BlueskyPost.RevealSensitiveMediaClicked >> App.hides [ "This post contains sensitive media." ]
                    ]
    , test "one that can't be read says so" <|
        \_ -> App.open Guest "/post/did:plc:ada~r1@bluesky" |> send (BlueskyPost.GotPost ( "", "" ) offline) |> App.shows [ "Couldn't load this post." ]
    ]


mastodonPostTests : List Test
mastodonPostTests =
    let
        send : MastodonPost.Msg -> App -> App
        send =
            PostRoute.MastodonPostMsg >> Gen.Msg.Post__PostId_ >> App.page

        status : String -> Post
        status author =
            networkPost "77" author "From the herd" (Just "https://masto.test/@ada/77")

        got : Post -> Bool -> List Post -> App -> App
        got post sensitive replies =
            send (MastodonPost.GotPost (Ok ( post, sensitive, { ancestors = [], replies = replies } )))
    in
    [ test "is read by anyone, and links to the original" <|
        \_ ->
            App.open Guest "/post/77@mastodon:masto.test"
                |> got (status "bo@masto.test") False [ networkPost "78" "cy@masto.test" "After" Nothing ]
                |> Expect.all
                    [ App.shows [ "⇄ Mastodon", "View original: masto.test/@ada/77", "Replies" ]
                    , App.sees [ Selector.attribute (Attributes.href "https://masto.test/@ada/77") ]
                    , App.reads "From the herd"
                    , App.reads "After"
                    , App.hides [ "Reply", "Edit", "Delete" ]
                    ]
    , test "one's own can be edited and deleted" <|
        \_ ->
            connected "/post/77@mastodon:masto.test"
                |> got (status "ada@masto.test") False []
                |> Expect.all
                    [ App.shows [ "Reply", "Edit", "Delete" ]
                    , App.clickText "Edit" >> App.sees [ Selector.class "markdown-panel", Selector.containing [ Selector.attribute (Attributes.value "From the herd") ] ]
                    ]
    , test "sensitive pictures wait to be asked for" <|
        \_ ->
            App.open Guest "/post/77@mastodon:masto.test"
                |> got (withPicture (status "bo@masto.test")) True []
                |> Expect.all
                    [ App.shows [ "This post contains sensitive media. Click to view." ]
                    , send MastodonPost.RevealSensitiveMediaClicked >> App.hides [ "This post contains sensitive media." ]
                    ]
    , test "one that can't be read says so" <|
        \_ -> App.open Guest "/post/77@mastodon:masto.test" |> send (MastodonPost.GotPost offline) |> App.shows [ "Couldn't load this post." ]
    ]


blueskyProfileTests : List Test
blueskyProfileTests =
    let
        send : BlueskyProfile.Msg -> App -> App
        send =
            ProfileRoute.BlueskyProfileMsg >> Gen.Msg.UsernameOrCustomTab_ >> App.page

        sendAll : List BlueskyProfile.Msg -> App -> App
        sendAll messages app =
            List.foldl send app messages

        profile : String -> ActorProfile
        profile handle =
            { handle = handle, displayName = Just "Bo of the Sky", avatarUrl = Nothing, description = Just "Up high", followersCount = 3, followsCount = 4, postsCount = 5 }

        visited : String -> App
        visited handle =
            connected ("/" ++ handle ++ "@bluesky") |> send (BlueskyProfile.GotProfile ( "", "" ) (Ok ( Nothing, profile handle )))
    in
    [ test "says who they are" <|
        \_ -> visited "bo.sky.test" |> App.shows [ "@bo.sky.test", "Bo of the Sky", "Recent Posts", "Followers", "Following" ]
    , test "can be followed and unfollowed" <|
        \_ ->
            visited "bo.sky.test"
                |> send (BlueskyProfile.GotFollowState "ada.sky.test" (Ok ( Nothing, { did = "did:plc:bo", followUri = Nothing } )))
                |> App.clickText "Follow"
                |> Expect.all
                    [ send (BlueskyProfile.GotFollowResult "ada.sky.test" (Ok ( Nothing, { did = "did:plc:bo", followUri = Just "at://follow" } ))) >> App.shows [ "Unfollow" ]
                    , send (BlueskyProfile.GotFollowResult "ada.sky.test" offline) >> Expect.all [ App.hides [ "Unfollow" ], App.shows [ "Couldn't reach the server." ] ]
                    ]
    , test "one's own is edited in place" <|
        \_ ->
            visited "ada.sky.test"
                |> App.clickText "Edit Profile"
                |> send (BlueskyProfile.GotOwnProfile (Ok ( Nothing, { displayName = "Ada", description = "Old words", otherFields = [], cid = Nothing } )))
                |> sendAll [ BlueskyProfile.DisplayNameChanged "Ada B.", BlueskyProfile.DescriptionChanged "New words" ]
                |> Expect.all
                    [ App.sees [ Selector.attribute (Attributes.value "Ada B.") ]
                    , App.sees [ Selector.attribute (Attributes.value "New words") ]
                    , App.clickText "Cancel" >> App.shows [ "Edit Profile" ]
                    , App.clickText "Save" >> send (BlueskyProfile.GotProfileSaved offline) >> App.shows [ "Couldn't reach the server." ]
                    , App.clickText "Save" >> send (BlueskyProfile.GotProfileSaved (Ok Nothing)) >> App.shows [ "Edit Profile" ]
                    ]
    , test "one that can't be read says so" <|
        \_ -> connected "/bo.sky.test@bluesky" |> send (BlueskyProfile.GotProfile ( "", "" ) offline) |> App.shows [ "Couldn't load this profile." ]
    ]


mastodonProfileTests : List Test
mastodonProfileTests =
    let
        send : MastodonProfile.Msg -> App -> App
        send =
            ProfileRoute.MastodonProfileMsg >> Gen.Msg.UsernameOrCustomTab_ >> App.page

        sendAll : List MastodonProfile.Msg -> App -> App
        sendAll messages app =
            List.foldl send app messages

        account : String -> Account
        account username =
            { id = "9", username = username, displayName = Just "Bo of the Herd", note = Just "<p>Down low</p>", avatarUrl = Nothing, followersCount = 6, followingCount = 7, statusesCount = 8, locked = False }

        visited : String -> App
        visited username =
            connected ("/" ++ username ++ "@mastodon:masto.test") |> send (MastodonProfile.GotAccount (Ok (account username)))
    in
    [ test "says who they are" <|
        \_ -> visited "bo" |> App.shows [ "@bo@masto.test", "Bo of the Herd", "Recent Posts", "Followers", "Following" ]
    , test "can be followed, which a locked account has to approve" <|
        \_ ->
            visited "bo"
                |> send (MastodonProfile.GotFollowState "mastodon:masto.test/ada" (Ok ( Nothing, { following = False, requested = False } )))
                |> App.clickText "Follow"
                |> Expect.all
                    [ send (MastodonProfile.GotFollowResult "mastodon:masto.test/ada" (Ok ( Nothing, { following = True, requested = False } ))) >> App.shows [ "Unfollow" ]
                    , send (MastodonProfile.GotFollowResult "mastodon:masto.test/ada" (Ok ( Nothing, { following = False, requested = True } ))) >> App.shows [ "Request" ]
                    , send (MastodonProfile.GotFollowResult "mastodon:masto.test/ada" offline) >> App.shows [ "Couldn't reach the server." ]
                    ]
    , test "one's own is edited in place" <|
        \_ ->
            visited "ada"
                |> App.clickText "Edit Profile"
                |> send (MastodonProfile.GotOwnProfile (Ok ( Nothing, { displayName = "Ada", note = "Old words" } )))
                |> sendAll [ MastodonProfile.DisplayNameChanged "Ada B.", MastodonProfile.NoteChanged "New words" ]
                |> Expect.all
                    [ App.sees [ Selector.attribute (Attributes.value "Ada B.") ]
                    , App.sees [ Selector.attribute (Attributes.value "New words") ]
                    , App.clickText "Cancel" >> App.shows [ "Edit Profile" ]
                    , App.clickText "Save" >> send (MastodonProfile.GotProfileSaved offline) >> App.shows [ "Couldn't reach the server." ]
                    , App.clickText "Save" >> send (MastodonProfile.GotProfileSaved (Ok Nothing)) >> App.shows [ "Edit Profile" ]
                    ]
    , test "one that can't be read says so" <|
        \_ -> connected "/bo@mastodon:masto.test" |> send (MastodonProfile.GotAccount offline) |> App.shows [ "Couldn't load this profile." ]
    ]
