module Federation.BlueskyTests exposing (suite)

import Dict
import Expect
import Json.Decode as Decode
import Json.Encode as Encode
import Components.Posts as Posts
import Proto.Rellm exposing (defaultPost, unwrapMediaReference, unwrapPost)
import Proto.Rellm.PostContext exposing (PostContext(..))
import Proto.Rellm.Visibility exposing (Visibility(..))
import Shared.Conversions exposing (int64ToInt)
import Shared.Federation.Bluesky as Bluesky
import Support.BlueskyFactory as Factory exposing (defaultOverrides)
import Test exposing (Test, describe, test)


suite : Test
suite =
    describe "Shared.Federation.Bluesky"
        [ describe "paging"
            [ test "a feed response's cursor comes back with its posts" <|
                \_ ->
                    """{"feed":[1,2,3],"cursor":"abc123"}"""
                        |> Decode.decodeString (Bluesky.feedPageDecoder Decode.int)
                        |> Expect.equal (Ok ( [ 1, 2, 3 ], Just "abc123" ))
            , test "a response without a cursor is the last page" <|
                \_ ->
                    """{"feed":[1]}"""
                        |> Decode.decodeString (Bluesky.feedPageDecoder Decode.int)
                        |> Expect.equal (Ok ( [ 1 ], Nothing ))
            , test "an empty cursor is no cursor" <|
                \_ ->
                    """{"feed":[1],"cursor":""}"""
                        |> Decode.decodeString (Bluesky.feedPageDecoder Decode.int)
                        |> Expect.equal (Ok ( [ 1 ], Nothing ))
            , test "a cursor is passed on percent-encoded, none adds nothing" <|
                \_ ->
                    ( Bluesky.cursorParam (Just "2024-01-01T00:00:00.000Z::abc/def"), Bluesky.cursorParam Nothing )
                        |> Expect.equal ( "&cursor=2024-01-01T00%3A00%3A00.000Z%3A%3Aabc%2Fdef", "" )
            ]
        , describe "decoder"
            [ test "turns link and tag facets into Markdown links, counting UTF-8 bytes (not characters)" <|
                \_ ->
                    let
                        -- Each "é" is 2 bytes, so "#music" is bytes 9-15 and "youtu.be/ab…" (its "…" is 3) 16-30.
                        json : String
                        json =
                            """{"post":{"uri":"at://did:plc:abc/app.bsky.feed.post/x","author":{"handle":"a.bsky.social"},"record":{"text":"café é #music youtu.be/ab…","createdAt":"2023-04-05T12:00:00.000Z","facets":[{"index":{"byteStart":9,"byteEnd":15},"features":[{"$type":"app.bsky.richtext.facet#tag","tag":"music"}]},{"index":{"byteStart":16,"byteEnd":30},"features":[{"$type":"app.bsky.richtext.facet#link","uri":"https://youtu.be/abcdefg"}]}]}}}"""
                    in
                    json
                        |> Decode.decodeString Bluesky.decoder
                        |> Result.map .text
                        |> Expect.equal (Ok "café é [#music](https://bsky.app/hashtag/music) [youtu.be/ab…](https://youtu.be/abcdefg)")
            , test "a facet that partly overlaps an earlier one is skipped" <|
                \_ ->
                    """{"post":{"uri":"at://did:plc:abc/app.bsky.feed.post/x","author":{"handle":"a.bsky.social"},"record":{"text":"abcdef","createdAt":"2023-04-05T12:00:00.000Z","facets":[{"index":{"byteStart":0,"byteEnd":4},"features":[{"$type":"app.bsky.richtext.facet#link","uri":"https://a.example"}]},{"index":{"byteStart":2,"byteEnd":6},"features":[{"$type":"app.bsky.richtext.facet#link","uri":"https://b.example"}]}]}}}"""
                        |> Decode.decodeString Bluesky.decoder
                        |> Result.map .text
                        |> Expect.equal (Ok "[abcd](https://a.example)ef")
            , test "a link facet right after a ! doesn't become a Markdown image" <|
                \_ ->
                    """{"post":{"uri":"at://did:plc:abc/app.bsky.feed.post/x","author":{"handle":"a.bsky.social"},"record":{"text":"!x.co/a","createdAt":"2023-04-05T12:00:00.000Z","facets":[{"index":{"byteStart":1,"byteEnd":7},"features":[{"$type":"app.bsky.richtext.facet#link","uri":"https://x.co/a"}]}]}}}"""
                        |> Decode.decodeString Bluesky.decoder
                        |> Result.map .text
                        |> Expect.equal (Ok "\\![x.co/a](https://x.co/a)")
            , test "a mention facet is left as plain @handle text (markdown.js links it to the Rellm profile)" <|
                \_ ->
                    """{"post":{"uri":"at://did:plc:abc/app.bsky.feed.post/x","author":{"handle":"a.bsky.social"},"record":{"text":"hi @bob.example","createdAt":"2023-04-05T12:00:00.000Z","facets":[{"index":{"byteStart":3,"byteEnd":15},"features":[{"$type":"app.bsky.richtext.facet#mention","did":"did:plc:bob"}]}]}}}"""
                        |> Decode.decodeString Bluesky.decoder
                        |> Result.map .text
                        |> Expect.equal (Ok "hi @bob.example")
            , test "a link card whose URL the text doesn't link is appended as a Markdown link" <|
                \_ ->
                    """{"post":{"uri":"at://did:plc:abc/app.bsky.feed.post/x","author":{"handle":"a.bsky.social"},"record":{"text":"watch this","createdAt":"2023-04-05T12:00:00.000Z","embed":{"$type":"app.bsky.embed.external","external":{"uri":"https://youtu.be/abc","title":"A [video]"}}}}}"""
                        |> Decode.decodeString Bluesky.decoder
                        |> Result.map .text
                        |> Expect.equal (Ok "watch this\n\n[A \\[video\\]](https://youtu.be/abc)")
            , test "a link card whose URL a facet already links isn't appended again" <|
                \_ ->
                    """{"post":{"uri":"at://did:plc:abc/app.bsky.feed.post/x","author":{"handle":"a.bsky.social"},"record":{"text":"youtu.be/ab...","createdAt":"2023-04-05T12:00:00.000Z","facets":[{"index":{"byteStart":0,"byteEnd":14},"features":[{"$type":"app.bsky.richtext.facet#link","uri":"https://youtu.be/abc"}]}],"embed":{"$type":"app.bsky.embed.external","external":{"uri":"https://youtu.be/abc","title":"A video"}}}}}"""
                        |> Decode.decodeString Bluesky.decoder
                        |> Result.map .text
                        |> Expect.equal (Ok "[youtu.be/ab...](https://youtu.be/abc)")
            , test "a facet outside the text is ignored" <|
                \_ ->
                    """{"post":{"uri":"at://did:plc:abc/app.bsky.feed.post/x","author":{"handle":"a.bsky.social"},"record":{"text":"hi","createdAt":"2023-04-05T12:00:00.000Z","facets":[{"index":{"byteStart":5,"byteEnd":9},"features":[{"$type":"app.bsky.richtext.facet#tag","tag":"x"}]}]}}}"""
                        |> Decode.decodeString Bluesky.decoder
                        |> Result.map .text
                        |> Expect.equal (Ok "hi")
            , test "decodes a real-shaped feedViewPost into the same value `toPost` would get directly" <|
                \_ ->
                    Factory.feedViewPostJson defaultOverrides
                        |> Decode.decodeString Bluesky.decoder
                        |> Expect.equal (Ok (Factory.feedPost defaultOverrides))
            , test "no top-level reply key means isReply is False" <|
                \_ ->
                    Factory.feedViewPostJson { defaultOverrides | isReply = False }
                        |> Decode.decodeString Bluesky.decoder
                        |> Result.map .isReply
                        |> Expect.equal (Ok False)
            , test "a top-level reply key (whatever it contains) means isReply is True" <|
                \_ ->
                    Factory.feedViewPostJson { defaultOverrides | isReply = True }
                        |> Decode.decodeString Bluesky.decoder
                        |> Result.map .isReply
                        |> Expect.equal (Ok True)
            , test "a missing displayName decodes to no real name" <|
                \_ ->
                    Factory.feedViewPostJson { defaultOverrides | displayName = Nothing }
                        |> Decode.decodeString Bluesky.decoder
                        |> Result.map .authorDisplayName
                        |> Expect.equal (Ok Nothing)
            , test "decodes an app.bsky.embed.images#view embed's images" <|
                \_ ->
                    let
                        overrides : Factory.Overrides
                        overrides =
                            { defaultOverrides
                                | images =
                                    [ { url = "https://cdn.bsky.app/img/feed_fullsize/1.jpg"
                                      , alt = Just "A photo of a dog"
                                      , width = Just 1600
                                      , height = Just 900
                                      }
                                    ]
                            }
                    in
                    Factory.feedViewPostJson overrides
                        |> Decode.decodeString Bluesky.decoder
                        |> Expect.equal (Ok (Factory.feedPost overrides))
            , test "decodes an app.bsky.embed.video#view embed into a BlueskyVideo, and toPost into a video/* MediaReference with the HLS playlist as its url" <|
                \_ ->
                    let
                        json : String
                        json =
                            """{"post":{"uri":"at://did:plc:abc/app.bsky.feed.post/x","author":{"handle":"a.bsky.social"},"record":{"text":"clip","createdAt":"2023-04-05T12:00:00.000Z"},"embed":{"$type":"app.bsky.embed.video#view","cid":"bafk","playlist":"https://video.bsky.app/watch/did%3Aplc%3Aabc/bafk/playlist.m3u8","thumbnail":"https://video.bsky.app/watch/did%3Aplc%3Aabc/bafk/thumbnail.jpg","alt":"A cat","aspectRatio":{"width":9,"height":16}}}}"""

                        decoded : Result Decode.Error Bluesky.FeedPost
                        decoded =
                            Decode.decodeString Bluesky.decoder json
                    in
                    Expect.all
                        [ Result.map (.video >> Maybe.map .playlist) >> Expect.equal (Ok (Just "https://video.bsky.app/watch/did%3Aplc%3Aabc/bafk/playlist.m3u8"))
                        , Result.map (.images >> List.length) >> Expect.equal (Ok 0)
                        , Result.map (Bluesky.toPost >> .media >> List.map (\m -> ( m.url, m.name, List.map .contentType m.sizes )))
                            >> Expect.equal (Ok [ ( Just "https://video.bsky.app/watch/did%3Aplc%3Aabc/bafk/playlist.m3u8", Just "A cat", [ "video/*" ] ) ])
                        ]
                        decoded
            , test "decodes a recordWithMedia#view's video, and a quoted viewRecord's video embed" <|
                \_ ->
                    let
                        withMedia : String
                        withMedia =
                            """{"post":{"uri":"at://did:plc:a/app.bsky.feed.post/1","author":{"handle":"a.bsky.social"},"record":{"text":"q","createdAt":"2023-04-05T12:00:00.000Z"},"embed":{"$type":"app.bsky.embed.recordWithMedia#view","media":{"$type":"app.bsky.embed.video#view","playlist":"https://video.bsky.app/watch/d/c/playlist.m3u8"}}}}"""

                        quoted : String
                        quoted =
                            """{"post":{"uri":"at://did:plc:a/app.bsky.feed.post/1","author":{"handle":"a.bsky.social"},"record":{"text":"q","createdAt":"2023-04-05T12:00:00.000Z","embed":{"record":{"uri":"at://did:plc:b/app.bsky.feed.post/2"}}},"embed":{"$type":"app.bsky.embed.record#view","record":{"$type":"app.bsky.embed.record#viewRecord","uri":"at://did:plc:b/app.bsky.feed.post/2","author":{"handle":"b.bsky.social"},"value":{"text":"v","createdAt":"2023-04-05T12:00:00.000Z"},"embeds":[{"$type":"app.bsky.embed.video#view","playlist":"https://video.bsky.app/watch/d/c/playlist.m3u8"}]}}}}"""
                    in
                    Expect.all
                        [ \_ -> Decode.decodeString Bluesky.decoder withMedia |> Result.map (.video >> Maybe.map .playlist) |> Expect.equal (Ok (Just "https://video.bsky.app/watch/d/c/playlist.m3u8"))
                        , \_ ->
                            Decode.decodeString Bluesky.decoder quoted
                                |> Result.map (Bluesky.toPost >> .quotedPost >> Maybe.map (unwrapPost >> .media >> List.length))
                                |> Expect.equal (Ok (Just 1))
                        ]
                        ()
            , test "a sensitive post's video is hidden behind the placeholder unless the post's own page reveals it" <|
                \_ ->
                    let
                        post : Bluesky.FeedPost
                        post =
                            Factory.feedPost { defaultOverrides | sensitive = True }

                        withVideo : Bluesky.FeedPost
                        withVideo =
                            { post | video = Just { playlist = "https://video.bsky.app/watch/d/c/playlist.m3u8", thumbnail = Nothing, alt = Nothing, width = Nothing, height = Nothing } }
                    in
                    ( List.length (Bluesky.toPost withVideo).media, (Bluesky.toPost withVideo).media |> List.map .url, (Bluesky.toPostIncludingSensitiveMedia withVideo).media |> List.map .url )
                        |> Expect.equal ( 1, [ Nothing ], [ Just "https://video.bsky.app/watch/d/c/playlist.m3u8" ] )
            , test "a post with no embed at all decodes to an empty images list" <|
                \_ ->
                    Factory.feedViewPostJson defaultOverrides
                        |> Decode.decodeString Bluesky.decoder
                        |> Result.map .images
                        |> Expect.equal (Ok [])
            , test "a self-applied label decodes sensitive as True" <|
                \_ ->
                    Factory.feedViewPostJson { defaultOverrides | sensitive = True }
                        |> Decode.decodeString Bluesky.decoder
                        |> Result.map .sensitive
                        |> Expect.equal (Ok True)
            , test "no labels key at all decodes sensitive as False" <|
                \_ ->
                    Factory.feedViewPostJson defaultOverrides
                        |> Decode.decodeString Bluesky.decoder
                        |> Result.map .sensitive
                        |> Expect.equal (Ok False)
            , test "decodes likeCount/replyCount -- AT Proto's own real, public, server-aggregated counts" <|
                \_ ->
                    Factory.feedViewPostJson { defaultOverrides | likeCount = 42, replyCount = 7 }
                        |> Decode.decodeString Bluesky.decoder
                        |> Result.map (\p -> ( p.likeCount, p.replyCount ))
                        |> Expect.equal (Ok ( 42, 7 ))
            ]
        , describe "toPost"
            [ test "id is the bare at:// URI, unnamespaced -- the synthetic host alongside it (never id alone) is what disambiguates it from a real Rellm post id" <|
                \_ ->
                    Factory.feedPost defaultOverrides
                        |> Bluesky.toPost
                        |> .id
                        |> Expect.equal "at://did:plc:abc123/app.bsky.feed.post/xyz789"
            , test "is always GLOBALPUBLIC -- AT Protocol has no private-post concept" <|
                \_ ->
                    Factory.feedPost defaultOverrides
                        |> Bluesky.toPost
                        |> .visibility
                        |> Expect.equal GLOBALPUBLIC
            , test "a non-reply feed post becomes a POST" <|
                \_ ->
                    Factory.feedPost { defaultOverrides | isReply = False }
                        |> Bluesky.toPost
                        |> .context
                        |> Expect.equal POST
            , test "a reply feed post becomes a REPLY" <|
                \_ ->
                    Factory.feedPost { defaultOverrides | isReply = True }
                        |> Bluesky.toPost
                        |> .context
                        |> Expect.equal REPLY
            , test "builds a real bsky.app web URL out of the at:// URI's own rkey" <|
                \_ ->
                    Factory.feedPost defaultOverrides
                        |> Bluesky.toPost
                        |> .link
                        |> Expect.equal (Just "https://bsky.app/profile/alice.bsky.social/post/xyz789")
            , test "carries the author's own avatar as a MediaReference.url, not a Rellm media id" <|
                \_ ->
                    Factory.feedPost defaultOverrides
                        |> Bluesky.toPost
                        |> .author
                        |> Maybe.andThen .avatar
                        |> Maybe.map unwrapMediaReference
                        |> Maybe.andThen .url
                        |> Expect.equal (Just "https://cdn.bsky.app/img/avatar/alice.jpg")
            , test "the author's own handle is used as their Rellm username, unqualified (already globally unique)" <|
                \_ ->
                    Factory.feedPost defaultOverrides
                        |> Bluesky.toPost
                        |> .author
                        |> Maybe.andThen .username
                        |> Expect.equal (Just "alice.bsky.social")
            , test "an image embed's url/alt become a MediaReference's url/name -- see Components.MediaRenderer, which renders `.name` as an image's alt text" <|
                \_ ->
                    Factory.feedPost
                        { defaultOverrides
                            | images =
                                [ { url = "https://cdn.bsky.app/img/feed_fullsize/1.jpg"
                                  , alt = Just "A photo of a dog"
                                  , width = Just 1600
                                  , height = Just 900
                                  }
                                ]
                        }
                        |> Bluesky.toPost
                        |> .media
                        |> List.map (\media -> ( media.url, media.name ))
                        |> Expect.equal [ ( Just "https://cdn.bsky.app/img/feed_fullsize/1.jpg", Just "A photo of a dog" ) ]
            , test "a feed post with no images leaves Post.media empty" <|
                \_ ->
                    Factory.feedPost defaultOverrides
                        |> Bluesky.toPost
                        |> .media
                        |> Expect.equal []
            , test "toPost strips a sensitive (labeled) post's media down to just the hidden-media placeholder" <|
                \_ ->
                    Factory.feedPost
                        { defaultOverrides
                            | sensitive = True
                            , images =
                                [ { url = "https://cdn.bsky.app/img/feed_fullsize/1.jpg"
                                  , alt = Just "A photo of a dog"
                                  , width = Just 1600
                                  , height = Just 900
                                  }
                                ]
                        }
                        |> Bluesky.toPost
                        |> .media
                        |> List.map .url
                        |> Expect.equal [ Nothing ]
            , test "toPost hides a sensitive post that has only a social embed link, but not a sensitive text-only post" <|
                \_ ->
                    let
                        hidden : String -> Bool
                        hidden text =
                            Factory.feedPost { defaultOverrides | sensitive = True, text = text }
                                |> Bluesky.toPost
                                |> Posts.hasHiddenSensitiveMedia
                    in
                    Expect.equal ( True, False )
                        ( hidden "[youtu.be/ab...](https://youtu.be/dQw4w9WgXcQ)", hidden "just words" )
            , test "toPostIncludingSensitiveMedia (BlueskyPostPage's own fetch) keeps a labeled post's real media" <|
                \_ ->
                    Factory.feedPost
                        { defaultOverrides
                            | sensitive = True
                            , images =
                                [ { url = "https://cdn.bsky.app/img/feed_fullsize/1.jpg"
                                  , alt = Just "A photo of a dog"
                                  , width = Just 1600
                                  , height = Just 900
                                  }
                                ]
                        }
                        |> Bluesky.toPostIncludingSensitiveMedia
                        |> .media
                        |> List.map .url
                        |> Expect.equal [ Just "https://cdn.bsky.app/img/feed_fullsize/1.jpg" ]
            , test "likeCount becomes Post.unauthenticatedStarCount -- Bluesky's own real count, not Rellm's anonymized one" <|
                \_ ->
                    Factory.feedPost { defaultOverrides | likeCount = 42 }
                        |> Bluesky.toPost
                        |> .unauthenticatedStarCount
                        |> int64ToInt
                        |> Expect.equal 42
            , test "replyCount becomes both Post.replyCount and .responseCount -- AT Proto has no separate direct/nested distinction to split them across" <|
                \_ ->
                    Factory.feedPost { defaultOverrides | replyCount = 7 }
                        |> Bluesky.toPost
                        |> (\post -> ( post.replyCount, post.responseCount ))
                        |> Expect.equal ( 7, 7 )
            ]
        , describe "route ids"
            [ test "a post's route id is just did~rkey, and its href carries the bare bluesky: host" <|
                \_ ->
                    Posts.postHref "rellm.org" "bluesky:jon-latane.bsky.social" { defaultPost | id = "at://did:plc:5q6ck4otnnwuwwxswrzrqnp5/app.bsky.feed.post/3mxywcvomys23" }
                        |> Expect.equal "/post/did:plc:5q6ck4otnnwuwwxswrzrqnp5~3mxywcvomys23@bluesky"
            , test "the short route id parses back to the full at:// uri" <|
                \_ ->
                    Posts.parsePostRouteId "rellm.org" "did:plc:5q6ck4otnnwuwwxswrzrqnp5~3mxywcvomys23@bluesky:"
                        |> Expect.equal ( "at://did:plc:5q6ck4otnnwuwwxswrzrqnp5/app.bsky.feed.post/3mxywcvomys23", "bluesky:" )
            , test "a bare @bluesky host means the same as @bluesky:" <|
                \_ ->
                    Posts.parsePostRouteId "rellm.org" "did:plc:5q6ck4otnnwuwwxswrzrqnp5~3mxywcvomys23@bluesky"
                        |> Expect.equal ( "at://did:plc:5q6ck4otnnwuwwxswrzrqnp5/app.bsky.feed.post/3mxywcvomys23", "bluesky:" )
            , test "an rkey containing ~ round-trips (only the first ~ separates)" <|
                \_ ->
                    "at://did:plc:abc/app.bsky.feed.post/a~b"
                        |> Bluesky.routeId
                        |> Bluesky.fromRouteId
                        |> Expect.equal "at://did:plc:abc/app.bsky.feed.post/a~b"
            , test "a Mastodon or Rellm post's href is unchanged" <|
                \_ ->
                    Posts.postHref "rellm.org" "mastodon:mastodon.social" { defaultPost | id = "110224857075517327" }
                        |> Expect.equal "/post/110224857075517327@mastodon:mastodon.social"
            ]
        , describe "quoted posts"
            [ test "an app.bsky.embed.record#view embed becomes Post.quotedPost, itself translated like any other post" <|
                \_ ->
                    quotingPostJson
                        |> Decode.decodeString Bluesky.decoder
                        |> Result.map (Bluesky.toPost >> .quotedPost >> Maybe.map (unwrapPost >> (\quoted -> ( quoted.content, quoted.id ))))
                        |> Expect.equal (Ok (Just ( Just "quoted text", "at://did:plc:quoted/app.bsky.feed.post/1" )))
            , test "a card (toPost) only goes one quote deep, even though the next level was hydrated too" <|
                \_ ->
                    quotingPostJson
                        |> Decode.decodeString Bluesky.decoder
                        |> Result.map (Bluesky.toPost >> .quotedPost >> Maybe.andThen (unwrapPost >> .quotedPost))
                        |> Expect.equal (Ok Nothing)
            , test "a quoted post that was deleted/blocked (no hydrated record) leaves no quotedPost" <|
                \_ ->
                    """{"post":{"uri":"at://did:plc:a/app.bsky.feed.post/2","author":{"handle":"a.bsky.social"},"record":{"text":"hi","createdAt":"2023-04-05T12:00:00.000Z","embed":{"record":{"uri":"at://did:plc:gone/app.bsky.feed.post/9"}}},"embed":{"$type":"app.bsky.embed.record#view","record":{"$type":"app.bsky.embed.record#viewNotFound","uri":"at://did:plc:gone/app.bsky.feed.post/9","notFound":true}}}}"""
                        |> Decode.decodeString Bluesky.decoder
                        |> Result.map (Bluesky.toPost >> .quotedPost)
                        |> Expect.equal (Ok Nothing)
            ]
        , describe "a post found by searching"
            [ test "reads like one of a feed" <|
                \_ ->
                    Decode.decodeString Bluesky.searchDecoder foundPostJson
                        |> Result.map (\found -> ( found.text, found.authorHandle, { likes = found.likeCount, replies = found.replyCount, isReply = found.isReply, edited = found.editedAt /= Nothing } ))
                        |> Expect.equal (Ok ( "look at this", "a.bsky.social", { likes = 3, replies = 2, isReply = True, edited = False } ))
            , test "without a text it isn't one" <|
                \_ -> Decode.decodeString Bluesky.searchDecoder """{"uri":"at://a/b/c"}""" |> Result.toMaybe |> Expect.equal Nothing
            ]
        , describe "the people an edited post mentions" mentionTests
        ]


{-| `text` as it was, with its first `@bob` mentioned and `https://x.test` linked, if it has them, and what is left of that in `edited`:
the bytes each mention now covers.
-}
mentionTests : List Test
mentionTests =
    let
        facet : String -> Int -> Int -> Encode.Value
        facet kind start end =
            Encode.object
                [ ( "index", Encode.object [ ( "byteStart", Encode.int start ), ( "byteEnd", Encode.int end ) ] )
                , ( "features", Encode.list identity [ Encode.object [ ( "$type", Encode.string ("app.bsky.richtext.facet#" ++ kind) ), ( "did", Encode.string "did:plc:bob" ) ] ] )
                ]

        kept : String -> List Encode.Value -> String -> List ( Int, Int )
        kept text facets edited =
            Bluesky.keptMentions (Dict.fromList [ ( "text", Encode.string text ), ( "facets", Encode.list identity facets ) ]) edited
                |> List.filterMap
                    (Decode.decodeValue (Decode.map2 Tuple.pair (Decode.at [ "index", "byteStart" ] Decode.int) (Decode.at [ "index", "byteEnd" ] Decode.int))
                        >> Result.toMaybe
                    )
    in
    [ test "are still mentioned where their name now is" <|
        \_ -> kept "hi @bob" [ facet "mention" 3 7 ] "well, hi @bob" |> Expect.equal [ ( 9, 13 ) ]
    , test "counted in bytes, as the network does" <|
        \_ -> kept "é 😀 @bob" [ facet "mention" 8 12 ] "😀é€ @bob!" |> Expect.equal [ ( 10, 14 ) ]
    , test "aren't once their name is gone" <|
        \_ -> kept "hi @bob" [ facet "mention" 3 7 ] "hi" |> Expect.equal []
    , test "leave out links, which are made anew" <|
        \_ -> kept "hi @bob" [ facet "link" 3 7 ] "hi @bob" |> Expect.equal []
    , test "and places that make no sense" <|
        \_ -> kept "é @bob" [ facet "mention" 1 7, facet "mention" 5 3, facet "mention" 3 70, Encode.string "what" ] "é @bob" |> Expect.equal []
    , test "a post with none has none" <|
        \_ -> Bluesky.keptMentions Dict.empty "hi @bob" |> Expect.equal []
    ]


foundPostJson : String
foundPostJson =
    """{"uri":"at://did:plc:a/app.bsky.feed.post/1","author":{"handle":"a.bsky.social"},"record":{"text":"look at this","createdAt":"2023-04-05T12:00:00.000Z","reply":{}},"likeCount":3,"replyCount":2}"""


{-| A post quoting a post (`quoted text`) that itself quotes a third (`deeper text`), shaped like
`app.bsky.feed.getTimeline`'s `feedViewPost` -- the inner quote is only hydrated one level deep in
`embeds`, same as AT Proto's own AppView.
-}
quotingPostJson : String
quotingPostJson =
    """{"post":{"uri":"at://did:plc:a/app.bsky.feed.post/1","author":{"handle":"a.bsky.social"},"record":{"text":"look at this","createdAt":"2023-04-05T12:00:00.000Z","embed":{"$type":"app.bsky.embed.record","record":{"uri":"at://did:plc:quoted/app.bsky.feed.post/1","cid":"c"}}},"embed":{"$type":"app.bsky.embed.record#view","record":{"$type":"app.bsky.embed.record#viewRecord","uri":"at://did:plc:quoted/app.bsky.feed.post/1","author":{"handle":"quoted.bsky.social","displayName":"Quoted"},"value":{"text":"quoted text","createdAt":"2023-04-05T12:00:00.000Z","embed":{"$type":"app.bsky.embed.record","record":{"uri":"at://did:plc:deeper/app.bsky.feed.post/1","cid":"d"}}},"embeds":[{"$type":"app.bsky.embed.record#view","record":{"$type":"app.bsky.embed.record#viewRecord","uri":"at://did:plc:deeper/app.bsky.feed.post/1","author":{"handle":"deeper.bsky.social"},"value":{"text":"deeper text","createdAt":"2023-04-05T12:00:00.000Z"}}}]}}}}"""
