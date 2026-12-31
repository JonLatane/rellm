module Pages.Auth.App.EncryptedAccountAuthTokens_ exposing (Model, Msg, page)

{-| `/auth/app/:encryptedAccountAuthTokens` -- where `Pages.Auth.To.Key_` sends the answer to a sign-in a *native app* started
(`/auth/to/...?app=1`; see its doc and the "Federated Authentication" section of `rellm.proto`). The apps claim this path as a
universal link / app link, so on a phone with the app installed tapping the link never loads this page: it opens the app, which
redeems the one-time code in the payload with the secret it kept, and signs in.

This page is what shows when it did load -- the app isn't installed (or isn't up to date), the link was opened on another device or in a
browser that doesn't hand links to apps. It deliberately never reads the payload (only the app that started the sign-in holds the
secret, and the web app's own sign-in comes back through `/auth/from`), and says what to do instead.

-}

import Effect exposing (Effect)
import Gen.Params.Auth.App.EncryptedAccountAuthTokens_ exposing (Params)
import Html exposing (Html, a, div, h2, p, text)
import Html.Attributes exposing (class, href)
import Page
import Request
import Shared
import UI
import View exposing (View)


page : Shared.Model -> Request.With Params -> Page.With Model Msg
page shared req =
    Page.advanced
        { init = ( (), Effect.none )
        , update = update
        , view = view shared req
        , subscriptions = \_ -> Sub.none
        }


type alias Model =
    ()


type Msg
    = SharedMsg Shared.Msg


update : Msg -> Model -> ( Model, Effect Msg )
update msg model =
    case msg of
        SharedMsg subMsg ->
            ( model, Effect.fromShared subMsg )


view : Shared.Model -> Request.With Params -> Model -> View Msg
view shared req _ =
    { title = UI.pageTitle shared [ "Sign in" ]
    , body = UI.layout shared req.route SharedMsg [ notInstalledView ]
    }


notInstalledView : Html Msg
notInstalledView =
    div [ class "auth-to-page" ]
        [ h2 [] [ text "This sign-in is for an app" ]
        , p []
            [ text "It was started in the mobile or desktop app, which finishes it when you open this link from the page that sent you here, on the device that has the app installed. The link didn't open it, so the app may not be installed or up to date on this device, or this browser doesn't open links in apps." ]
        , p []
            [ text "Go back to that page and tap the button again, or sign in from the app with another method. To use the web app instead, "
            , a [ href "/" ] [ text "continue here" ]
            , text " and sign in as usual."
            ]
        ]
