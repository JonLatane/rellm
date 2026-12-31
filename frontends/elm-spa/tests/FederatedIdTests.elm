module FederatedIdTests exposing (suite)

{-| The IDs stars and saves go by on every Rellm server: `Shared.Federation.PostId` and, for media, `MediaId`. The same cases as the
backend's `federated_post_id_marshaling.rs` and the native apps' `FederatedPostId` tests.
-}

import Expect
import Proto.Rellm exposing (Post, defaultMedia, defaultPost)
import Shared.Federation.MediaId as MediaId
import Shared.Federation.PostId as PostId
import Test exposing (Test, describe, test)


status : String -> Maybe String -> Post
status id link =
    { defaultPost | id = id, link = link }


suite : Test
suite =
    describe "federated IDs"
        [ describe "PostId.forPost"
            [ test "a Rellm post is its ID at its server, whose name is lower case" <|
                \_ -> PostId.forPost "Rellm.org" (status "8bL" Nothing) |> Expect.equal "8bL@rellm.org"
            , test "a status read on its own instance" <|
                \_ -> PostId.forPost "mastodon:mastodon.social" (status "123" (Just "https://mastodon.social/@ann/123")) |> Expect.equal "123@mastodon:mastodon.social"
            , test "a status read through another instance goes by the ID it was posted under" <|
                \_ -> PostId.forPost "mastodon:other.example" (status "999" (Just "https://mastodon.social/@ann/123")) |> Expect.equal "123@mastodon:mastodon.social"
            , test "a status known only by its ActivityPub address, of either form" <|
                \_ ->
                    [ "https://mastodon.social/users/ann/statuses/123", "https://Mastodon.social/ap/users/456/statuses/123" ]
                        |> List.map (\uri -> PostId.forPost "mastodon:other.example" (status "999" (Just uri)))
                        |> Expect.equal [ "123@mastodon:mastodon.social", "123@mastodon:mastodon.social" ]
            , test "an instance's page for someone else's status isn't its origin" <|
                \_ -> PostId.forPost "mastodon:other.example" (status "999" (Just "https://other.example/@ann@mastodon.social/999")) |> Expect.equal "999@mastodon:other.example"
            , test "an address Mastodon wouldn't make leaves the reading instance's ID" <|
                \_ -> PostId.forPost "mastodon:other.example" (status "999" (Just "https://peertube.example/w/abc")) |> Expect.equal "999@mastodon:other.example"
            , test "a Bluesky post, there and back" <|
                \_ ->
                    let
                        uri : String
                        uri =
                            "at://did:plc:abc/app.bsky.feed.post/3kxyz"
                    in
                    ( PostId.forPost "bluesky:" (status uri Nothing), PostId.hostAndId (PostId.forPost "bluesky:" (status uri Nothing)) )
                        |> Expect.equal ( "did:plc:abc~3kxyz@bluesky", Just ( "bluesky:", uri ) )
            ]
        , describe "PostId.hostAndId"
            [ test "a status's host keeps its network" <|
                \_ -> PostId.hostAndId "123@mastodon:mastodon.social" |> Expect.equal (Just ( "mastodon:mastodon.social", "123" ))
            , test "half an ID isn't one" <|
                \_ -> List.map PostId.hostAndId [ "", "abc", "@rellm.org", "abc@", "a@b@c" ] |> Expect.equal (List.repeat 5 Nothing)
            ]
        , describe "MediaId"
            [ test "a media item doesn't share its ID with a post" <|
                \_ ->
                    PostId.forPost "rellm.org" (MediaId.asPost { defaultMedia | id = "8bL" })
                        |> Expect.all [ Expect.notEqual (PostId.forPost "rellm.org" (status "8bL" Nothing)), MediaId.isMedia >> Expect.equal True ]
            , test "its own server is asked for it by its plain ID" <|
                \_ -> MediaId.mediaIdOn "Rellm.org" "media:8bL@rellm.org" |> Expect.equal "8bL"
            , test "any other server by the ID with its host" <|
                \_ -> MediaId.mediaIdOn "bullcity.social" "media:8bL@rellm.org" |> Expect.equal "8bL@rellm.org"
            , test "and what either answers is the same item" <|
                \_ ->
                    ( MediaId.named "rellm.org" "8bL", MediaId.named "bullcity.social" "8bL@rellm.org" )
                        |> Expect.equal ( "media:8bL@rellm.org", "media:8bL@rellm.org" )
            ]
        ]
