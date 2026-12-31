module Shared.Federation.Mastodon exposing
    ( Account
    , OwnProfile
    , fetchOwnMediaStatuses
    , fetchStatusWithQuotesAs
    , postStatusWithMedia
    , uploadMedia
    , Relationship
    , fetchMediaPosts
    , fetchOwnProfile
    , fetchRelationship
    , resolveAccountId
    , setFollowing
    , updateOwnProfile
    , MastodonVisibility(..)
    , allVisibilities
    , deleteStatus
    , editStatus
    , fetchVisibility
    , narrowerVisibility
    , fetchStatusSource
    , postStatus
    , visibilityLabel
    , MediaAttachment
    , Status
    , decoder
    , renderCustomEmoji
    , fetchAccountStatuses
    , fetchFollowers
    , fetchFollowing
    , fetchHomeTimeline
    , fetchPosts
    , fetchTrendingPosts
    , maxIdBefore
    , maxIdParam
    , pageOf
    , fetchBookmarks, fetchFavourites
    , isOnInstance
    , nextLink
    , fetchEmbeddedStatus
    , fetchStatus
    , fetchStatusWithQuotes
    , fetchStatusUri
    , fetchThread
    , fetchThreadAs
    , lookupAccount
    , resolveStatusId
    , searchAccounts
    , setBookmark, setFavourite
    , toPost
    , toPostIncludingSensitiveMedia
    )

{-| Translates Mastodon's REST API into Rellm's `Post` shape, entirely client-side -- see
`Ports.facebookLoginPopup`'s `"mastodon"` provider doc and `Shared.MastodonAccount`'s
own doc for the connection side this feeds off of. `fetchPosts` is called from
`Components.Pages.PostsPage.fetchFeedSource`'s `MastodonInstance` case -- see `FeedSource`'s own doc
for how a Mastodon instance's feed is fetched/stored/animated alongside a real Rellm server's.
`fetchStatus` is the single-post equivalent, called from `Components.Pages.PostPage.init` when a
route's post id parses as `Components.Posts.MastodonPostId` -- viewing one post directly, rather than
browsing a timeline, needs no Rellm server involved at all.

`Account`/`lookupAccount`/`fetchAccountStatuses`/`fetchFollowers`/`fetchFollowing` back
`Components.Mastodon.MastodonUserProfilePage`/`MastodonUsersPage` -- unlike everything else here, these
resolve a specific _account_, not a timeline, so a viewed profile's own posts/followers/following can
be shown rather than just a whole instance's local timeline. All still unauthenticated: Mastodon's
public API serves an unlocked account's own profile/statuses/followers/following with no token at
all, same as `fetchPosts`/`fetchStatus` already rely on for the local timeline/single-status case.

-}

import Dict exposing (Dict)
import File exposing (File)
import Http
import Iso8601
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Process
import Proto.Rellm exposing (Author, MediaReference, Post, defaultAuthor, defaultMediaReference, defaultMediaSize, defaultPost, wrapMediaReference, wrapPost)
import Proto.Rellm.MediaConversion exposing (MediaConversion(..))
import Proto.Rellm.PostContext exposing (PostContext(..))
import Proto.Rellm.Visibility exposing (Visibility(..))
import Shared.Conversions exposing (int64FromInt, posixToTimestamp)
import Shared.Federation.Common exposing (Thread, jsonResolver, jsonResolverWithHeaders, maxServerStarPages, maxServerStars, nonEmpty, sensitiveMediaHiddenId)
import Task exposing (Task)
import Time
import Url


{-| One element of a `Status`'s `media_attachments` -- see
<https://docs.joinmastodon.org/entities/MediaAttachment/>. `id` is Mastodon's own attachment id
(distinct per attachment, unique at least within one status' own list -- the only uniqueness
`toMediaReference`'s own `MediaReference.id` needs, see its doc) -- _not_ namespaced with
`instanceHost`/`status.id` the way `Author.userId` is, since nothing anywhere compares a federated
`MediaReference.id` across different posts, only within one `Shared.MediaViewerPanel.Model.media` list
at a time (always a single post's own). `url` is always the full-size original (rather than
`preview_url`, a low-res placeholder meant to load before the original does -- not worth the
complexity of a two-tier fetch here). `mediaType` is Mastodon's own `type` field
(`"image"`/`"video"`/`"gifv"`/`"audio"`/`"unknown"`), kept just long enough to become
`MediaReference.sizes`' `contentType` in `toMediaReference` -- see that function's own doc on why.
-}
type alias MediaAttachment =
    { id : String
    , url : String
    , description : Maybe String
    , mediaType : String
    , width : Maybe Int
    , height : Maybe Int
    }


{-| Just the fields of Mastodon's `Status` entity (one element of
`GET /api/v1/timelines/public`'s response array) that `toPost` actually needs -- see
<https://docs.joinmastodon.org/entities/Status/>. `sensitive` is Mastodon's own "hide behind a
content warning" flag on the whole status (`spoiler_text` carries the CW text itself, not read here) --
see `toPostWith`'s own doc on how it gates `mediaAttachments`. `favouritesCount`/`repliesCount` are
Mastodon's own real, server-aggregated, publicly-visible counts (present unauthenticated, same as
every other field here) -- unlike `Post.unauthenticatedStarCount`, Mastodon doesn't anonymize these at
all (it even exposes *who* favourited a status via a separate, dedicated endpoint), so `toPostWith`
maps them straight into the equivalent `Post` fields for display -- see that function's own doc on why
that's read-only: Rellm's own star button still can't actually push a real favourite to Mastodon.
-}
type alias Status =
    { id : String

    -- Where this status sits in the timeline it came from, which is what `pageOf` pages by: its own
    -- `id`, except for a boost (decoded as the original post it wraps, see `decoder`), where it's the
    -- boost's id -- the original is older, and paging from it would skip everything in between.
    , timelineId : String
    , url : Maybe String

    -- The status' ActivityPub id: always present, identical on every instance (unlike `id`) and
    -- what `search?resolve=true` is built to resolve -- see `resolveStatusId`. `url` is just its HTML
    -- page, and is `null` on some statuses.
    , uri : Maybe String
    , content : String
    , createdAt : Time.Posix
    , inReplyToId : Maybe String
    , authorUsername : String

    -- `account.acct`: the author's real address -- bare for an account on the instance the status was fetched
    -- from, `user@their.instance` for a remote one (where `authorUsername` alone would name whoever has that
    -- username on _this_ instance).
    , authorAcct : String
    , authorDisplayName : Maybe String
    , authorAvatarUrl : Maybe String
    , mediaAttachments : List MediaAttachment
    , sensitive : Bool
    , favouritesCount : Int
    , repliesCount : Int
    , quote : Maybe Quote
    }


{-| The status `Status.quote`s (Mastodon 4.5+'s quote posts, see
<https://docs.joinmastodon.org/entities/Quote/>) -- `id` is always known, `status` only if the server
inlined it (an `accepted` `Quote`'s `quoted_status`, itself only a shallow `ShallowQuote` of its own
quote -- just a `quoted_status_id`). `fetchStatusWithQuotes` fills in the rest by fetching each missing
`id` itself. A custom type rather than a plain record field since `Status` and its own quote are
mutually recursive.
-}
type Quote
    = Quote { id : String, status : Maybe Status }


{-| How many levels of quotes a single status' own page (`fetchStatusWithQuotes`) resolves -- a status
quoting a status quoting a status ... up to this many deep. A feed/card context (`toPost`) only ever shows
the first, see `toPostWith`.
-}
maxPageQuoteDepth : Int
maxPageQuoteDepth =
    5


{-| `Decode.map8` is already at `elm/json`'s own arity ceiling, so `mediaAttachments`/`sensitive`/
`favouritesCount`/`repliesCount` (the 9th-12th fields) are threaded through via `andThen` instead,
mirroring `accountDecoder`'s own `locked`-as-9th-field trick below.
-}
decoder : Decoder Status
decoder =
    -- A boost (`reblog` set) is just a wrapper with `url: null` and empty content -- the post that
    -- matters is the nested original, so that's what a boost decodes as.
    Decode.oneOf
        [ Decode.map2 (\boostId original -> { original | timelineId = boostId })
            (Decode.field "id" Decode.string)
            (Decode.field "reblog" (Decode.lazy (\_ -> statusDecoder)))
        , statusDecoder
        ]


{-| A status with its `:shortcode:`s turned into `<img>`s (see `renderCustomEmoji`): the status' own
`emojis` list says which shortcodes this instance defines and where their images live.
-}
statusDecoder : Decoder Status
statusDecoder =
    Decode.map2 (\emojis status -> { status | content = renderCustomEmoji emojis status.content })
        emojisDecoder
        rawStatusDecoder


rawStatusDecoder : Decoder Status
rawStatusDecoder =
    Decode.map8
        (\id url content createdAt inReplyToId authorUsername authorDisplayName authorAvatarUrl ->
            \mediaAttachments sensitive favouritesCount repliesCount quote authorAcct uri ->
                { id = id
                , timelineId = id
                , url = url
                , uri = uri
                , content = content
                , createdAt = createdAt
                , inReplyToId = inReplyToId
                , authorUsername = authorUsername
                , authorAcct = authorAcct
                , authorDisplayName = authorDisplayName
                , authorAvatarUrl = authorAvatarUrl
                , mediaAttachments = mediaAttachments
                , sensitive = sensitive
                , favouritesCount = favouritesCount
                , repliesCount = repliesCount
                , quote = quote
                }
        )
        (Decode.field "id" Decode.string)
        (Decode.maybe (Decode.field "url" Decode.string))
        (Decode.field "content" Decode.string)
        (Decode.field "created_at" Iso8601.decoder)
        (Decode.maybe (Decode.field "in_reply_to_id" Decode.string))
        (Decode.at [ "account", "username" ] Decode.string)
        (Decode.at [ "account", "display_name" ] Decode.string |> Decode.map nonEmpty)
        (Decode.at [ "account", "avatar" ] Decode.string |> Decode.map nonEmpty)
        |> Decode.andThen (\f -> Decode.map f (Decode.oneOf [ Decode.field "media_attachments" (Decode.list mediaAttachmentDecoder), Decode.succeed [] ]))
        |> Decode.andThen (\f -> Decode.map f (Decode.oneOf [ Decode.field "sensitive" Decode.bool, Decode.succeed False ]))
        |> Decode.andThen (\f -> Decode.map f (Decode.oneOf [ Decode.field "favourites_count" Decode.int, Decode.succeed 0 ]))
        |> Decode.andThen (\f -> Decode.map f (Decode.oneOf [ Decode.field "replies_count" Decode.int, Decode.succeed 0 ]))
        |> Decode.andThen (\f -> Decode.map f quoteDecoder)
        |> Decode.andThen (\f -> Decode.map f (Decode.oneOf [ Decode.at [ "account", "acct" ] Decode.string, Decode.at [ "account", "username" ] Decode.string ]))
        |> Decode.andThen (\f -> Decode.map f (Decode.maybe (Decode.field "uri" Decode.string)))


{-| `emojis` (on a status and on an account): the custom emoji its text may use, shortcode -> image URL.
Mastodon puts the shortcodes in the text as plain `:name:` and expects the client to swap in the image.
Absent (an older server, or a Mastodon-compatible one that doesn't send it) is just "none".
-}
emojisDecoder : Decoder (Dict String String)
emojisDecoder =
    Decode.oneOf
        [ Decode.field "emojis"
            (Decode.list
                (Decode.map2 Tuple.pair
                    (Decode.field "shortcode" Decode.string)
                    (Decode.field "url" Decode.string)
                )
            )
            |> Decode.map (List.filter (Tuple.first >> isShortcode) >> Dict.fromList)
        , Decode.succeed Dict.empty
        ]


{-| Mastodon's own rule for a shortcode: letters, digits and underscores. The `emojis` list comes from a
remote (untrusted) server, so anything else is dropped rather than ever being pasted into HTML.
-}
isShortcode : String -> Bool
isShortcode shortcode =
    shortcode /= "" && String.all (\c -> Char.isAlphaNum c && Char.toCode c < 128 || c == '_') shortcode


{-| Replaces each known `:shortcode:` in Mastodon's HTML `content` with an inline
`<img class="custom-emoji">` (sized by `main.css`; the shortcode is its `alt`/`title`, so it still reads
as text when the image doesn't load or in a screen reader). Only text between tags is touched, never a tag's
attributes (a `>` inside a quoted value doesn't end the tag), so a `:word:` inside an `href` stays as it is;
shortcodes must be `[A-Za-z0-9_]+` and are escaped like the URL; an unknown `:name:` (and a time like `10:30`)
is left alone. Only `https` image URLs are used. The result still goes through DOMPurify when rendered.
-}
renderCustomEmoji : Dict String String -> String -> String
renderCustomEmoji emojis html =
    if Dict.isEmpty emojis || not (String.contains ":" html) then
        html

    else
        htmlSegments html
            |> List.map
                (\segment ->
                    case segment of
                        Markup markup ->
                            markup

                        Text text ->
                            emojiInText emojis text
                )
            |> String.concat


type HtmlSegment
    = Text String
    | Markup String


type TagState
    = InText
    | InTag (Maybe Char)


{-| `html` cut into the text between tags and the tags themselves (`<` up to the `>` that ends it, which
isn't one inside a quoted attribute value). An unterminated tag at the end counts as markup.
-}
htmlSegments : String -> List HtmlSegment
htmlSegments html =
    let
        flush : TagState -> List Char -> List HtmlSegment -> List HtmlSegment
        flush state current out =
            if List.isEmpty current then
                out

            else
                (case state of
                    InText ->
                        Text (String.fromList (List.reverse current))

                    InTag _ ->
                        Markup (String.fromList (List.reverse current))
                )
                    :: out

        step : Char -> ( TagState, List Char, List HtmlSegment ) -> ( TagState, List Char, List HtmlSegment )
        step c ( state, current, out ) =
            case state of
                InText ->
                    if c == '<' then
                        ( InTag Nothing, [ c ], flush InText current out )

                    else
                        ( InText, c :: current, out )

                InTag Nothing ->
                    if c == '>' then
                        ( InText, [], flush state (c :: current) out )

                    else if c == '"' || c == '\'' then
                        ( InTag (Just c), c :: current, out )

                    else
                        ( state, c :: current, out )

                InTag (Just quote) ->
                    if c == quote then
                        ( InTag Nothing, c :: current, out )

                    else
                        ( state, c :: current, out )

        ( finalState, finalCurrent, finalOut ) =
            String.foldl step ( InText, [], [] ) html
    in
    List.reverse (flush finalState finalCurrent finalOut)


emojiInText : Dict String String -> String -> String
emojiInText emojis text =
    if String.contains ":" text then
        emojiInPieces emojis (String.split ":" text)

    else
        text


{-| `text` split on `:`: a piece is a shortcode when it's a known one with a piece after it (the closing
colon). Anything else keeps its colon and the next piece gets its own chance, so `10:30 :smile:` works.
-}
emojiInPieces : Dict String String -> List String -> String
emojiInPieces emojis =
    -- Accumulates (reversed) instead of concatenating on the way back up, so every call is a tail call
    -- and Elm compiles it to a loop: a hostile server's status can have as many colons as it likes.
    emojiInPiecesHelp emojis []


emojiInPiecesHelp : Dict String String -> List String -> List String -> String
emojiInPiecesHelp emojis done pieces =
    case pieces of
        before :: candidate :: after :: rest ->
            case Dict.get candidate emojis of
                Just url ->
                    if String.startsWith "https://" url then
                        emojiInPiecesHelp emojis (emojiImage candidate url :: before :: done) (after :: rest)

                    else
                        emojiInPiecesHelp emojis (":" :: before :: done) (candidate :: after :: rest)

                Nothing ->
                    emojiInPiecesHelp emojis (":" :: before :: done) (candidate :: after :: rest)

        [ before, candidate ] ->
            String.concat (List.reverse (candidate :: ":" :: before :: done))

        [ only ] ->
            String.concat (List.reverse (only :: done))

        [] ->
            String.concat (List.reverse done)


emojiImage : String -> String -> String
emojiImage shortcode url =
    let
        label : String
        label =
            attributeEscape (":" ++ shortcode ++ ":")
    in
    "<img class=\"custom-emoji\" src=\"" ++ attributeEscape url ++ "\" alt=\"" ++ label ++ "\" title=\"" ++ label ++ "\">"


attributeEscape : String -> String
attributeEscape =
    String.replace "&" "&amp;" >> String.replace "\"" "&quot;" >> String.replace "<" "&lt;" >> String.replace ">" "&gt;"


{-| `quote.quoted_status` (a full `Status`) if the server inlined it, else just `quote.quoted_status_id`
(a `ShallowQuote`, or an `accepted` quote whose status wasn't hydrated); no `quote` at all, `null`, or a
`pending`/`rejected`/`revoked` one (neither field set) is `Nothing`.
-}
quoteDecoder : Decoder (Maybe Quote)
quoteDecoder =
    Decode.oneOf
        [ Decode.at [ "quote", "quoted_status" ] (Decode.lazy (\_ -> decoder))
            |> Decode.map (\status -> Just (Quote { id = status.id, status = Just status }))
        , Decode.at [ "quote", "quoted_status_id" ] Decode.string
            |> Decode.map (\id -> Just (Quote { id = id, status = Nothing }))
        , Decode.succeed Nothing
        ]


mediaAttachmentDecoder : Decoder MediaAttachment
mediaAttachmentDecoder =
    Decode.map6 MediaAttachment
        (Decode.field "id" Decode.string)
        (Decode.field "url" Decode.string)
        -- Mastodon's own "unset" convention for `description` is `null`, not an absent key or `""`
        -- (unlike `display_name`/`avatar` above) -- `Decode.nullable` reads that as `Nothing` directly.
        (Decode.field "description" (Decode.nullable Decode.string) |> Decode.map (Maybe.andThen nonEmpty))
        (Decode.field "type" Decode.string)
        (mediaDimensionDecoder "width")
        (mediaDimensionDecoder "height")


{-| An attachment's own width or height, or its preview's (the same shape) where the instance only knows that one.
-}
mediaDimensionDecoder : String -> Decoder (Maybe Int)
mediaDimensionDecoder dimension =
    Decode.maybe
        (Decode.oneOf
            [ Decode.at [ "meta", "original", dimension ] Decode.int
            , Decode.at [ "meta", "small", dimension ] Decode.int
            ]
        )


{-| A `Status`'s translation into a Rellm `Post` -- `id` is just Mastodon's own bare `status.id`
(a numeric string), _not_ further namespaced with `instanceHost` the way it briefly was: a federated
post's own `id` is never used or compared on its own anywhere in this app, always alongside its
synthetic host (`Components.Pages.PostsPage.feedSourceKey`'s own `"mastodon:" ++ instanceHost`, or
`Components.Posts.postHref`'s own `id@host` route) -- see `Components.Posts.parseFederatedPostId`,
which reconstructs `instanceHost` from _that_ host string rather than from `id` itself. Keeping `id`
bare avoids doubly encoding the same instance host in both halves of a `/post/id@host` URL. `content`
is left as Mastodon's own sanitized HTML (Mastodon strips dangerous tags server-side before ever
serving it back), not converted to/from Markdown -- `Components.Markdown.view` (every render site's
own path for `Post.content`) detects that and renders it as HTML directly rather than misreading it
as Markdown source, see its own doc. `visibility` is always `GLOBALPUBLIC`: a `Status` fetched off a
public timeline endpoint is definitionally public. `author.avatar` uses `MediaReference.url` (see
that field's own doc in `protos/media.proto`) rather than `id`, since this avatar isn't and never
will be Rellm-hosted media. `media` uses the same `.url` approach, via `toMediaReference` -- see
`toPostWith`'s own doc for why it's sometimes left empty regardless of `status.mediaAttachments`.
-}
toPost : String -> Status -> Post
toPost =
    toPostWith { includeSensitiveMedia = False, quoteDepth = 1 }


{-| `fetchStatus`'s own translation, unlike `toPost` -- see that function's own doc on why a single
post's own page, unlike a feed/card, is allowed to actually show media Mastodon flagged `sensitive`.
-}
toPostIncludingSensitiveMedia : String -> Status -> Post
toPostIncludingSensitiveMedia =
    toPostWith { includeSensitiveMedia = True, quoteDepth = 1 }


{-| `toPost`'s real implementation -- `media` is left `[]` for a `status.sensitive` status unless
`includeSensitiveMedia` says otherwise, rather than rendering it (blurred, behind a reveal button, or
otherwise) -- Rellm has no NSFW-filtering concept of its own to hook a "sensitive" flag into (nothing
comparable exists for a native Rellm post), so the only two options for a flagged Mastodon status'
media are "never render it via `Post.media` at all" (every feed/card context -- `toPost`, used by
`fetchPosts`/`fetchAccountStatuses`) or "the viewer already explicitly opened this exact post" (the
one case `includeSensitiveMedia` allows -- see `Components.Mastodon.MastodonPostPage`, whose `init` is
the only caller of `toPostIncludingSensitiveMedia`, via `fetchStatus`). When media actually was
stripped this way, `media` becomes `[ sensitiveMediaHiddenPlaceholder ]` rather than plain `[]`, so
`Components.Posts.hasHiddenSensitiveMedia` can tell "hidden sensitive media" apart from "no media at
all" and show its own "This post contains sensitive media" notice, itself linking through to
`MastodonPostPage` (the one place this post's media does render) -- see `sensitiveMediaHiddenId`'s
own doc. A non-`sensitive` status' media is unaffected either way.

`quoteDepth` is how many levels of `status.quote` to carry into `Post.quotedPost` (a card is 1, a
status' own page `maxPageQuoteDepth`, see `fetchStatusWithQuotes`) -- each quoted post is itself
translated as `includeSensitiveMedia = False`, since it's only ever shown as an embedded card whose own
link leads to a page where that media can actually be revealed.
-}
toPostWith : { includeSensitiveMedia : Bool, quoteDepth : Int } -> String -> Status -> Post
toPostWith { includeSensitiveMedia, quoteDepth } instanceHost status =
    { defaultPost
        | id = status.id
        , author = Just (toAuthor instanceHost status)
        , content = Just status.content
        , link = orElseMaybe status.url status.uri
        , context =
            if status.inReplyToId /= Nothing then
                REPLY

            else
                POST
        , visibility = GLOBALPUBLIC
        , media =
            if status.sensitive && not includeSensitiveMedia then
                if List.isEmpty status.mediaAttachments then
                    []

                else
                    [ sensitiveMediaHiddenPlaceholder ]

            else
                List.map toMediaReference status.mediaAttachments
        , createdAt = Just (posixToTimestamp status.createdAt)
        , lastActivityAt = Just (posixToTimestamp status.createdAt)
        , unauthenticatedStarCount = int64FromInt status.favouritesCount

        -- No separate "direct replies" vs. "whole nested thread" distinction Mastodon's own
        -- `replies_count` could split across (unlike a real Rellm post's `replyCount`/
        -- `responseCount`) -- setting both the same makes `Components.Posts.commentCountText`
        -- show it as a single number rather than a misleading "x/x".
        , replyCount = status.repliesCount
        , responseCount = status.repliesCount
        , quotedPost =
            case status.quote of
                Just (Quote quote) ->
                    if quoteDepth > 0 then
                        Maybe.map (toPostWith { includeSensitiveMedia = False, quoteDepth = quoteDepth - 1 } instanceHost >> wrapPost) quote.status

                    else
                        Nothing

                Nothing ->
                    Nothing
    }


sensitiveMediaHiddenPlaceholder : MediaReference
sensitiveMediaHiddenPlaceholder =
    { defaultMediaReference | id = sensitiveMediaHiddenId }


{-| A `MediaAttachment`'s translation into a `MediaReference` -- `id` is Mastodon's own attachment id
(see `MediaAttachment.id`'s own doc) -- unlike a real Rellm media id, never used to actually resolve a
URL (`Components.MediaRenderer.authorizedUrl` uses `.url` first, see its own doc), but still needed
as a genuinely distinct value: `Shared.MediaViewerPanel`'s open-by-id/page-by-id/`Html.Keyed` logic
all key off `MediaReference.id`, and a post with more than one attachment would otherwise leave every
one of them sharing `defaultMediaReference`'s own blank `""` id, breaking "which image did I actually
tap" and Next/Prev paging alike. `url` (not Rellm-hosted, so never resolved through
`RellmServers.mediaUrl`) and `name` (Mastodon's `description`, i.e. this attachment's alt text --
`Components.MediaRenderer.view` renders `MediaReference.name` as an image's `alt`, not `.description`)
carry the actual content. `sizes` gets a single synthetic `MEDIACONVERSIONORIGINAL` entry just so
`MediaRenderer.contentTypeOf`/`aspectRatioOf` (which both read a real upload's `sizes`, ordinarily
populated server-side) have something to key off of here too -- `contentType` is coarsened to
`mediaType ++ "/*"` since Mastodon's own `image`/`video`/`gifv`/`audio` vocabulary doesn't give an
actual MIME subtype, and `MediaRenderer.viewHelper` only ever inspects the `/`-prefix anyway
(`"image"` vs. `"video"` vs. everything else, which falls back to a generic downloadable-object embed
-- covers `audio`/`unknown` attachments too, rather than mis-rendering them as images).
-}
toMediaReference : MediaAttachment -> MediaReference
toMediaReference attachment =
    let
        -- "gifv" is Mastodon's own name for a silent, looping *video* (never an actual `.gif`) --
        -- coalesced with "video" here so `MediaRenderer.viewHelper`'s `"video" ->` branch (which
        -- only ever inspects `contentType`'s `/`-prefix) picks it up the same way.
        renderedType : String
        renderedType =
            if attachment.mediaType == "gifv" then
                "video"

            else
                attachment.mediaType
    in
    { defaultMediaReference
        | id = attachment.id
        , url = Just attachment.url
        , name = attachment.description
        , sizes =
            [ { defaultMediaSize
                | conversion = MEDIACONVERSIONORIGINAL
                , contentType = renderedType ++ "/*"
                , aspectRatio = Maybe.map2 (\w h -> toFloat w / toFloat h) attachment.width attachment.height
              }
            ]
    }


{-| `GET /api/v1/timelines/public?local=true&limit=20` -- the local (this-instance-only) public
timeline, unauthenticated, already translated via `toPost`. `before`, if given, restricts it to statuses
posted before that time (`Components.Pages.PostsPage`'s "Posts Before" tab) -- see `maxIdBefore`.
`cursor` is the previous page's returned cursor (`Nothing` for the first page) -- see `pageOf`.
`local=true` rather than the federated
(whole-known-network) timeline, since connecting one instance shouldn't implicitly pull in every
server it happens to federate with too -- mirrors Rellm's own `ALL_ACCESSIBLE_POSTS` being scoped
to _this_ server's own posts, not every server it's federated with either.
-}
fetchPosts : String -> Maybe Time.Posix -> Maybe String -> Task Http.Error ( List Post, Maybe String )
fetchPosts instanceHost before cursor =
    Http.task
        { method = "GET"
        , headers = []
        , url =
            "https://"
                ++ instanceHost
                ++ "/api/v1/timelines/public?local=true&limit=20"
                ++ maxIdParam before cursor
        , body = Http.emptyBody
        , resolver = jsonResolver (Decode.list decoder) (\metadata _ -> Http.BadStatus metadata.statusCode)
        , timeout = Just 10000
        }
        |> Task.map (pageOf instanceHost)


{-| A page of statuses that have media attachments, for the Video and Audio pages (they keep the video and
audio ones -- see `Shared.Federation.Media`): `GET /api/v1/timelines/tag/:tag?only_media=true` when `query`
has a word to use as a hashtag (a public timeline can't be text-searched without logging in, but a hashtag
timeline can), otherwise the instance's local public timeline with `only_media=true`. Unauthenticated.
`cursor` pages as in `fetchPosts`.
-}
fetchMediaPosts : String -> String -> Maybe String -> Task Http.Error ( List Post, Maybe String )
fetchMediaPosts instanceHost query cursor =
    let
        tag : String
        tag =
            query
                |> String.trim
                |> String.words
                |> List.head
                |> Maybe.withDefault ""
                |> String.filter (\char -> Char.isAlphaNum char || char == '_')

        path : String
        path =
            if String.isEmpty tag then
                "/api/v1/timelines/public?local=true&only_media=true&limit=40"

            else
                "/api/v1/timelines/tag/" ++ Url.percentEncode tag ++ "?only_media=true&limit=40"
    in
    Http.task
        { method = "GET"
        , headers = []
        , url = "https://" ++ instanceHost ++ path ++ maxIdParam Nothing cursor
        , body = Http.emptyBody
        , resolver = jsonResolver (Decode.list decoder) (\metadata _ -> Http.BadStatus metadata.statusCode)
        , timeout = Just 10000
        }
        |> Task.map (pageOf instanceHost)


{-| A timeline page as `Components.Pages.PostsPage` pages through it: the posts, and the cursor that asks
for the page after them -- `max_id` is the id of the page's last (oldest) status, which Mastodon answers with
the statuses older than it -- or `Nothing` once a page comes back empty, the end of the timeline.
-}
pageOf : String -> List Status -> ( List Post, Maybe String )
pageOf instanceHost statuses =
    ( List.map (toPost instanceHost) statuses
    , statuses |> List.reverse |> List.head |> Maybe.map .timelineId
    )


{-| The `&max_id=` query fragment of a timeline request: the `cursor` (the last status of the previous page)
if there is one, else `before`'s `maxIdBefore`, else nothing.
-}
maxIdParam : Maybe Time.Posix -> Maybe String -> String
maxIdParam before cursor =
    case cursor of
        Just maxId ->
            "&max_id=" ++ maxId

        Nothing ->
            before |> Maybe.map (\cutoff -> "&max_id=" ++ maxIdBefore cutoff) |> Maybe.withDefault ""


{-| The `max_id` that makes a Mastodon timeline start just before `cutoff`. Mastodon status ids are
"snowflakes": the millisecond Unix timestamp shifted left 16 bits, with a sequence in the low bits, so
the id for a moment is just `millis * 65536` and "older than this id" means "posted before that moment".
(A cutoff in the 2020s makes that a 57-bit number -- `millis` is exact, and a power-of-two multiple of it
is too, though `String.fromInt` may print the last digit or two rounded, which is far below the 65536-wide
sequence space of one millisecond.) Not every Mastodon-API server uses snowflakes (Pleroma, GoToSocial
don't); on one of those the cutoff just won't narrow the timeline.
-}
maxIdBefore : Time.Posix -> String
maxIdBefore cutoff =
    String.fromInt (Time.posixToMillis cutoff * 65536)


{-| `GET /api/v1/timelines/home?limit=20` as the account holding `accessToken` -- its home timeline, i.e.
the statuses of the accounts it follows (and its own), newest first; already translated via `toPost`.
Needs the `read:statuses` scope, covered by the `read` scope Rellm has always requested. `before` and
`cursor` work like `fetchPosts'` (see `maxIdBefore`, `pageOf`). `Components.Pages.PostsPage`'s "Following" sort uses it in place
of `fetchPosts`.
-}
fetchHomeTimeline : String -> String -> Maybe Time.Posix -> Maybe String -> Task Http.Error ( List Post, Maybe String )
fetchHomeTimeline instanceHost accessToken before cursor =
    Http.task
        { method = "GET"
        , headers = authHeaders accessToken
        , url =
            "https://"
                ++ instanceHost
                ++ "/api/v1/timelines/home?limit=20"
                ++ maxIdParam before cursor
        , body = Http.emptyBody
        , resolver = jsonResolver (Decode.list decoder) (\metadata _ -> Http.BadStatus metadata.statusCode)
        , timeout = Just 10000
        }
        |> Task.map (pageOf instanceHost)


{-| `GET /api/v1/trends/statuses?limit=20` -- the instance's trending statuses (Mastodon's own "what's
popular lately" ranking, hours-to-days of engagement), unauthenticated like `fetchPosts` and already
translated via `toPost`. Instances can switch trends off, in which case this is just an empty list.
`Components.Pages.PostsPage`'s "Recently Popular Posts" sort uses it in place of `fetchPosts`. Trends are a
ranking, not a timeline, so there is no `max_id` to page by: its `cursor` is how many statuses came before
(the `offset` query parameter), and the next one is that plus this page's length -- `Nothing` once a page
comes back empty (instances only trend a few dozen statuses, so that is usually the second page).
-}
fetchTrendingPosts : String -> Maybe String -> Task Http.Error ( List Post, Maybe String )
fetchTrendingPosts instanceHost cursor =
    let
        offset : Int
        offset =
            cursor |> Maybe.andThen String.toInt |> Maybe.withDefault 0
    in
    Http.task
        { method = "GET"
        , headers = []
        , url = "https://" ++ instanceHost ++ "/api/v1/trends/statuses?limit=20&offset=" ++ String.fromInt offset
        , body = Http.emptyBody
        , resolver = jsonResolver (Decode.list decoder) (\metadata _ -> Http.BadStatus metadata.statusCode)
        , timeout = Just 10000
        }
        |> Task.map
            (\statuses ->
                ( List.map (toPost instanceHost) statuses
                , if List.isEmpty statuses then
                    Nothing

                  else
                    Just (String.fromInt (offset + List.length statuses))
                )
            )


{-| `GET /api/v1/statuses/:id` -- a single status, by id, unauthenticated (same public-endpoint
reasoning as `fetchPosts`), already translated via `toPostIncludingSensitiveMedia` -- see that
function's own doc on why this, alone among every fetch here, doesn't strip a `sensitive` status'
media. Unlike `fetchPosts`, this works regardless of whether `local=true` would apply -- a direct id
lookup isn't scoped to "this instance's own timeline" the way browsing one is. The `Bool` alongside
`Post` is `status.sensitive` itself -- `toPostIncludingSensitiveMedia` already folds `sensitive`
media _into_ `Post.media` unconditionally, so this is `Components.Mastodon.MastodonPostPage`'s only way
to still tell "sensitive, shown because the viewer clicked past a warning" apart from "never flagged
at all" -- see that module's own `sensitiveMediaRevealed`.
-}
fetchStatus : String -> String -> Task Http.Error ( Post, Bool )
fetchStatus instanceHost statusId =
    fetchRawStatus instanceHost statusId
        |> Task.map (\status -> ( toPostIncludingSensitiveMedia instanceHost status, status.sensitive ))


{-| A status to embed as a quote card (`Components.QuotedLink`), translated like a feed card (`toPost`:
sensitive media stays hidden, the first quote carried along). Fails (any `Http.Error`) when `instanceHost` isn't
a Mastodon server or the status isn't public -- which is how `Shared.QuoteLinks` finds out a link wasn't one.
-}
fetchEmbeddedStatus : String -> String -> Task Http.Error Post
fetchEmbeddedStatus instanceHost statusId =
    fetchRawStatus instanceHost statusId |> Task.map (toPost instanceHost)


{-| `fetchStatus`, but also resolving the status' chain of quotes up to `maxPageQuoteDepth` deep into
`Post.quotedPost`, for a status' own page. The server only inlines the first quoted status (any
further one is a bare `quoted_status_id`), so each further level is a separate `GET /api/v1/statuses/:id`
-- sequential, since each needs the previous one's quote id. A quote that can't be fetched just ends the
chain there rather than failing the whole status.
-}
fetchStatusWithQuotes : String -> String -> Task Http.Error ( Post, Bool )
fetchStatusWithQuotes instanceHost statusId =
    fetchStatusWithQuotesAs Nothing instanceHost statusId


{-| `fetchStatusWithQuotes` as the account holding `accessToken` (one on `instanceHost` itself), so a status only
that account may see -- its own followers-only or direct one -- can be loaded too. (Quoted statuses are still
fetched anonymously.)
-}
fetchStatusWithQuotesAs : Maybe String -> String -> String -> Task Http.Error ( Post, Bool )
fetchStatusWithQuotesAs accessToken instanceHost statusId =
    fetchRawStatusAs accessToken instanceHost statusId
        |> Task.andThen (expandQuotes instanceHost maxPageQuoteDepth)
        |> Task.map
            (\status ->
                ( toPostWith { includeSensitiveMedia = True, quoteDepth = maxPageQuoteDepth } instanceHost status
                , status.sensitive
                )
            )


expandQuotes : String -> Int -> Status -> Task Http.Error Status
expandQuotes instanceHost depth status =
    case status.quote of
        Just (Quote quote) ->
            if depth <= 0 then
                Task.succeed status

            else
                (case quote.status of
                    Just hydrated ->
                        Task.succeed (Just hydrated)

                    Nothing ->
                        fetchRawStatus instanceHost quote.id
                            |> Task.map Just
                            |> Task.onError (\_ -> Task.succeed Nothing)
                )
                    |> Task.andThen
                        (\maybeQuoted ->
                            case maybeQuoted of
                                Just quoted ->
                                    expandQuotes instanceHost (depth - 1) quoted
                                        |> Task.map (\expanded -> { status | quote = Just (Quote { quote | status = Just expanded }) })

                                Nothing ->
                                    Task.succeed status
                        )

        Nothing ->
            Task.succeed status


fetchRawStatus : String -> String -> Task Http.Error Status
fetchRawStatus instanceHost statusId =
    fetchRawStatusAs Nothing instanceHost statusId


fetchRawStatusAs : Maybe String -> String -> String -> Task Http.Error Status
fetchRawStatusAs accessToken instanceHost statusId =
    Http.task
        { method = "GET"
        , headers = accessToken |> Maybe.map authHeaders |> Maybe.withDefault []
        , url = "https://" ++ instanceHost ++ "/api/v1/statuses/" ++ statusId
        , body = Http.emptyBody
        , resolver = jsonResolver decoder (\metadata _ -> Http.BadStatus metadata.statusCode)
        , timeout = Just 10000
        }


{-| `GET /api/v1/statuses/:id/context` -- the status' whole conversation, unauthenticated for a public
status (same reasoning as `fetchStatus`). Mastodon returns two _flat_ lists (`ancestors`, oldest first;
`descendants`, in thread order), so this folds `descendants` back into a tree via each status'
`in_reply_to_id` (see `buildReplyTree`) -- a `Thread`'s `replies` are the direct children of `statusId`
itself, each carrying its own nested `Post.replies`. Uses `toPost`, not `toPostIncludingSensitiveMedia`:
a reply's media is a feed/card-style context (`Components.Posts.replyCard`'s own hidden-placeholder
gate links through to the reply's own page for revealing it).
-}
fetchThread : String -> String -> Task Http.Error Thread
fetchThread =
    fetchThreadAs Nothing


{-| `fetchThread` as the account holding `accessToken` (an account on `instanceHost` itself -- a token means
nothing to any other instance), so replies only that account may see -- its own followers-only/direct ones --
are in the thread too.
-}
fetchThreadAs : Maybe String -> String -> String -> Task Http.Error Thread
fetchThreadAs accessToken instanceHost statusId =
    Http.task
        { method = "GET"
        , headers = accessToken |> Maybe.map authHeaders |> Maybe.withDefault []
        , url = "https://" ++ instanceHost ++ "/api/v1/statuses/" ++ statusId ++ "/context"
        , body = Http.emptyBody
        , resolver =
            jsonResolver
                (Decode.map2 Tuple.pair
                    (Decode.field "ancestors" (Decode.list decoder))
                    (Decode.field "descendants" (Decode.list decoder))
                )
                (\metadata _ -> Http.BadStatus metadata.statusCode)
        , timeout = Just 10000
        }
        |> Task.map
            (\( ancestors, descendants ) ->
                { ancestors = List.map (toPost instanceHost) ancestors
                , replies = buildReplyTree instanceHost (groupByParent descendants) statusId
                }
            )


groupByParent : List Status -> Dict String (List Status)
groupByParent statuses =
    List.foldr
        (\status acc ->
            case status.inReplyToId of
                Just parentId ->
                    Dict.update parentId (\existing -> Just (status :: Maybe.withDefault [] existing)) acc

                Nothing ->
                    acc
        )
        Dict.empty
        statuses


{-| Every status replying (directly) to `parentId`, each recursively carrying its own replies in
`Post.replies` -- `childrenByParent`'s lists are already in `descendants`' own order (see
`groupByParent`'s `foldr`). Terminates since a status can't be its own ancestor.
-}
buildReplyTree : String -> Dict String (List Status) -> String -> List Post
buildReplyTree instanceHost childrenByParent parentId =
    Dict.get parentId childrenByParent
        |> Maybe.withDefault []
        |> List.map
            (\status ->
                let
                    post : Post
                    post =
                        toPost instanceHost status
                in
                { post | replies = buildReplyTree instanceHost childrenByParent status.id |> List.map wrapPost }
            )


{-| `POST /api/v1/statuses/:id/favourite` (or `/unfavourite`) against `instanceHost`, authenticated
with `accessToken` -- needs the `write:favourites` OAuth scope (see `public/index.html`'s
`mastodonRegisterApp`/authorize URL), which a token connected before that scope was requested won't
have (the instance answers 403, surfacing as `Http.BadStatus 403`). Idempotent on Mastodon's own side
(favouriting an already-favourited status just returns it again), so callers needn't check first.
-}
setFavourite : Bool -> String -> String -> String -> Task Http.Error ()
setFavourite favourite =
    statusAction
        (if favourite then
            "favourite"

         else
            "unfavourite"
        )


{-| `POST /api/v1/statuses/:id/bookmark` (or `/unbookmark`), as `setFavourite`. Needs the `write:bookmarks` scope, which an account
connected before Rellm asked for it doesn't have (a 403): it has to be connected again.
-}
setBookmark : Bool -> String -> String -> String -> Task Http.Error ()
setBookmark bookmark =
    statusAction
        (if bookmark then
            "bookmark"

         else
            "unbookmark"
        )


statusAction : String -> String -> String -> String -> Task Http.Error ()
statusAction action instanceHost accessToken statusId =
    Http.task
        { method = "POST"
        , headers = [ Http.header "Authorization" ("Bearer " ++ accessToken) ]
        , url = "https://" ++ instanceHost ++ "/api/v1/statuses/" ++ statusId ++ "/" ++ action
        , body = Http.emptyBody
        , resolver = jsonResolver (Decode.succeed ()) (\metadata _ -> Http.BadStatus metadata.statusCode)
        , timeout = Just 10000
        }


orElseMaybe : Maybe a -> Maybe a -> Maybe a
orElseMaybe first fallback =
    case first of
        Just _ ->
            first

        Nothing ->
            fallback


{-| `GET /api/v1/statuses/:id` on `instanceHost` (unauthenticated -- public statuses only) for just the
status' ActivityPub `uri` (else its `url`): the one identifier every other instance can resolve to its own
copy, see `resolveStatusId`. Fails if neither is present.
-}
fetchStatusUri : String -> String -> Task Http.Error String
fetchStatusUri instanceHost statusId =
    Http.task
        { method = "GET"
        , headers = []
        , url = "https://" ++ instanceHost ++ "/api/v1/statuses/" ++ Url.percentEncode statusId
        , body = Http.emptyBody
        , resolver =
            jsonResolver
                (Decode.map2 orElseMaybe
                    (Decode.maybe (Decode.field "uri" Decode.string))
                    (Decode.maybe (Decode.field "url" Decode.string))
                    |> Decode.andThen
                        (\found ->
                            case found of
                                Just id ->
                                    Decode.succeed id

                                Nothing ->
                                    Decode.fail "status has no uri"
                        )
                )
                (\metadata _ -> Http.BadStatus metadata.statusCode)
        , timeout = Just 10000
        }


{-| `GET /api/v2/search?resolve=true` for a status' ActivityPub `uri` (or, failing that, its public
`url`; `fetchStatusUri` finds whichever exists) -- the id that same status has on
`instanceHost`, which is what that instance's favourite endpoint needs. A status' id is only
meaningful to the instance it came from, so starring a post viewed through some other instance first
has to find (federating it in, if needed) its copy on the connected account's own one. Fails (an
`Http.BadBody`) if the instance can't resolve it.
-}
resolveStatusId : String -> String -> String -> Task Http.Error String
resolveStatusId instanceHost accessToken statusUrl =
    Http.task
        { method = "GET"
        , headers = [ Http.header "Authorization" ("Bearer " ++ accessToken) ]
        , url = "https://" ++ instanceHost ++ "/api/v2/search?type=statuses&resolve=true&limit=1&q=" ++ Url.percentEncode statusUrl
        , body = Http.emptyBody
        , resolver =
            jsonResolver
                (Decode.field "statuses" (Decode.list (Decode.field "id" Decode.string))
                    |> Decode.andThen
                        (\ids ->
                            case ids of
                                first :: _ ->
                                    Decode.succeed first

                                [] ->
                                    Decode.fail "status not found"
                        )
                )
                (\metadata _ -> Http.BadStatus metadata.statusCode)
        , timeout = Just 10000
        }


{-| `GET /api/v1/favourites?limit=40` -- the connected account's own server-side favourites, newest
first, following the `Link: <...>; rel="next"` header page by page until `maxServerStars` are loaded (or there
are no more). The pair is the favourites and whether there are more than were loaded -- Mastodon (like
Bluesky) never says how many there are in total. Needs the `read:favourites` scope -- covered by the `read`
scope Rellm has always requested. Statuses are translated with `toPost instanceHost` -- see
`Shared.StarredPanel`'s own doc on how these show up as its "Server" tab.

The next page's URL comes from the server's response, and this request carries the account's access token,
so it is only followed if it is on the account's own instance.
-}
fetchFavourites : String -> String -> Task Http.Error ( List Post, Bool )
fetchFavourites instanceHost accessToken =
    favouritesFrom instanceHost accessToken ("https://" ++ instanceHost ++ "/api/v1/favourites?limit=40") [] 1


{-| `fetchFavourites` for the account's bookmarks (`GET /api/v1/bookmarks`), Mastodon's private saves.
-}
fetchBookmarks : String -> String -> Task Http.Error ( List Post, Bool )
fetchBookmarks instanceHost accessToken =
    favouritesFrom instanceHost accessToken ("https://" ++ instanceHost ++ "/api/v1/bookmarks?limit=40") [] 1


favouritesFrom : String -> String -> String -> List Post -> Int -> Task Http.Error ( List Post, Bool )
favouritesFrom instanceHost accessToken url collected page =
    Http.task
        { method = "GET"
        , headers = [ Http.header "Authorization" ("Bearer " ++ accessToken) ]
        , url = url
        , body = Http.emptyBody
        , resolver = jsonResolverWithHeaders (Decode.list decoder) (\metadata _ -> Http.BadStatus metadata.statusCode)
        , timeout = Just 10000
        }
        |> Task.andThen
            (\( statuses, headers ) ->
                let
                    all : List Post
                    all =
                        collected ++ List.map (toPost instanceHost) statuses

                    next : Maybe String
                    next =
                        Dict.get "link" headers |> Maybe.andThen nextLink
                in
                case next of
                    Nothing ->
                        Task.succeed ( List.take maxServerStars all, List.length all > maxServerStars )

                    Just nextUrl ->
                        if not (isOnInstance instanceHost nextUrl) then
                            -- A next page we won't follow (our token only goes to the account's own instance) is
                            -- still more favourites than are loaded.
                            Task.succeed ( List.take maxServerStars all, True )

                        else if List.length all >= maxServerStars || page >= maxServerStarPages then
                            Task.succeed ( List.take maxServerStars all, True )

                        else
                            -- A later page failing keeps what is already loaded (and says there is more) instead
                            -- of failing the whole list; only the first page's failure is a failure.
                            -- ...except a rejected token (401): `performWithMastodonAccount` has to see that to
                            -- refresh the session and run the whole fetch again, so it is passed on.
                            favouritesFrom instanceHost accessToken nextUrl all (page + 1)
                                |> Task.onError
                                    (\err ->
                                        if err == Http.BadStatus 401 then
                                            Task.fail err

                                        else
                                            Task.succeed ( List.take maxServerStars all, True )
                                    )
            )


{-| Whether `url` is an `https` URL on `instanceHost` itself -- the only place the account's access token may be
sent. Hostnames are case-insensitive, so `Mastodon.Social` is `mastodon.social`; the host must end at a `/`
(so `https://mastodon.social.evil.example/` and `https://mastodon.social@evil.example/` are not it), and any
port is part of the host.
-}
isOnInstance : String -> String -> Bool
isOnInstance instanceHost url =
    String.startsWith (String.toLower ("https://" ++ instanceHost ++ "/")) (String.toLower url)


{-| The `rel="next"` URL of an HTTP `Link` header (`<https://x/api/v1/favourites?max_id=1>; rel="next", <...>;
rel="prev"`), if it has one.
-}
nextLink : String -> Maybe String
nextLink header =
    header
        |> String.split ","
        |> List.filter (String.contains "rel=\"next\"")
        |> List.head
        |> Maybe.andThen (String.split "<" >> List.drop 1 >> List.head)
        |> Maybe.andThen (String.split ">" >> List.head)
        |> Maybe.map String.trim


toAuthor : String -> Status -> Author
toAuthor instanceHost status =
    { defaultAuthor
        | userId = "mastodon:" ++ instanceHost ++ ":" ++ status.authorUsername
        , username =
            Just
                (if String.contains "@" status.authorAcct then
                    status.authorAcct

                 else
                    status.authorAcct ++ "@" ++ instanceHost
                )
        , realName = status.authorDisplayName
        , avatar = status.authorAvatarUrl |> Maybe.map (\url -> wrapMediaReference { defaultMediaReference | url = Just url })
    }


{-| Just the fields of Mastodon's `Account` entity that `MastodonUserProfilePage`/`MastodonUsersPage`
need -- see <https://docs.joinmastodon.org/entities/Account/>. `id` is this instance's own internal
account id (opaque, instance-specific -- never shown, only threaded back into
`fetchAccountStatuses`/`fetchFollowers`/`fetchFollowing`), distinct from `username` (the handle a
person actually types/sees, and what `MastodonUserProfilePage`'s own route is keyed by -- see
`Components.Users.parseFederatedUserId`).
-}
type alias Account =
    { id : String
    , username : String
    , displayName : Maybe String
    , note : Maybe String
    , avatarUrl : Maybe String
    , followersCount : Int
    , followingCount : Int
    , statusesCount : Int

    -- Whether this account approves followers manually -- when `True`, `fetchFollowers`/
    -- `fetchFollowing` come back an empty list (not an error) unless the requester is
    -- authenticated as this account or one it's approved, since Mastodon treats a locked
    -- account's own relationship lists as private. Lets `Components.Pages.UsersPage` show "this
    -- account's followers/following are private" instead of a misleading "nobody here yet" for
    -- that specific, common case.
    , locked : Bool
    }


accountDecoder : Decoder Account
accountDecoder =
    Decode.map2 (\emojis account -> { account | note = Maybe.map (renderCustomEmoji emojis) account.note })
        emojisDecoder
        rawAccountDecoder


rawAccountDecoder : Decoder Account
rawAccountDecoder =
    Decode.map8
        (\id username displayName note avatarUrl followersCount followingCount statusesCount locked ->
            { id = id
            , username = username
            , displayName = displayName
            , note = note
            , avatarUrl = avatarUrl
            , followersCount = followersCount
            , followingCount = followingCount
            , statusesCount = statusesCount
            , locked = locked
            }
        )
        (Decode.field "id" Decode.string)
        (Decode.field "username" Decode.string)
        (Decode.field "display_name" Decode.string |> Decode.map nonEmpty)
        (Decode.field "note" Decode.string |> Decode.map nonEmpty)
        (Decode.field "avatar" Decode.string |> Decode.map nonEmpty)
        (Decode.field "followers_count" Decode.int)
        (Decode.field "following_count" Decode.int)
        (Decode.field "statuses_count" Decode.int)
        |> Decode.andThen (\f -> Decode.map f (Decode.oneOf [ Decode.field "locked" Decode.bool, Decode.succeed False ]))


{-| `GET /api/v1/accounts/lookup?acct=username` -- resolves a bare Mastodon username (as it appears
in a route, or as typed into a search box) to its full `Account` on `instanceHost`, unauthenticated.
The one call every one of `MastodonUserProfilePage`'s other fetches (`fetchAccountStatuses`/
`fetchFollowers`/`fetchFollowing`) depends on first, since those all key off `Account.id`, not the
username itself.
-}
lookupAccount : String -> String -> Task Http.Error Account
lookupAccount instanceHost username =
    Http.task
        { method = "GET"
        , headers = []
        , url = "https://" ++ instanceHost ++ "/api/v1/accounts/lookup?acct=" ++ Url.percentEncode username
        , body = Http.emptyBody
        , resolver = jsonResolver accountDecoder (\metadata _ -> Http.BadStatus metadata.statusCode)
        , timeout = Just 10000
        }


{-| `GET /api/v1/accounts/:id/statuses` -- `accountId`'s own authored posts (`exclude_replies`/
`exclude_reblogs`, so a profile's post list reads like Mastodon's own "Posts" tab rather than "Posts
and replies," and skips bare boosts, which carry no `content` of their own for `toPost` to show --
`Status.reblog` nests the original post's own content separately, which this doesn't bother
following), already translated via `toPost`. Unlike `fetchPosts`' local timeline, this is one
specific account's posts regardless of which instance the _viewer_ is on -- exactly what
`MastodonUserProfilePage`'s embedded `Components.Pages.PostsPage` needs (see that module's own
`MastodonAccountFeed` `FeedSource`).
-}
fetchAccountStatuses : String -> String -> Maybe String -> Task Http.Error ( List Post, Maybe String )
fetchAccountStatuses instanceHost accountId cursor =
    Http.task
        { method = "GET"
        , headers = []
        , url = "https://" ++ instanceHost ++ "/api/v1/accounts/" ++ accountId ++ "/statuses?exclude_replies=true&exclude_reblogs=true&limit=20" ++ maxIdParam Nothing cursor
        , body = Http.emptyBody
        , resolver = jsonResolver (Decode.list decoder) (\metadata _ -> Http.BadStatus metadata.statusCode)
        , timeout = Just 10000
        }
        |> Task.map (pageOf instanceHost)


{-| `GET /api/v1/accounts/:id/followers` -- up to 40 of `accountId`'s followers, unauthenticated (an
unlocked account's follower list is public Mastodon API data, same as its profile/statuses). Returns
an empty list, not an error, for a _locked_ account's followers/following when the requester isn't
authenticated as that account or one it approved -- see `Account.locked`'s own doc; there's currently
no way to distinguish "genuinely has none" from "locked" in `Components.Pages.UsersPage`'s rendering,
an accepted first-pass limitation. No pagination beyond the first 40 either, mirroring
`Components.Pages.UsersPage`'s own lack of pagination for Rellm's real `GetUsers` RPC.
-}
fetchFollowers : String -> String -> Task Http.Error (List Account)
fetchFollowers instanceHost accountId =
    Http.task
        { method = "GET"
        , headers = []
        , url = "https://" ++ instanceHost ++ "/api/v1/accounts/" ++ accountId ++ "/followers?limit=40"
        , body = Http.emptyBody
        , resolver = jsonResolver (Decode.list accountDecoder) (\metadata _ -> Http.BadStatus metadata.statusCode)
        , timeout = Just 10000
        }


{-| `GET /api/v1/accounts/:id/following` -- `fetchFollowers`'s own doc, just the other direction.
-}
fetchFollowing : String -> String -> Task Http.Error (List Account)
fetchFollowing instanceHost accountId =
    Http.task
        { method = "GET"
        , headers = []
        , url = "https://" ++ instanceHost ++ "/api/v1/accounts/" ++ accountId ++ "/following?limit=40"
        , body = Http.emptyBody
        , resolver = jsonResolver (Decode.list accountDecoder) (\metadata _ -> Http.BadStatus metadata.statusCode)
        , timeout = Just 10000
        }


{-| `GET /api/v2/search?type=accounts&q=...` -- Mastodon's own account search against `instanceHost`,
unauthenticated (works on most instances for a plain text query; `resolve=true` would additionally
try a remote webfinger lookup for an exact `user@host` query, not requested here since
`Components.Pages.UsersPage`'s own People-page search is about discovering matching accounts by
name, not resolving one already-known handle -- that's what `lookupAccount` is for). Backs
`UsersPage`'s own unfiltered listing once a search is typed in, fanned out across every
browsed/connected Mastodon instance the same way `Components.Pages.PostsPage.mastodonHostsToFetch`
already does for post search.
-}
searchAccounts : String -> String -> Task Http.Error (List Account)
searchAccounts instanceHost query =
    Http.task
        { method = "GET"
        , headers = []
        , url = "https://" ++ instanceHost ++ "/api/v2/search?type=accounts&limit=20&q=" ++ Url.percentEncode query
        , body = Http.emptyBody
        , resolver = jsonResolver (Decode.field "accounts" (Decode.list accountDecoder)) (\metadata _ -> Http.BadStatus metadata.statusCode)
        , timeout = Just 10000
        }


{-| Mastodon's own `visibility` values for a new status -- unlike Rellm's `Visibility` there is no one-to-one
mapping, so `Shared.MarkdownPanel` offers these natively when replying on Mastodon. A status' visibility
can't be changed after the fact (`PUT /api/v1/statuses/:id` ignores it), so it's only ever picked for a new one.
-}
type MastodonVisibility
    = MastodonPublic
    | MastodonUnlisted
    | MastodonFollowersOnly
    | MastodonMentionedOnly


allVisibilities : List MastodonVisibility
allVisibilities =
    [ MastodonPublic, MastodonUnlisted, MastodonFollowersOnly, MastodonMentionedOnly ]


visibilityLabel : MastodonVisibility -> String
visibilityLabel visibility =
    case visibility of
        MastodonPublic ->
            "Public"

        MastodonUnlisted ->
            "Unlisted"

        MastodonFollowersOnly ->
            "Followers only"

        MastodonMentionedOnly ->
            "Mentioned only"


visibilityValue : MastodonVisibility -> String
visibilityValue visibility =
    case visibility of
        MastodonPublic ->
            "public"

        MastodonUnlisted ->
            "unlisted"

        MastodonFollowersOnly ->
            "private"

        MastodonMentionedOnly ->
            "direct"


authHeaders : String -> List Http.Header
authHeaders accessToken =
    [ Http.header "Authorization" ("Bearer " ++ accessToken) ]


{-| `POST /api/v1/statuses` as the account holding `accessToken` -- needs the `write:statuses` OAuth scope
(see `public/index.html`'s `mastodonRegisterApp`/authorize URL); a token connected before that scope was
requested gets a 403. `inReplyToId` is the parent's id _on `instanceHost`_ (see `resolveStatusId` for a
status viewed through another instance); without one it's a top-level status. `text` is sent verbatim --
Mastodon doesn't render Markdown. Resolves to the new status' public `url`, when it has one.
-}
postStatus : String -> String -> { text : String, inReplyToId : Maybe String, visibility : MastodonVisibility } -> Task Http.Error (Maybe String)
postStatus instanceHost accessToken { text, inReplyToId, visibility } =
    Http.task
        { method = "POST"
        , headers = authHeaders accessToken
        , url = "https://" ++ instanceHost ++ "/api/v1/statuses"
        , body =
            Http.jsonBody
                (Encode.object
                    (( "status", Encode.string text )
                        :: ( "visibility", Encode.string (visibilityValue visibility) )
                        :: (inReplyToId |> Maybe.map (\id -> [ ( "in_reply_to_id", Encode.string id ) ]) |> Maybe.withDefault [])
                    )
                )
        , resolver = jsonResolver (Decode.maybe (Decode.field "url" Decode.string)) (\metadata _ -> Http.BadStatus metadata.statusCode)
        , timeout = Just 10000
        }


{-| `GET /api/v1/statuses/:id/source` -- the plain text a status was written as (what an edit should start
from; the displayed `content` is HTML-derived and lossy, e.g. for mentions).
-}
fetchStatusSource : String -> String -> String -> Task Http.Error String
fetchStatusSource instanceHost accessToken statusId =
    Http.task
        { method = "GET"
        , headers = authHeaders accessToken
        , url = "https://" ++ instanceHost ++ "/api/v1/statuses/" ++ statusId ++ "/source"
        , body = Http.emptyBody
        , resolver = jsonResolver (Decode.field "text" Decode.string) (\metadata _ -> Http.BadStatus metadata.statusCode)
        , timeout = Just 10000
        }


{-| `PUT /api/v1/statuses/:id` with new `text`. The endpoint replaces the status' attachments and content
warning with whatever it's sent, so the current ones are read first (`GET /api/v1/statuses/:id`) and sent
back unchanged -- editing the text mustn't silently drop media.
-}
editStatus : String -> String -> String -> String -> Task Http.Error ()
editStatus instanceHost accessToken statusId text =
    Http.task
        { method = "GET"
        , headers = authHeaders accessToken
        , url = "https://" ++ instanceHost ++ "/api/v1/statuses/" ++ statusId
        , body = Http.emptyBody
        , resolver =
            jsonResolver
                (Decode.map4 (\mediaIds sensitive spoiler hasPoll -> { mediaIds = mediaIds, sensitive = sensitive, spoiler = spoiler, hasPoll = hasPoll })
                    (Decode.oneOf [ Decode.field "media_attachments" (Decode.list (Decode.field "id" Decode.string)), Decode.succeed [] ])
                    (Decode.oneOf [ Decode.field "sensitive" Decode.bool, Decode.succeed False ])
                    (Decode.oneOf [ Decode.field "spoiler_text" Decode.string, Decode.succeed "" ])
                    (Decode.oneOf [ Decode.field "poll" (Decode.nullable Decode.value) |> Decode.map ((/=) Nothing), Decode.succeed False ])
                )
                (\metadata _ -> Http.BadStatus metadata.statusCode)
        , timeout = Just 10000
        }
        |> Task.andThen
            (\{ mediaIds, sensitive, spoiler, hasPoll } ->
                -- Editing without sending the poll back would delete it.
                if hasPoll then
                    Task.fail (Http.BadBody "mastodon-poll")

                else
                Http.task
                    { method = "PUT"
                    , headers = authHeaders accessToken
                    , url = "https://" ++ instanceHost ++ "/api/v1/statuses/" ++ statusId
                    , body =
                        Http.jsonBody
                            (Encode.object
                                [ ( "status", Encode.string text )
                                , ( "media_ids", Encode.list Encode.string mediaIds )
                                , ( "sensitive", Encode.bool sensitive )
                                , ( "spoiler_text", Encode.string spoiler )
                                ]
                            )
                    , resolver = jsonResolver (Decode.succeed ()) (\metadata _ -> Http.BadStatus metadata.statusCode)
                    , timeout = Just 10000
                    }
            )


{-| Who can see the status `statusId` on `instanceHost`.
-}
fetchVisibility : String -> String -> String -> Task Http.Error MastodonVisibility
fetchVisibility instanceHost accessToken statusId =
    Http.task
        { method = "GET"
        , headers = authHeaders accessToken
        , url = "https://" ++ instanceHost ++ "/api/v1/statuses/" ++ statusId
        , body = Http.emptyBody
        , resolver =
            jsonResolver
                (Decode.field "visibility" Decode.string
                    |> Decode.map
                        (\value ->
                            allVisibilities
                                |> List.filter (\v -> visibilityValue v == value)
                                |> List.head
                                |> Maybe.withDefault MastodonFollowersOnly
                        )
                )
                (\metadata _ -> Http.BadStatus metadata.statusCode)
        , timeout = Just 10000
        }


{-| Of two visibilities, the one fewer people can see -- a reply is never more public than what it answers.
-}
narrowerVisibility : MastodonVisibility -> MastodonVisibility -> MastodonVisibility
narrowerVisibility a b =
    let
        rank : MastodonVisibility -> Int
        rank visibility =
            case visibility of
                MastodonPublic ->
                    0

                MastodonUnlisted ->
                    1

                MastodonFollowersOnly ->
                    2

                MastodonMentionedOnly ->
                    3
    in
    if rank a >= rank b then
        a

    else
        b


{-| `DELETE /api/v1/statuses/:id` -- only works on the account's own status (`statusId` on `instanceHost`).
-}
deleteStatus : String -> String -> String -> Task Http.Error ()
deleteStatus instanceHost accessToken statusId =
    Http.task
        { method = "DELETE"
        , headers = authHeaders accessToken
        , url = "https://" ++ instanceHost ++ "/api/v1/statuses/" ++ statusId
        , body = Http.emptyBody
        , resolver = jsonResolver (Decode.succeed ()) (\metadata _ -> Http.BadStatus metadata.statusCode)
        , timeout = Just 10000
        }


{-| What the connected account's follow relationship to another account is -- `requested` is a follow
request still waiting on a locked account's approval.
-}
type alias Relationship =
    { following : Bool
    , requested : Bool
    }


relationshipDecoder : Decoder Relationship
relationshipDecoder =
    Decode.map2 Relationship
        (Decode.oneOf [ Decode.field "following" Decode.bool, Decode.succeed False ])
        (Decode.oneOf [ Decode.field "requested" Decode.bool, Decode.succeed False ])


{-| `GET /api/v2/search?type=accounts&resolve=true` for `acct` (`user@host`) -- the id that account has on
`instanceHost`, which is what that instance's follow endpoints need (an account id is only meaningful to
the instance it came from, like a status id -- see `resolveStatusId`).
-}
resolveAccountId : String -> String -> String -> Task Http.Error String
resolveAccountId instanceHost accessToken acct =
    Http.task
        { method = "GET"
        , headers = authHeaders accessToken
        , url = "https://" ++ instanceHost ++ "/api/v2/search?type=accounts&resolve=true&limit=1&q=" ++ Url.percentEncode acct
        , body = Http.emptyBody
        , resolver =
            jsonResolver
                (Decode.field "accounts" (Decode.list (Decode.field "id" Decode.string))
                    |> Decode.andThen
                        (\ids ->
                            case ids of
                                first :: _ ->
                                    Decode.succeed first

                                [] ->
                                    Decode.fail "account not found"
                        )
                )
                (\metadata _ -> Http.BadStatus metadata.statusCode)
        , timeout = Just 10000
        }


{-| `GET /api/v1/accounts/relationships` for `accountId` (on `instanceHost`) -- covered by the `read` scope.
-}
fetchRelationship : String -> String -> String -> Task Http.Error Relationship
fetchRelationship instanceHost accessToken accountId =
    Http.task
        { method = "GET"
        , headers = authHeaders accessToken
        , url = "https://" ++ instanceHost ++ "/api/v1/accounts/relationships?id%5B%5D=" ++ Url.percentEncode accountId
        , body = Http.emptyBody
        , resolver =
            jsonResolver
                (Decode.list relationshipDecoder
                    |> Decode.andThen
                        (\relationships ->
                            case relationships of
                                first :: _ ->
                                    Decode.succeed first

                                [] ->
                                    Decode.fail "no relationship"
                        )
                )
                (\metadata _ -> Http.BadStatus metadata.statusCode)
        , timeout = Just 10000
        }


{-| `POST /api/v1/accounts/:id/follow` (or `/unfollow`) -- needs the `write:follows` OAuth scope (see
`public/index.html`'s authorize URL); a token connected before it was requested gets a 403. Resolves to
the new relationship (a locked account answers `requested`, not `following`).
-}
setFollowing : Bool -> String -> String -> String -> Task Http.Error Relationship
setFollowing follow instanceHost accessToken accountId =
    Http.task
        { method = "POST"
        , headers = authHeaders accessToken
        , url = "https://" ++ instanceHost ++ "/api/v1/accounts/" ++ accountId ++ "/" ++ (if follow then "follow" else "unfollow")
        , body = Http.emptyBody
        , resolver = jsonResolver relationshipDecoder (\metadata _ -> Http.BadStatus metadata.statusCode)
        , timeout = Just 10000
        }


{-| The editable parts of the connected account's own profile, as plain text (`note` is `source.note` -- the
bio as written, not the HTML it renders to).
-}
type alias OwnProfile =
    { displayName : String
    , note : String
    }


{-| `GET /api/v1/accounts/verify_credentials` -- the connected account's current display name and plain-text
bio, to start an edit from. Covered by the `read` scope.
-}
fetchOwnProfile : String -> String -> Task Http.Error OwnProfile
fetchOwnProfile instanceHost accessToken =
    Http.task
        { method = "GET"
        , headers = authHeaders accessToken
        , url = "https://" ++ instanceHost ++ "/api/v1/accounts/verify_credentials"
        , body = Http.emptyBody
        , resolver =
            jsonResolver
                (Decode.map2 OwnProfile
                    (Decode.oneOf [ Decode.field "display_name" Decode.string, Decode.succeed "" ])
                    (Decode.oneOf [ Decode.at [ "source", "note" ] Decode.string, Decode.succeed "" ])
                )
                (\metadata _ -> Http.BadStatus metadata.statusCode)
        , timeout = Just 10000
        }


{-| `PATCH /api/v1/accounts/update_credentials` with a new display name and bio -- needs the `write:accounts`
OAuth scope (see `public/index.html`'s authorize URL); a token connected before it was requested gets a 403.
-}
updateOwnProfile : String -> String -> OwnProfile -> Task Http.Error ()
updateOwnProfile instanceHost accessToken profile =
    Http.task
        { method = "PATCH"
        , headers = authHeaders accessToken
        , url = "https://" ++ instanceHost ++ "/api/v1/accounts/update_credentials"
        , body =
            Http.jsonBody
                (Encode.object
                    [ ( "display_name", Encode.string profile.displayName )
                    , ( "note", Encode.string profile.note )
                    ]
                )
        , resolver = jsonResolver (Decode.succeed ()) (\metadata _ -> Http.BadStatus metadata.statusCode)
        , timeout = Just 10000
        }


{-| `GET /api/v1/accounts/:id/statuses?only_media=true` as the account holding `accessToken` -- its own statuses that
carry media (what "your media" is on Mastodon, which can't list uploads that aren't on a post), including its
unlisted/followers-only ones, already translated via `toPost`. `accountId` is the account's id on `instanceHost`.
`cursor` pages as in `fetchPosts`.
-}
fetchOwnMediaStatuses : String -> String -> String -> Maybe String -> Task Http.Error ( List Post, Maybe String )
fetchOwnMediaStatuses instanceHost accessToken accountId cursor =
    Http.task
        { method = "GET"
        , headers = authHeaders accessToken
        , url =
            "https://"
                ++ instanceHost
                ++ "/api/v1/accounts/"
                ++ accountId
                ++ "/statuses?only_media=true&exclude_reblogs=true&limit=30"
                ++ maxIdParam Nothing cursor
        , body = Http.emptyBody
        , resolver = jsonResolver (Decode.list decoder) (\metadata _ -> Http.BadStatus metadata.statusCode)
        , timeout = Just 10000
        }
        |> Task.map (pageOf instanceHost)


{-| `POST /api/v2/media` -- uploads `file` (with `description` as its alt text) and resolves to the new attachment's
id once the instance has finished processing it (video and audio are processed asynchronously: the upload answers
202 with no `url` yet, so this polls `GET /api/v1/media/:id`, up to about a minute). Needs the `write:media`
OAuth scope (see `public/index.html`'s authorize URL); a token connected before it was requested gets a 403.
An attachment on its own is deleted after a while -- `postStatusWithMedia` is what keeps it.
-}
uploadMedia : String -> String -> File -> String -> Task Http.Error String
uploadMedia instanceHost accessToken file description =
    Http.task
        { method = "POST"
        , headers = authHeaders accessToken
        , url = "https://" ++ instanceHost ++ "/api/v2/media"
        , body = Http.multipartBody [ Http.filePart "file" file, Http.stringPart "description" description ]
        , resolver =
            jsonResolver
                (Decode.map2 Tuple.pair
                    (Decode.field "id" Decode.string)
                    (Decode.oneOf [ Decode.field "url" (Decode.nullable Decode.string) |> Decode.map (\url -> url /= Nothing), Decode.succeed False ])
                )
                (\metadata _ -> Http.BadStatus metadata.statusCode)
        , timeout = Just 120000
        }
        |> Task.andThen
            (\( id, ready ) ->
                if ready then
                    Task.succeed id

                else
                    waitForMedia instanceHost accessToken id 30
            )


{-| Polls `GET /api/v1/media/:id` once a second until the attachment has its `url` (or `attemptsLeft` runs out,
which fails as a timeout).
-}
waitForMedia : String -> String -> String -> Int -> Task Http.Error String
waitForMedia instanceHost accessToken id attemptsLeft =
    if attemptsLeft <= 0 then
        Task.fail Http.Timeout

    else
        Process.sleep 1000
            |> Task.andThen
                (\() ->
                    Http.task
                        { method = "GET"
                        , headers = authHeaders accessToken
                        , url = "https://" ++ instanceHost ++ "/api/v1/media/" ++ id
                        , body = Http.emptyBody
                        , resolver =
                            jsonResolver
                                (Decode.oneOf [ Decode.field "url" (Decode.nullable Decode.string) |> Decode.map (\url -> url /= Nothing), Decode.succeed False ])
                                (\metadata _ -> Http.BadStatus metadata.statusCode)
                        , timeout = Just 10000
                        }
                )
            |> Task.andThen
                (\ready ->
                    if ready then
                        Task.succeed id

                    else
                        waitForMedia instanceHost accessToken id (attemptsLeft - 1)
                )


{-| `POST /api/v1/statuses` with `text` and the already-uploaded attachments `mediaIds` -- `postStatus`'s
counterpart for a post that carries media. Resolves to the new status' public `url`, when it has one.
-}
postStatusWithMedia : String -> String -> { text : String, mediaIds : List String, visibility : MastodonVisibility } -> Task Http.Error (Maybe String)
postStatusWithMedia instanceHost accessToken { text, mediaIds, visibility } =
    Http.task
        { method = "POST"
        , headers = authHeaders accessToken
        , url = "https://" ++ instanceHost ++ "/api/v1/statuses"
        , body =
            Http.jsonBody
                (Encode.object
                    [ ( "status", Encode.string text )
                    , ( "visibility", Encode.string (visibilityValue visibility) )
                    , ( "media_ids", Encode.list Encode.string mediaIds )
                    ]
                )
        , resolver = jsonResolver (Decode.maybe (Decode.field "url" Decode.string)) (\metadata _ -> Http.BadStatus metadata.statusCode)
        , timeout = Just 10000
        }
