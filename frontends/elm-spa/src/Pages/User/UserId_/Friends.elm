module Pages.User.UserId_.Friends exposing (Model, Msg(..), fromShared, page)

{-| `/user/:id[@host]/friends` -- the users who mutually follow (and are
followed by) a user (looked up by (permanent) id). Mirrors
`Pages.User.UserId_.Posts` exactly --
resolves the `User` first via `Components.Users.Resolver` (`Resolver.ById`
instead of `Resolver.ByUsername`), then hands it to `Components.Pages.UsersPage`
(with `UserListingType.FRIENDS`) instead of `Components.Pages.PostsPage`.
-}

import Components.Pages.UsersPage as UsersPage
import Components.Users as Users
import Components.Users.Resolver as Resolver
import Effect exposing (Effect)
import Gen.Params.User.UserId_.Friends exposing (Params)
import Html exposing (p, text)
import Html.Attributes exposing (class)
import Page
import Proto.Rellm.UserListingType exposing (UserListingType(..))
import Request
import Shared
import UI
import View exposing (View)


page : Shared.Model -> Request.With Params -> Page.With Model Msg
page shared req =
    Page.advanced
        { init = init shared req
        , update = update shared req
        , view = view shared req
        , subscriptions = subscriptions
        }


type Model
    = Resolving Resolver.Model
    | Listing UsersPage.Model


type Msg
    = ResolverMsg Resolver.Msg
    | ListingMsg UsersPage.Msg


init : Shared.Model -> Request.With Params -> ( Model, Effect Msg )
init shared req =
    let
        ( userId, targetHost ) =
            Users.parseUserRouteId shared.accounts.mainFrontendHost req.params.userId
    in
    Resolver.init shared targetHost (Resolver.ById userId)
        |> Tuple.mapFirst Resolving
        |> Tuple.mapSecond (Effect.map ResolverMsg)


subscriptions : Model -> Sub Msg
subscriptions model =
    case model of
        Resolving resolverModel ->
            Sub.map ResolverMsg (Resolver.subscriptions resolverModel)

        Listing listingModel ->
            Sub.map ListingMsg (UsersPage.subscriptions listingModel)


update : Shared.Model -> Request.With Params -> Msg -> Model -> ( Model, Effect Msg )
update shared req msg model =
    case ( msg, model ) of
        ( ResolverMsg subMsg, Resolving resolverModel ) ->
            let
                ( newResolver, resolverEffect ) =
                    Resolver.update shared subMsg resolverModel
            in
            case newResolver.status of
                Resolver.Loaded user ->
                    let
                        ( listingModel, listingEffect ) =
                            UsersPage.init shared (Just ( newResolver.targetHost, user, FRIENDS )) Nothing req.key req.url.path req.query
                    in
                    ( Listing listingModel, Effect.batch [ Effect.map ResolverMsg resolverEffect, Effect.map ListingMsg listingEffect ] )

                _ ->
                    ( Resolving newResolver, Effect.map ResolverMsg resolverEffect )

        ( ListingMsg subMsg, Listing listingModel ) ->
            UsersPage.update shared subMsg listingModel
                |> Tuple.mapFirst Listing
                |> Tuple.mapSecond (Effect.map ListingMsg)

        ( ResolverMsg subMsg, Listing listingModel ) ->
            -- The resolver has already resolved (see above) -- any further
            -- `SharedMsg` it's forwarded (via `fromShared`) still needs to
            -- reach `UsersPage`, e.g. an `AccountsPanelMsg` it should
            -- re-fetch on, same as `Pages.User.UserId_.Posts` gets directly.
            case subMsg of
                Resolver.SharedMsg sharedMsg ->
                    UsersPage.update shared (UsersPage.fromShared sharedMsg) listingModel
                        |> Tuple.mapFirst Listing
                        |> Tuple.mapSecond (Effect.map ListingMsg)

                _ ->
                    ( model, Effect.none )

        _ ->
            ( model, Effect.none )


view : Shared.Model -> Request.With Params -> Model -> View Msg
view shared req model =
    { title = UI.pageTitle shared []
    , body =
        UI.layout shared
            req.route
            fromShared
            [ case model of
                Resolving _ ->
                    p [ class "posts-empty" ] [ text "Loading…" ]

                Listing listingModel ->
                    Html.map ListingMsg (UsersPage.view shared listingModel)
            ]
    }


{-| See `Components.Users.Resolver.fromShared`/`Components.Pages.UsersPage.fromShared`
-- lets `Main` notify this page of `Shared.Msg`s it didn't itself originate,
same as `Pages.User.UserId_.Posts.fromShared`.
-}
fromShared : Shared.Msg -> Msg
fromShared sharedMsg =
    ResolverMsg (Resolver.fromShared sharedMsg)
