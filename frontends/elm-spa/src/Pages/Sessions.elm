module Pages.Sessions exposing (Model, Msg, fromShared, page)

{-| `/sessions` -- where each signed-in account is signed in, with the ability to name and sign out devices. Thin
`Effect`/`Shared` wrapper around `Components.Pages.SessionsPage`, which does all the actual work. The path is
reserved (`validate_fields.rs`' `RESERVED_PATHS`, `Components.Users.Username`), so it can never be a username or a
custom tab's path.
-}

import Components.Pages.SessionsPage as SessionsPage
import Gen.Params.Sessions exposing (Params)
import Effect exposing (Effect)
import Page
import Request
import Shared
import UI
import View exposing (View)


page : Shared.Model -> Request.With Params -> Page.With Model Msg
page shared req =
    Page.advanced
        { init = init shared req
        , update = SessionsPage.update shared
        , view = view shared req
        , subscriptions = SessionsPage.subscriptions
        }


type alias Model =
    SessionsPage.Model


type alias Msg =
    SessionsPage.Msg


{-| Closes any open panel on arrival: this is where the Accounts panel's "Manage Sessions..." link goes (see
`UI.manageSessionsLink`), and the panel would otherwise stay open over the page it led to.
-}
init : Shared.Model -> Request.With Params -> ( Model, Effect Msg )
init shared req =
    let
        ( model, effect ) =
            SessionsPage.init shared req.query req.key req.url.path
    in
    ( model, Effect.batch [ effect, Effect.fromShared Shared.CloseAllPanels ] )


view : Shared.Model -> Request.With Params -> Model -> View Msg
view shared req model =
    { title = UI.pageTitle shared [ "Sessions" ]
    , body =
        UI.layout shared
            req.route
            fromShared
            [ SessionsPage.view shared model ]
    }


{-| Lets `Main` forward a `Shared.Msg` that didn't originate from this page.
-}
fromShared : Shared.Msg -> Msg
fromShared =
    SessionsPage.fromShared
