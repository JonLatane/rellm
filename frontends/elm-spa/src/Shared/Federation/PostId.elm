module Shared.Federation.PostId exposing (forPost, hostAndId, isOnOtherServer)

{-| The one ID a post of any network has on every Rellm server -- what `StarFederatedPost`, `SaveFederatedPost` and
`GetFederatedStars` take (`FederatedPostRequest.post_id` in `protos/posts.proto`), and what `Components.Posts.postHref` puts in
a `/post/...` link:

  - a Rellm post: `{id}@{frontend host}`
  - a Bluesky post: `{did}~{rkey}@bluesky`
  - a Mastodon status: `{id}@mastodon:{instance}`, as _the instance it was posted on_ numbers it

Everywhere else in this app a post is a `Post` plus the host string it was read from (`"mastodon:" ++ instance`, `"bluesky:"`, or a
Rellm host); these convert between the two. The rules are `FederatedPostId`'s in the backend, and `FederatedPostId`'s in the native
apps' cores -- keep them in step.

-}

import Proto.Rellm exposing (Post)
import Shared.Federation.Bluesky as Bluesky


{-| `post`'s federated ID, `host` being where it was read from.

A Mastodon status has another ID on every instance, so one read through some other instance is named by its public address, which has
the ID it was given where it was posted. An address that isn't in one of Mastodon's own forms (another ActivityPub server's) leaves
the reading instance's ID, the best there is.

-}
forPost : String -> Post -> String
forPost host post =
    if String.startsWith "bluesky:" host then
        Bluesky.routeId post.id ++ "@bluesky"

    else if String.startsWith "mastodon:" host then
        post.link |> Maybe.andThen mastodonOrigin |> Maybe.withDefault (post.id ++ "@" ++ String.toLower host)

    else
        post.id ++ "@" ++ String.toLower host


{-| `https://{instance}/@{name}/{id}`, `https://{instance}/users/{name}/statuses/{id}` or `https://{instance}/ap/users/{number}/statuses/{id}` as `{id}@mastodon:{instance}`.
-}
mastodonOrigin : String -> Maybe String
mastodonOrigin url =
    let
        named : String -> String -> Maybe String
        named instance id =
            if not (String.isEmpty instance) && not (String.isEmpty id) && String.all Char.isDigit id then
                Just (id ++ "@mastodon:" ++ String.toLower instance)

            else
                Nothing
    in
    case String.split "/" url of
        [ "https:", "", instance, name, id ] ->
            -- `/@name@elsewhere/{id}` is an instance's own page for someone else's status, so not its origin.
            if String.startsWith "@" name && not (String.contains "@" (String.dropLeft 1 name)) then
                named instance id

            else
                Nothing

        [ "https:", "", instance, "users", _, "statuses", id ] ->
            named instance id

        [ "https:", "", instance, "ap", "users", _, "statuses", id ] ->
            named instance id

        _ ->
            Nothing


{-| The host to read a federated ID's post from, and its ID there. `Nothing` for anything that isn't one.
-}
hostAndId : String -> Maybe ( String, String )
hostAndId federatedId =
    case String.split "@" federatedId of
        [ id, host ] ->
            if String.isEmpty id || String.isEmpty host then
                Nothing

            else if host == "bluesky" then
                Just ( "bluesky:", Bluesky.fromRouteId id )

            else
                Just ( host, id )

        _ ->
            Nothing


{-| Whether the post `federatedId` names lives somewhere other than on the Rellm server `host`, whose stars for it therefore have to
be asked for (`GetFederatedStars`) rather than being part of the post.
-}
isOnOtherServer : String -> String -> Bool
isOnOtherServer host federatedId =
    not (String.endsWith ("@" ++ String.toLower host) federatedId)
