module Shared.Federation.MediaId exposing (asPost, isMedia, mediaIdOn, named, referenceAsPost)

{-| Media items as things to star and save. A Rellm server's media item has the same marks a post has, kept by RPCs of its own
(`StarMedia`, `GetMediaStars`, ... -- see `MediaStarRequest` in `protos/media.proto`), so `Shared.StarredPanel` handles both with one set of
code: a media item goes through it as a `Post` made by `asPost`, whose ID is the item's with `media:` in front. Post IDs have no `:`
in them before the `@`, except Bluesky's, which start with `at:` or `did:`. Only `StarredPanel` ever sees such a post, and only
where it talks to a server or draws a row does it ask which of the two it has.

A Mastodon or Bluesky file isn't one of these: it belongs to a post, which is what gets starred.

-}

import Proto.Rellm exposing (Media, MediaReference, Post, defaultPost, unwrapAuthor)
import Shared.MediaViewerPanel as MediaViewerPanel


prefix : String
prefix =
    "media:"


asPost : Media -> Post
asPost media =
    let
        post : Post
        post =
            referenceAsPost (MediaViewerPanel.mediaToReference media)
    in
    { post | createdAt = media.createdAt }


{-| `asPost` where only a reference to the item is at hand.
-}
referenceAsPost : MediaReference -> Post
referenceAsPost media =
    { defaultPost
        | id = prefix ++ media.id
        , title = media.name
        , author = media.author |> Maybe.map unwrapAuthor
        , media = [ media ]
    }



{-| Whether a post's ID, federated ID or star key is a media item's.
-}
isMedia : String -> Bool
isMedia =
    String.startsWith prefix


{-| The ID to use for a media item in a request to the Rellm server `server`, given its prefixed ID and host: plain on its own server.
-}
mediaIdOn : String -> String -> String
mediaIdOn server federatedId =
    let
        id : String
        id =
            String.dropLeft (String.length prefix) federatedId
    in
    case String.split "@" id of
        [ plain, host ] ->
            if host == String.toLower server then
                plain

            else
                id

        _ ->
            id


{-| The other way round: the prefixed federated ID of an item that `server` named.
-}
named : String -> String -> String
named server id =
    if String.contains "@" id then
        prefix ++ id

    else
        prefix ++ id ++ "@" ++ String.toLower server
