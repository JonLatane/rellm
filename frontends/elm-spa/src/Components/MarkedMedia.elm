module Components.MarkedMedia exposing (Tab(..), tabs, view)

{-| My Media's three tabs -- what the account uploaded, what it starred and what it saved -- and the grid of the last two, for a Rellm
account (`Shared.MyMediaPanel`) or a connected Mastodon/Bluesky one (`Components.FederatedMyMedia`). The lists themselves are
`Shared.StarredPanel`'s; of a Mastodon/Bluesky list, what shows here is the files of the posts that have any.
-}

import Components.MediaRenderer as MediaRenderer
import Components.Posts as Posts
import Html exposing (Html, button, div, text)
import Html.Attributes exposing (attribute, class, type_)
import Html.Events exposing (onClick)
import Html.Keyed
import Proto.Rellm exposing (MediaReference, Post)
import Shared.AccountsPanel as AccountsPanel
import Shared.AccountsPanel.RellmAccounts as RellmAccounts
import Shared.AccountsPanel.RellmServers as RellmServers
import Shared.StarredPanel as StarredPanel
import UI.Classes exposing (classes)


type Tab
    = Uploads
    | Starred
    | Saved


tabs : Tab -> (Tab -> msg) -> Html msg
tabs current toMsg =
    let
        tab : Tab -> String -> Html msg
        tab value label =
            button
                [ classes
                    ("media-page-tab"
                        :: (if value == current then
                                [ "is-current" ]

                            else
                                []
                           )
                    )
                , type_ "button"
                , attribute "role" "tab"
                , attribute "aria-selected"
                    (if value == current then
                        "true"

                     else
                        "false"
                    )
                , onClick (toMsg value)
                ]
                [ text label ]
    in
    div [ classes [ "media-page-tabs", "my-media-tabs" ], attribute "role" "tablist" ]
        [ tab Uploads "Uploads", tab Starred "Starred", tab Saved "Saved" ]


{-| `listHost` is what `StarredPanel` files the account's lists under: a Rellm server, `mastodon:<instance>` or `bluesky:`. `onOpen` is
given what the media viewer needs: the files to page through (a post's, or every listed one of the same server), the post if it is one's,
the file tapped and its host.
-}
view :
    { accounts : AccountsPanel.Model
    , starred : StarredPanel.Model
    , listHost : String
    , search : String
    , zoom : Float
    , onOpen : List MediaReference -> Maybe Post -> String -> String -> msg
    , onStarred : StarredPanel.Msg -> msg
    }
    -> Tab
    -> List (Html msg)
view config tab =
    let
        mark : StarredPanel.Mark
        mark =
            if tab == Saved then
                StarredPanel.Save

            else
                StarredPanel.Star

        list : { loading : Bool, failed : Bool, media : List ( String, Post ) }
        list =
            StarredPanel.markedMedia mark config.listHost config.starred

        wanted : String
        wanted =
            String.toLower (String.trim config.search)

        matches : ( String, Post ) -> Bool
        matches ( _, post ) =
            String.isEmpty wanted || String.contains wanted (String.toLower (nameOf post))

        shown : List ( String, Post )
        shown =
            List.filter matches list.media

        sameServer : String -> List MediaReference
        sameServer host =
            shown |> List.filter (Tuple.first >> (==) host) |> List.concatMap (Tuple.second >> .media)

        tiles : ( String, Post ) -> List ( String, Html msg )
        tiles ( host, post ) =
            List.map (tile host post) post.media

        tile : String -> Post -> MediaReference -> ( String, Html msg )
        tile host post media =
            let
                open : msg
                open =
                    if Posts.isFederatedHost host then
                        config.onOpen post.media (Just post) media.id host

                    else
                        config.onOpen (sameServer host) Nothing media.id host
            in
            ( host ++ "/" ++ post.id ++ "/" ++ media.id
            , div [ class "my-media-panel-item", onClick open ]
                [ div [ class "my-media-panel-item-preview" ]
                    [ case Posts.mediaServer (RellmServers.rellmServerForHost config.accounts.servers host) host of
                        Just server ->
                            MediaRenderer.viewWithResolution MediaRenderer.TierMedium
                                MediaRenderer.ExtraSmall
                                MediaRenderer.ToWidthAndHeight
                                server
                                (RellmAccounts.enabledRellmAccountForServer config.accounts.accounts host)
                                False
                                MediaRenderer.init
                                (\_ -> open)
                                (\_ -> open)
                                media

                        Nothing ->
                            text ""
                    ]
                , div [ class "my-media-panel-item-name" ] [ text (nameOf post) ]
                , StarredPanel.starsView config.accounts config.starred host post
                    |> Posts.mapStarsView config.onStarred
                    |> Posts.starButton host
                ]
            )

        message : String -> List (Html msg)
        message words =
            [ div [ class "my-media-panel-message" ] [ text words ] ]
    in
    if not (List.isEmpty shown) then
        [ Html.Keyed.node "div"
            [ classes [ "my-media-panel-grid", "flip-animated-grid" ]

            -- (A custom property has to be set through the attribute: see `MyMediaPanel.contentView`.)
            , attribute "style" ("--my-media-zoom-size: " ++ String.fromFloat config.zoom ++ "px;")
            ]
            (List.concatMap tiles shown)
        ]

    else if list.loading then
        message "Loading…"

    else if list.failed then
        message "Couldn't load this list."

    else if not (List.isEmpty list.media) then
        message "No media matches your search."

    else if tab == Saved then
        message "No saved media yet."

    else
        message "No starred media yet."


nameOf : Post -> String
nameOf post =
    case Posts.postTitleText post of
        "" ->
            "Untitled"

        title ->
            title
