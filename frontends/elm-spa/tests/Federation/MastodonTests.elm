module Federation.MastodonTests exposing (suite)

import Dict
import Expect
import Json.Decode as Decode
import Proto.Rellm exposing (unwrapMediaReference, unwrapPost)
import Proto.Rellm.PostContext exposing (PostContext(..))
import Proto.Rellm.Visibility exposing (Visibility(..))
import Shared.Conversions exposing (int64ToInt)
import Shared.Federation.Mastodon as Mastodon
import Support.MastodonFactory as Factory exposing (defaultOverrides)
import Test exposing (Test, describe, test)
import Time


suite : Test
suite =
    describe "Shared.Federation.Mastodon"
        [ describe "maxIdBefore"
            [ test "is the snowflake id for the moment: milliseconds shifted left 16 bits" <|
                \_ ->
                    Mastodon.maxIdBefore (Time.millisToPosix 1000)
                        |> Expect.equal "65536000"
            , test "a later cutoff gives a larger id (so older-than-it means posted-before)" <|
                \_ ->
                    let
                        asInt : Int -> Float
                        asInt millis =
                            Mastodon.maxIdBefore (Time.millisToPosix millis) |> String.toFloat |> Maybe.withDefault 0
                    in
                    asInt 1760000000000
                        |> Expect.lessThan (asInt 1760000001000)
            ]
        , describe "paging"
            [ test "a page's cursor is the id of its last (oldest) status" <|
                \_ ->
                    let
                        statuses : List Mastodon.Status
                        statuses =
                            [ Factory.status { defaultOverrides | id = "300" }
                            , Factory.status { defaultOverrides | id = "200" }
                            ]
                    in
                    Mastodon.pageOf "mastodon.social" statuses
                        |> Tuple.mapFirst (List.map .id)
                        |> Expect.equal ( [ "300", "200" ], Just "200" )
            , test "an empty page ends the timeline" <|
                \_ ->
                    Mastodon.pageOf "mastodon.social" []
                        |> Expect.equal ( [], Nothing )
            , test "the first page has no max_id unless it is cut off at a time" <|
                \_ ->
                    ( Mastodon.maxIdParam Nothing Nothing
                    , Mastodon.maxIdParam (Just (Time.millisToPosix 1000)) Nothing
                    )
                        |> Expect.equal ( "", "&max_id=65536000" )
            , test "a later page continues from its cursor, whatever the cutoff" <|
                \_ ->
                    Mastodon.maxIdParam (Just (Time.millisToPosix 1000)) (Just "12345")
                        |> Expect.equal "&max_id=12345"
            ]
        , describe "custom emoji"
            [ test "swaps a known :shortcode: in the text for an inline image" <|
                \_ ->
                    Mastodon.renderCustomEmoji (Dict.fromList [ ( "blobcat", "https://files.example/blobcat.png" ) ]) "<p>hi :blobcat: there</p>"
                        |> Expect.equal "<p>hi <img class=\"custom-emoji\" src=\"https://files.example/blobcat.png\" alt=\":blobcat:\" title=\":blobcat:\"> there</p>"
            , test "swaps every one, including back to back and across paragraphs" <|
                \_ ->
                    Mastodon.renderCustomEmoji (Dict.fromList [ ( "a", "https://x/a.png" ), ( "b", "https://x/b.png" ) ]) "<p>:a::b: :a:</p><p>:b:</p>"
                        |> String.indices "<img "
                        |> List.length
                        |> Expect.equal 4
            , test "leaves an unknown shortcode and ordinary colons alone" <|
                \_ ->
                    Mastodon.renderCustomEmoji (Dict.fromList [ ( "a", "https://x/a.png" ) ]) "<p>at 10:30 :nope: ok: yes</p>"
                        |> Expect.equal "<p>at 10:30 :nope: ok: yes</p>"
            , test "a time right before an emoji doesn't swallow it" <|
                \_ ->
                    Mastodon.renderCustomEmoji (Dict.fromList [ ( "a", "https://x/a.png" ) ]) "<p>10:30 :a:</p>"
                        |> String.contains "<img "
                        |> Expect.equal True
            , test "never touches a tag's attributes" <|
                \_ ->
                    Mastodon.renderCustomEmoji (Dict.fromList [ ( "a", "https://x/a.png" ) ]) "<a href=\"https://e.com/x:a:y\">link</a>"
                        |> Expect.equal "<a href=\"https://e.com/x:a:y\">link</a>"
            , test "refuses a non-https image url and escapes the ones it uses" <|
                \_ ->
                    ( Mastodon.renderCustomEmoji (Dict.fromList [ ( "a", "javascript:alert(1)" ) ]) "<p>:a:</p>"
                    , Mastodon.renderCustomEmoji (Dict.fromList [ ( "a", "https://x/a.png?\"onerror=1" ) ]) "<p>:a:</p>"
                    )
                        |> Expect.equal
                            ( "<p>:a:</p>"
                            , "<p><img class=\"custom-emoji\" src=\"https://x/a.png?&quot;onerror=1\" alt=\":a:\" title=\":a:\"></p>"
                            )
            , test "a '>' inside a quoted attribute doesn't expose the rest of the tag to substitution" <|
                \_ ->
                    Mastodon.renderCustomEmoji (Dict.fromList [ ( "a", "https://x/a.png" ) ]) "<a title=\"x > :a:\" href=\"/\">:a:</a>"
                        |> Expect.equal "<a title=\"x > :a:\" href=\"/\"><img class=\"custom-emoji\" src=\"https://x/a.png\" alt=\":a:\" title=\":a:\"></a>"
            , test "a hostile shortcode from the emojis list is dropped, never written into the HTML" <|
                \_ ->
                    """{"id":"1","content":"<p>:a\\" onerror=\\"alert(1): :ok:</p>","created_at":"2023-04-05T12:00:00.000Z","account":{"username":"bob","display_name":"Bob","avatar":""},"emojis":[{"shortcode":"a\\" onerror=\\"alert(1)","url":"https://x/e.png"},{"shortcode":"ok","url":"https://x/ok.png"}]}"""
                        |> Decode.decodeString Mastodon.decoder
                        |> Result.map .content
                        |> Expect.equal (Ok "<p>:a\" onerror=\"alert(1): <img class=\"custom-emoji\" src=\"https://x/ok.png\" alt=\":ok:\" title=\":ok:\"></p>")
            , test "a status with a huge number of colons doesn't overflow the stack" <|
                \_ ->
                    let
                        colons : String
                        colons =
                            String.repeat 200000 "a:"
                    in
                    Mastodon.renderCustomEmoji (Dict.fromList [ ( "a", "https://x/a.png" ) ]) ("<p>" ++ colons ++ "</p>")
                        |> String.length
                        |> Expect.greaterThan 0
            , test "a status decoded from the API gets its emoji from its own `emojis` list" <|
                \_ ->
                    """{"id":"1","content":"<p>wow :blobcat:</p>","created_at":"2023-04-05T12:00:00.000Z","account":{"username":"bob","display_name":"Bob","avatar":""},"emojis":[{"shortcode":"blobcat","url":"https://files.example/blobcat.png","static_url":"https://files.example/s.png"}]}"""
                        |> Decode.decodeString Mastodon.decoder
                        |> Result.map (.content >> String.contains "src=\"https://files.example/blobcat.png\"")
                        |> Expect.equal (Ok True)
            , test "a status with no `emojis` key is unchanged" <|
                \_ ->
                    """{"id":"1","content":"<p>wow :blobcat:</p>","created_at":"2023-04-05T12:00:00.000Z","account":{"username":"bob","display_name":"Bob","avatar":""}}"""
                        |> Decode.decodeString Mastodon.decoder
                        |> Result.map .content
                        |> Expect.equal (Ok "<p>wow :blobcat:</p>")
            ]
        , describe "decoder"
            [ test "decodes a real-shaped Status into the same value `toPost` would get directly" <|
                \_ ->
                    Factory.statusJson Factory.defaultOverrides
                        |> Decode.decodeString Mastodon.decoder
                        |> Expect.equal (Ok (Factory.status Factory.defaultOverrides))
            , test "a blank display_name (Mastodon's own \"unset\" convention) decodes to no real name" <|
                \_ ->
                    Factory.statusJson { defaultOverrides | displayName = "" }
                        |> Decode.decodeString Mastodon.decoder
                        |> Result.map .authorDisplayName
                        |> Expect.equal (Ok Nothing)
            , test "a null url decodes to Nothing" <|
                \_ ->
                    Factory.statusJson { defaultOverrides | url = Nothing }
                        |> Decode.decodeString Mastodon.decoder
                        |> Result.map .url
                        |> Expect.equal (Ok Nothing)
            , test "decodes the ActivityPub uri" <|
                \_ ->
                    Factory.statusJson { defaultOverrides | uri = Just "https://mastodon.social/users/alice/statuses/110224857075517327" }
                        |> Decode.decodeString Mastodon.decoder
                        |> Result.map .uri
                        |> Expect.equal (Ok (Just "https://mastodon.social/users/alice/statuses/110224857075517327"))
            , test "a boost decodes as the original status it wraps (the wrapper itself has a null url)" <|
                \_ ->
                    ("{\"id\":\"999\",\"url\":null,\"content\":\"\",\"reblog\":" ++ Factory.statusJson defaultOverrides ++ "}")
                        |> Decode.decodeString Mastodon.decoder
                        |> Result.map (\decoded -> { decoded | timelineId = defaultOverrides.id })
                        |> Expect.equal (Ok (Factory.status defaultOverrides))
            , test "a boost keeps its own id as its place in the timeline, so paging doesn't skip posts" <|
                \_ ->
                    ("{\"id\":\"999\",\"url\":null,\"content\":\"\",\"reblog\":" ++ Factory.statusJson defaultOverrides ++ "}")
                        |> Decode.decodeString Mastodon.decoder
                        |> Result.map (\decoded -> ( decoded.id, decoded.timelineId ))
                        |> Expect.equal (Ok ( defaultOverrides.id, "999" ))
            , test "decodes media_attachments, including a null description (Mastodon's own \"no alt text\" convention)" <|
                \_ ->
                    let
                        overrides : Factory.Overrides
                        overrides =
                            { defaultOverrides
                                | mediaAttachments =
                                    [ { id = "1"
                                      , url = "https://mastodon.social/media/1.jpg"
                                      , description = Just "A photo of a cat"
                                      , mediaType = "image"
                                      , width = Just 1200
                                      , height = Just 800
                                      }
                                    , { id = "2"
                                      , url = "https://mastodon.social/media/2.jpg"
                                      , description = Nothing
                                      , mediaType = "image"
                                      , width = Nothing
                                      , height = Nothing
                                      }
                                    ]
                            }
                    in
                    Factory.statusJson overrides
                        |> Decode.decodeString Mastodon.decoder
                        |> Expect.equal (Ok (Factory.status overrides))
            , test "decodes a sensitive status' own flag" <|
                \_ ->
                    Factory.statusJson { defaultOverrides | sensitive = True }
                        |> Decode.decodeString Mastodon.decoder
                        |> Result.map .sensitive
                        |> Expect.equal (Ok True)
            , test "a status with no sensitive key at all decodes to False" <|
                \_ ->
                    Factory.statusJson defaultOverrides
                        |> Decode.decodeString Mastodon.decoder
                        |> Result.map .sensitive
                        |> Expect.equal (Ok False)
            , test "decodes favourites_count/replies_count -- Mastodon's own real, public, server-aggregated counts" <|
                \_ ->
                    Factory.statusJson { defaultOverrides | favouritesCount = 568, repliesCount = 13 }
                        |> Decode.decodeString Mastodon.decoder
                        |> Result.map (\s -> ( s.favouritesCount, s.repliesCount ))
                        |> Expect.equal (Ok ( 568, 13 ))
            ]
        , describe "nextLink (the Link header that pages the favourites)"
            [ test "finds the rel=next URL" <|
                \_ ->
                    Mastodon.nextLink "<https://mastodon.social/api/v1/favourites?limit=40&max_id=123>; rel=\"next\", <https://mastodon.social/api/v1/favourites?limit=40&min_id=456>; rel=\"prev\""
                        |> Expect.equal (Just "https://mastodon.social/api/v1/favourites?limit=40&max_id=123")
            , test "finds it when it is not the first entry" <|
                \_ ->
                    Mastodon.nextLink "<https://x.example/p?min_id=1>; rel=\"prev\", <https://x.example/p?max_id=2>; rel=\"next\""
                        |> Expect.equal (Just "https://x.example/p?max_id=2")
            , test "is Nothing on the last page (only a prev link)" <|
                \_ ->
                    Mastodon.nextLink "<https://x.example/p?min_id=1>; rel=\"prev\""
                        |> Expect.equal Nothing
            , test "is Nothing for an empty header" <|
                \_ -> Mastodon.nextLink "" |> Expect.equal Nothing
            ]
        , describe "isOnInstance (where the access token may be sent)"
            [ test "an https URL on the instance" <|
                \_ -> Mastodon.isOnInstance "mastodon.social" "https://mastodon.social/api/v1/favourites?max_id=1" |> Expect.equal True
            , test "hostname case does not matter (Mastodon.Social is mastodon.social)" <|
                \_ ->
                    ( Mastodon.isOnInstance "Mastodon.Social" "https://mastodon.social/api/v1/favourites?max_id=1"
                    , Mastodon.isOnInstance "mastodon.social" "https://MASTODON.SOCIAL/api/v1/favourites?max_id=1"
                    )
                        |> Expect.equal ( True, True )
            , test "a port is part of the host" <|
                \_ ->
                    ( Mastodon.isOnInstance "localhost:8443" "https://localhost:8443/api/v1/favourites"
                    , Mastodon.isOnInstance "localhost:8443" "https://localhost:9999/api/v1/favourites"
                    )
                        |> Expect.equal ( True, False )
            , test "another host is not it, including look-alikes" <|
                \_ ->
                    [ "https://evil.example/api/v1/favourites"
                    , "https://mastodon.social.evil.example/api/v1/favourites"
                    , "https://mastodon.social@evil.example/api/v1/favourites"
                    , "https://evil.example/https://mastodon.social/"
                    ]
                        |> List.map (Mastodon.isOnInstance "mastodon.social")
                        |> Expect.equal [ False, False, False, False ]
            , test "plain http is not it (the token would travel in the clear)" <|
                \_ -> Mastodon.isOnInstance "mastodon.social" "http://mastodon.social/api/v1/favourites" |> Expect.equal False
            ]
        , describe "toPost links"
            [ test "uses the url when there is one" <|
                \_ ->
                    Factory.status { defaultOverrides | uri = Just "https://x.example/ap/1" }
                        |> Mastodon.toPost "mastodon.social"
                        |> .link
                        |> Expect.equal defaultOverrides.url
            , test "falls back to the ActivityPub uri when the url is null" <|
                \_ ->
                    Factory.status { defaultOverrides | url = Nothing, uri = Just "https://x.example/ap/1" }
                        |> Mastodon.toPost "mastodon.social"
                        |> .link
                        |> Expect.equal (Just "https://x.example/ap/1")
            ]
        , describe "toPost"
            [ test "id is the bare status id, unnamespaced -- the synthetic host alongside it (never id alone) is what disambiguates it from a real Rellm post id" <|
                \_ ->
                    Factory.status Factory.defaultOverrides
                        |> Mastodon.toPost "mastodon.social"
                        |> .id
                        |> Expect.equal "110224857075517327"
            , test "is always GLOBALPUBLIC -- a public-timeline Status is definitionally public" <|
                \_ ->
                    Factory.status Factory.defaultOverrides
                        |> Mastodon.toPost "mastodon.social"
                        |> .visibility
                        |> Expect.equal GLOBALPUBLIC
            , test "a top-level status becomes a POST" <|
                \_ ->
                    Factory.status Factory.defaultOverrides
                        |> Mastodon.toPost "mastodon.social"
                        |> .context
                        |> Expect.equal POST
            , test "a status with in_reply_to_id becomes a REPLY" <|
                \_ ->
                    Factory.status { defaultOverrides | inReplyToId = Just "999" }
                        |> Mastodon.toPost "mastodon.social"
                        |> .context
                        |> Expect.equal REPLY
            , test "keeps the account's own HTML content as-is (Mastodon already sanitizes it)" <|
                \_ ->
                    Factory.status { defaultOverrides | content = "<p>hi <strong>there</strong></p>" }
                        |> Mastodon.toPost "mastodon.social"
                        |> .content
                        |> Expect.equal (Just "<p>hi <strong>there</strong></p>")
            , test "carries the author's own avatar as a MediaReference.url, not a Rellm media id" <|
                \_ ->
                    Factory.status Factory.defaultOverrides
                        |> Mastodon.toPost "mastodon.social"
                        |> .author
                        |> Maybe.andThen .avatar
                        |> Maybe.map unwrapMediaReference
                        |> Maybe.andThen .url
                        |> Expect.equal (Just "https://mastodon.social/avatars/alice.png")
            , test "the author's username is qualified with the instance host, mirroring @user@instance" <|
                \_ ->
                    Factory.status Factory.defaultOverrides
                        |> Mastodon.toPost "mastodon.social"
                        |> .author
                        |> Maybe.andThen .username
                        |> Expect.equal (Just "alice@mastodon.social")
            , test "the same account on two different instances (in theory) never gets the same author id" <|
                \_ ->
                    let
                        authorId : String -> Maybe String
                        authorId host =
                            Factory.status Factory.defaultOverrides
                                |> Mastodon.toPost host
                                |> .author
                                |> Maybe.map .userId
                    in
                    Expect.notEqual (authorId "mastodon.social") (authorId "hachyderm.io")
            , test "a media attachment's url/description become a MediaReference's url/name -- see Components.MediaRenderer, which renders `.name` as an image's alt text" <|
                \_ ->
                    Factory.status
                        { defaultOverrides
                            | mediaAttachments =
                                [ { id = "1"
                                  , url = "https://mastodon.social/media/1.jpg"
                                  , description = Just "A photo of a cat"
                                  , mediaType = "image"
                                  , width = Just 1200
                                  , height = Just 800
                                  }
                                ]
                        }
                        |> Mastodon.toPost "mastodon.social"
                        |> .media
                        |> List.map (\media -> ( media.url, media.name ))
                        |> Expect.equal [ ( Just "https://mastodon.social/media/1.jpg", Just "A photo of a cat" ) ]
            , test "an attachment with no media_attachments at all leaves Post.media empty" <|
                \_ ->
                    Factory.status Factory.defaultOverrides
                        |> Mastodon.toPost "mastodon.social"
                        |> .media
                        |> Expect.equal []
            , test "toPost strips a sensitive status' media down to just the hidden-media placeholder" <|
                \_ ->
                    Factory.status
                        { defaultOverrides
                            | sensitive = True
                            , mediaAttachments =
                                [ { id = "1"
                                  , url = "https://mastodon.social/media/1.jpg"
                                  , description = Just "A photo of a cat"
                                  , mediaType = "image"
                                  , width = Just 1200
                                  , height = Just 800
                                  }
                                ]
                        }
                        |> Mastodon.toPost "mastodon.social"
                        |> .media
                        |> List.map .url
                        |> Expect.equal [ Nothing ]
            , test "toPostIncludingSensitiveMedia (MastodonPostPage's own fetch) keeps a sensitive status' real media" <|
                \_ ->
                    Factory.status
                        { defaultOverrides
                            | sensitive = True
                            , mediaAttachments =
                                [ { id = "1"
                                  , url = "https://mastodon.social/media/1.jpg"
                                  , description = Just "A photo of a cat"
                                  , mediaType = "image"
                                  , width = Just 1200
                                  , height = Just 800
                                  }
                                ]
                        }
                        |> Mastodon.toPostIncludingSensitiveMedia "mastodon.social"
                        |> .media
                        |> List.map .url
                        |> Expect.equal [ Just "https://mastodon.social/media/1.jpg" ]
            , test "a non-sensitive status with media is unaffected by the sensitive-media gate" <|
                \_ ->
                    Factory.status
                        { defaultOverrides
                            | sensitive = False
                            , mediaAttachments =
                                [ { id = "1"
                                  , url = "https://mastodon.social/media/1.jpg"
                                  , description = Just "A photo of a cat"
                                  , mediaType = "image"
                                  , width = Just 1200
                                  , height = Just 800
                                  }
                                ]
                        }
                        |> Mastodon.toPost "mastodon.social"
                        |> .media
                        |> List.map .url
                        |> Expect.equal [ Just "https://mastodon.social/media/1.jpg" ]
            , test "two attachments in one status get distinct MediaReference ids (Shared.MediaViewerPanel needs them unique, see Mastodon.toMediaReference's own doc)" <|
                \_ ->
                    Factory.status
                        { defaultOverrides
                            | mediaAttachments =
                                [ { id = "1", url = "https://mastodon.social/media/1.jpg", description = Nothing, mediaType = "image", width = Nothing, height = Nothing }
                                , { id = "2", url = "https://mastodon.social/media/2.jpg", description = Nothing, mediaType = "image", width = Nothing, height = Nothing }
                                ]
                        }
                        |> Mastodon.toPost "mastodon.social"
                        |> .media
                        |> List.map .id
                        |> Expect.equal [ "1", "2" ]
            , test "favourites_count becomes Post.unauthenticatedStarCount -- Mastodon's own real count, not Rellm's anonymized one" <|
                \_ ->
                    Factory.status { defaultOverrides | favouritesCount = 568 }
                        |> Mastodon.toPost "mastodon.social"
                        |> .unauthenticatedStarCount
                        |> int64ToInt
                        |> Expect.equal 568
            , test "replies_count becomes both Post.replyCount and .responseCount -- Mastodon has no separate direct/nested distinction to split them across" <|
                \_ ->
                    Factory.status { defaultOverrides | repliesCount = 13 }
                        |> Mastodon.toPost "mastodon.social"
                        |> (\post -> ( post.replyCount, post.responseCount ))
                        |> Expect.equal ( 13, 13 )
            ]
        , describe "quoted posts"
            [ test "an accepted quote's quoted_status becomes Post.quotedPost, itself translated like any other status" <|
                \_ ->
                    quotingStatusJson ("""{"state":"accepted","quoted_status":""" ++ statusJsonWithId "2" "quoted text" ++ "}")
                        |> Decode.decodeString Mastodon.decoder
                        |> Result.map (Mastodon.toPost "mastodon.social" >> .quotedPost >> Maybe.map (unwrapPost >> (\quoted -> ( quoted.content, quoted.id ))))
                        |> Expect.equal (Ok (Just ( Just "quoted text", "2" )))
            , test "a quote that isn't accepted (no quoted_status) leaves no quotedPost" <|
                \_ ->
                    quotingStatusJson """{"state":"pending","quoted_status":null}"""
                        |> Decode.decodeString Mastodon.decoder
                        |> Result.map (Mastodon.toPost "mastodon.social" >> .quotedPost)
                        |> Expect.equal (Ok Nothing)
            , test "a shallow quote (just quoted_status_id) isn't inlined into a card's quotedPost -- only fetchStatusWithQuotes resolves it" <|
                \_ ->
                    quotingStatusJson """{"state":"accepted","quoted_status_id":"7"}"""
                        |> Decode.decodeString Mastodon.decoder
                        |> Result.map (Mastodon.toPost "mastodon.social" >> .quotedPost)
                        |> Expect.equal (Ok Nothing)
            ]
        ]


statusJsonWithId : String -> String -> String
statusJsonWithId id content =
    "{\"id\":\"" ++ id ++ "\",\"content\":\"" ++ content ++ "\",\"created_at\":\"2023-04-05T12:00:00.000Z\",\"account\":{\"username\":\"alice\",\"display_name\":\"Alice\",\"avatar\":\"\"}}"


quotingStatusJson : String -> String
quotingStatusJson quoteJson =
    """{"id":"1","content":"look at this","created_at":"2023-04-05T12:00:00.000Z","account":{"username":"bob","display_name":"Bob","avatar":""},"quote":""" ++ quoteJson ++ "}"
