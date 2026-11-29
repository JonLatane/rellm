module Components.TagApprovals exposing
    ( Model
    , Msg
    , empty
    , fetchAll
    , pendingCount
    , update
    , view
    )

{-| The Tags tab of `Components.Pages.MessagesPage` (and so of `Shared.MessagingPanel`, which embeds it): the posts
and events the signed-in user has been tagged in, to approve or decline, plus the "friends can tag me without
approval" setting (`User.friend_tag_moderation`). Self-contained like `Components.FulfillmentThreads` (its own fetches,
counts and views) and, like it, can't import `Shared`.

Every signed-in account on a connected server gets its own section (`GetTags` is the caller's own tags, per server).
A server that doesn't know `GetTags` yet just shows a short note rather than failing the page.

A tag is `PENDING` until the tagged user decides (`UpdateTag`): approving shows them on the post, declining hides the
tag from everyone but them -- and they can change their mind later, so a declined tag stays listed with an Approve
button. The tab's badge is `pendingCount`.

-}

import Components.Authors as Authors
import Components.Posts as Posts
import Components.Users as Users
import Dict exposing (Dict)
import Grpc
import Html exposing (Html, a, button, div, input, label, p, span, text)
import Html.Attributes exposing (checked, class, disabled, href, type_)
import Html.Events exposing (onCheck, onClick)
import Proto.Rellm exposing (Post, Tag, User, defaultGetTagsRequest, defaultTag, unwrapPost)
import Proto.Rellm.Moderation exposing (Moderation(..))
import Proto.Rellm.Rellm as Rellm
import Shared.AccountsPanel as AccountsPanel
import Shared.AccountsPanel.RellmAccounts as RellmAccounts exposing (RellmAccount)
import Shared.AccountsPanel.RellmServers as RellmServers exposing (withAccessToken)
import Task exposing (Task)
import UI.Classes exposing (classes, hostnameToCSSClass)


type Status
    = Loading
    | Loaded (List Tag)
    | Failed


{-| One signed-in account's tags. Keyed in `Model.feeds` by `rellmAccountId`, so two accounts on one server (or one
on each of several servers) never overwrite each other.
-}
type alias Feed =
    { host : String
    , account : RellmAccount
    , status : Status

    -- `User.friend_tag_moderation` -- `Nothing` until the user has been fetched.
    , friendTagModeration : Maybe Moderation
    , savingSetting : Bool
    , settingError : Maybe String
    }


type alias Model =
    { feeds : Dict String Feed

    -- How many listing fetches are in flight per account (a count, so an older response can't end the spinner while a
    -- newer fetch is still running) -- see `isRefreshing`.
    , inFlight : Dict String Int

    -- Tag keys (`tagKey`) with an approve/decline in flight.
    , deciding : Dict String ()
    , decideError : Maybe String
    }


type Msg
    = GotTags String (Result Grpc.Error ( Maybe AccountsPanel.Msg, List Tag ))
    | GotUser String (Result Grpc.Error ( Maybe AccountsPanel.Msg, User ))
    | DecideClicked String Tag Moderation
    | GotDecided String String (Result Grpc.Error ( Maybe AccountsPanel.Msg, Tag ))
    | FriendSettingToggled String Bool
    | GotFriendSetting String (Result Grpc.Error ( Maybe AccountsPanel.Msg, User ))


empty : Model
empty =
    { feeds = Dict.empty
    , inFlight = Dict.empty
    , deciding = Dict.empty
    , decideError = Nothing
    }


{-| Tags still waiting for their tagged user, across every account -- the Tags tab's badge.
-}
pendingCount : Model -> Int
pendingCount model =
    model.feeds
        |> Dict.values
        |> List.map
            (\feed ->
                case feed.status of
                    Loaded tags ->
                        List.length (List.filter (\tag -> tag.moderation == PENDING) tags)

                    _ ->
                        0
            )
        |> List.sum


tagKey : Tag -> String
tagKey tag =
    tag.postId ++ "|" ++ (tag.taggedUser |> Maybe.map .userId |> Maybe.withDefault "")



-- FETCH


{-| Refetches every signed-in account's own tags (and its `friend_tag_moderation`). Cheap -- one small RPC each -- so
callers just call it on every poll.
-}
fetchAll : AccountsPanel.Model -> Model -> ( Model, Cmd Msg )
fetchAll accountsPanelModel model =
    let
        entries : List RellmAccount
        entries =
            AccountsPanel.enabledAccounts accountsPanelModel
                |> List.filter
                    (\account ->
                        RellmServers.knownConnectedRellmServer accountsPanelModel.servers account.server /= Nothing
                    )

        ids : List String
        ids =
            List.map RellmAccounts.rellmAccountId entries

        synced : Dict String Feed
        synced =
            List.foldl
                (\account acc ->
                    let
                        id : String
                        id =
                            RellmAccounts.rellmAccountId account
                    in
                    case Dict.get id acc of
                        Just feed ->
                            Dict.insert id { feed | account = account } acc

                        Nothing ->
                            Dict.insert id
                                { host = account.server
                                , account = account
                                , status = Loading
                                , friendTagModeration = Nothing
                                , savingSetting = False
                                , settingError = Nothing
                                }
                                acc
                )
                model.feeds
                entries
                |> Dict.filter (\id _ -> List.member id ids)

        tagsCmd : RellmAccount -> Cmd Msg
        tagsCmd account =
            AccountsPanel.performWithAccountServer
                accountsPanelModel
                ( Just account.userId, account.server )
                (\server token -> tagPages server token 0 [])
                |> Task.attempt (GotTags (RellmAccounts.rellmAccountId account))

        userCmd : RellmAccount -> Cmd Msg
        userCmd account =
            AccountsPanel.performWithAccountServer
                accountsPanelModel
                ( Just account.userId, account.server )
                (\server token ->
                    Grpc.new Rellm.getCurrentUser {}
                        |> Grpc.setHost (RellmServers.rellmServerUrl server)
                        |> withAccessToken (Just token)
                        |> Grpc.toTask
                )
                |> Task.attempt (GotUser (RellmAccounts.rellmAccountId account))
    in
    ( { model
        | feeds = synced
        , inFlight = List.foldl (\id -> Dict.update id (\n -> Just (Maybe.withDefault 0 n + 1))) model.inFlight ids
      }
    , Cmd.batch (List.concatMap (\account -> [ tagsCmd account, userCmd account ]) entries)
    )



{-| `GetTags` returns one page (`tagsPageSize`) at a time, newest first: keeps asking for the next while a page comes back
full, so older tags can be approved or declined too and `pendingCount` covers all of them (up to `maxTagPages`).
-}
tagPages : RellmServers.RellmServer -> String -> Int -> List Tag -> Task Grpc.Error (List Tag)
tagPages server token page loaded =
    Grpc.new Rellm.getTags { defaultGetTagsRequest | page = page }
        |> Grpc.setHost (RellmServers.rellmServerUrl server)
        |> withAccessToken (Just token)
        |> Grpc.toTask
        |> Task.andThen
            (\response ->
                let
                    all : List Tag
                    all =
                        loaded ++ response.tags
                in
                if List.length response.tags >= tagsPageSize && page + 1 < maxTagPages then
                    tagPages server token (page + 1) all

                else
                    Task.succeed all
            )


{-| The server's `GetTags` page size (`rpcs/posts/get_tags.rs`).
-}
tagsPageSize : Int
tagsPageSize =
    50


maxTagPages : Int
maxTagPages =
    20



-- UPDATE


update : AccountsPanel.Model -> Msg -> Model -> ( Model, Cmd Msg, Maybe AccountsPanel.Msg )
update accountsPanelModel msg model =
    case msg of
        GotTags id (Ok ( maybeMsg, tags )) ->
            ( { model
                | feeds = Dict.update id (Maybe.map (\feed -> { feed | status = Loaded tags })) model.feeds
                , inFlight = finishRequest id model.inFlight
              }
            , Cmd.none
            , maybeMsg
            )

        GotTags id (Err _) ->
            ( { model
                | feeds = Dict.update id (Maybe.map (\feed -> { feed | status = Failed })) model.feeds
                , inFlight = finishRequest id model.inFlight
              }
            , Cmd.none
            , Nothing
            )

        GotUser id (Ok ( maybeMsg, user )) ->
            ( { model
                | feeds =
                    Dict.update id
                        (Maybe.map
                            (\feed ->
                                -- Don't clobber a toggle that is still being saved with a read that predates it.
                                if feed.savingSetting then
                                    feed

                                else
                                    { feed | friendTagModeration = Just user.friendTagModeration }
                            )
                        )
                        model.feeds
              }
            , Cmd.none
            , maybeMsg
            )

        GotUser _ (Err _) ->
            ( model, Cmd.none, Nothing )

        DecideClicked id tag moderation ->
            case Dict.get id model.feeds of
                Just feed ->
                    ( { model | deciding = Dict.insert (id ++ "/" ++ tagKey tag) () model.deciding, decideError = Nothing }
                    , decideCmd accountsPanelModel feed id tag moderation
                    , Nothing
                    )

                Nothing ->
                    ( model, Cmd.none, Nothing )

        GotDecided id key (Ok ( maybeMsg, updated )) ->
            ( { model
                | deciding = Dict.remove (id ++ "/" ++ key) model.deciding
                , feeds =
                    Dict.update id
                        (Maybe.map
                            (\feed ->
                                case feed.status of
                                    Loaded tags ->
                                        { feed
                                            | status =
                                                Loaded
                                                    (List.map
                                                        (\tag ->
                                                            if tagKey tag == key then
                                                                { tag | moderation = updated.moderation }

                                                            else
                                                                tag
                                                        )
                                                        tags
                                                    )
                                        }

                                    _ ->
                                        feed
                            )
                        )
                        model.feeds
              }
            , Cmd.none
            , maybeMsg
            )

        GotDecided id key (Err _) ->
            ( { model
                | deciding = Dict.remove (id ++ "/" ++ key) model.deciding
                , decideError = Just "Couldn't save that decision. Please try again."
              }
            , Cmd.none
            , Nothing
            )

        FriendSettingToggled id friendsMayTag ->
            case Dict.get id model.feeds of
                Just feed ->
                    let
                        desired : Moderation
                        desired =
                            if friendsMayTag then
                                UNMODERATED

                            else
                                PENDING
                    in
                    ( { model
                        | feeds =
                            Dict.insert id
                                { feed | friendTagModeration = Just desired, savingSetting = True, settingError = Nothing }
                                model.feeds
                      }
                    , Users.updateUser
                        accountsPanelModel
                        ( Just feed.account.userId, feed.account.server )
                        feed.account.userId
                        (\user -> { user | friendTagModeration = desired })
                        |> Task.attempt (GotFriendSetting id)
                    , Nothing
                    )

                Nothing ->
                    ( model, Cmd.none, Nothing )

        GotFriendSetting id (Ok ( maybeMsg, user )) ->
            ( { model
                | feeds =
                    Dict.update id
                        (Maybe.map (\feed -> { feed | friendTagModeration = Just user.friendTagModeration, savingSetting = False }))
                        model.feeds
              }
            , Cmd.none
            , maybeMsg
            )

        GotFriendSetting id (Err _) ->
            -- Put the checkbox back; the next poll re-reads the real value either way.
            ( { model
                | feeds =
                    Dict.update id
                        (Maybe.map
                            (\feed ->
                                { feed
                                    | friendTagModeration =
                                        Maybe.map
                                            (\m ->
                                                if m == UNMODERATED then
                                                    PENDING

                                                else
                                                    UNMODERATED
                                            )
                                            feed.friendTagModeration
                                    , savingSetting = False
                                    , settingError = Just "Couldn't save that setting. Please try again."
                                }
                            )
                        )
                        model.feeds
              }
            , Cmd.none
            , Nothing
            )


decideCmd : AccountsPanel.Model -> Feed -> String -> Tag -> Moderation -> Cmd Msg
decideCmd accountsPanelModel feed id tag moderation =
    AccountsPanel.performWithAccountServer
        accountsPanelModel
        ( Just feed.account.userId, feed.account.server )
        (\server token ->
            Grpc.new Rellm.updateTag
                { defaultTag
                    | postId = tag.postId
                    , taggedUser = tag.taggedUser
                    , moderation = moderation
                }
                |> Grpc.setHost (RellmServers.rellmServerUrl server)
                |> withAccessToken (Just token)
                |> Grpc.toTask
        )
        |> Task.attempt (GotDecided id (tagKey tag))


{-| One request finished: counts it down, dropping the entry at zero.
-}
finishRequest : String -> Dict String Int -> Dict String Int
finishRequest id =
    Dict.update id
        (\count ->
            case count of
                Just n ->
                    if n > 1 then
                        Just (n - 1)

                    else
                        Nothing

                Nothing ->
                    Nothing
        )



-- VIEW


{-| The tab's body: one section per signed-in account.
-}
view : String -> String -> AccountsPanel.Model -> Model -> Html Msg
view basePath viewingServerHost accountsPanelModel model =
    let
        feeds : List ( String, Feed )
        feeds =
            Dict.toList model.feeds
    in
    div [ class "tag-approvals" ]
        (if List.isEmpty feeds then
            [ p [ class "tag-approvals-empty" ] [ text "Sign in to a server to see the posts and events you're tagged in." ] ]

         else
            (case model.decideError of
                Just err ->
                    [ p [ class "tag-approvals-error" ] [ text err ] ]

                Nothing ->
                    []
            )
                ++ List.map (feedView basePath viewingServerHost accountsPanelModel model (List.length feeds > 1)) feeds
        )


feedView : String -> String -> AccountsPanel.Model -> Model -> Bool -> ( String, Feed ) -> Html Msg
feedView basePath viewingServerHost accountsPanelModel model showHeading ( id, feed ) =
    div [ classes [ "tag-approvals-feed", hostnameToCSSClass feed.host ] ]
        [ if showHeading then
            div [ class "tag-approvals-feed-heading" ] [ text (feed.account.username ++ " on " ++ feed.host) ]

          else
            text ""
        , friendSettingView id feed
        , case feed.status of
            Loading ->
                p [ class "tag-approvals-empty" ] [ text "Loading tags…" ]

            Failed ->
                p [ class "tag-approvals-empty" ] [ text "This server couldn't list your tags." ]

            Loaded [] ->
                p [ class "tag-approvals-empty" ] [ text "Nobody has tagged you yet." ]

            Loaded tags ->
                let
                    maybeServer : Maybe RellmServers.RellmServer
                    maybeServer =
                        RellmServers.rellmServerForHost accountsPanelModel.servers feed.host
                in
                div [ class "tag-approvals-list" ]
                    (List.map (tagView basePath viewingServerHost model maybeServer feed.account id) tags)
        ]


friendSettingView : String -> Feed -> Html Msg
friendSettingView id feed =
    div [ class "tag-approvals-setting" ]
        [ label [ class "tag-approvals-setting-label" ]
            [ input
                [ type_ "checkbox"
                , checked (feed.friendTagModeration == Just UNMODERATED)
                , disabled (feed.friendTagModeration == Nothing || feed.savingSetting)
                , onCheck (FriendSettingToggled id)
                ]
                []
            , text " Friends can tag me without my approval"
            ]
        , p [ class "tag-approvals-setting-note" ]
            [ text "Anyone else's tags always wait here for your approval." ]
        , case feed.settingError of
            Just err ->
                p [ class "tag-approvals-error" ] [ text err ]

            Nothing ->
                text ""
        ]


tagView : String -> String -> Model -> Maybe RellmServers.RellmServer -> RellmAccount -> String -> Tag -> Html Msg
tagView basePath viewingServerHost model maybeServer account id tag =
    let
        deciding : Bool
        deciding =
            Dict.member (id ++ "/" ++ tagKey tag) model.deciding

        decide : Moderation -> String -> String -> Html Msg
        decide moderation extraClass label_ =
            button
                [ type_ "button"
                , classes [ "tag-approvals-button", extraClass ]
                , disabled deciding
                , onClick (DecideClicked id tag moderation)
                ]
                [ text label_ ]

        maybePost : Maybe Post
        maybePost =
            Maybe.map unwrapPost tag.post
    in
    div [ classes [ "tag-approvals-tag", "tag-approvals-" ++ String.toLower (moderationName tag.moderation) ] ]
        [ div [ class "tag-approvals-tag-main" ]
            [ case maybePost of
                Just post ->
                    a [ class "tag-approvals-post-link", href (Posts.postHref basePath viewingServerHost account.server post) ]
                        [ text (Posts.postTitleText post) ]

                Nothing ->
                    span [ class "tag-approvals-post-link" ] [ text "A post you can't see" ]
            , div [ class "tag-approvals-tag-meta" ]
                [ text "Tagged by "
                , Authors.link basePath viewingServerHost account.server maybeServer (Just account) tag.taggedBy
                , span [ class "tag-approvals-status" ] [ text (" · " ++ statusText tag.moderation) ]
                ]
            ]
        , div [ class "tag-approvals-tag-actions" ]
            (case tag.moderation of
                PENDING ->
                    [ decide APPROVED "tag-approvals-approve" "Approve", decide REJECTED "tag-approvals-decline" "Decline" ]

                APPROVED ->
                    [ decide REJECTED "tag-approvals-decline" "Remove tag" ]

                _ ->
                    [ decide APPROVED "tag-approvals-approve" "Approve" ]
            )
        ]


moderationName : Moderation -> String
moderationName moderation =
    case moderation of
        PENDING ->
            "pending"

        APPROVED ->
            "approved"

        REJECTED ->
            "rejected"

        _ ->
            "approved"


statusText : Moderation -> String
statusText moderation =
    case moderation of
        PENDING ->
            "awaiting your approval"

        REJECTED ->
            "declined"

        _ ->
            "shown on the post"
