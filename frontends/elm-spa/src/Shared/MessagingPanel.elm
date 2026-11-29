module Shared.MessagingPanel exposing (Model, Msg(..), hasEligibleAccount, init, isOpen, refreshing, subscriptions, unreadCounts, update, view)

{-| The Messages nav panel -- toggled open/closed from a nav icon (mirrors
`Shared.StarredPanel`'s own toggle shape), embedding
`Components.Pages.MessagesPage` in single-pane form (`PageContext = Nothing`,
see that module's doc): groups are still expandable inline, but a
group/message click navigates to the real `/messages` page instead of
changing anything in place here.

Only shown at all (see `hasEligibleAccount`, `UI.elm`'s own nav icon gate)
when an account is signed in: its Messages tab lists the accounts that actually have `READ_PERSONAL_MESSAGES`/
`READ_ALL_SYSTEM_MESSAGES` (or `ADMIN`), but every account gets the Tags tab.

-}

import Components.Messages as Messages
import Components.Pages.MessagesPage as MessagesPage
import Html exposing (Html, div)
import Shared.AccountsPanel as AccountsPanel
import Shared.Time as SharedTime
import UI.Classes exposing (classes, openClosedClass)


type alias Model =
    { open : Bool
    , page : MessagesPage.Model
    }


type Msg
    = ToggleOpen
    | CloseMessagingPanel
    | PageMsg MessagesPage.Msg


init : Model
init =
    { open = False, page = MessagesPage.empty }


isOpen : Model -> Bool
isOpen model =
    model.open


{-| Which of the nav button's three counts is being (re)fetched -- each corner badge's spinner
(`UI.CornerBadges.view`). See `MessagesPage.refreshing`.
-}
refreshing : Model -> { messages : Bool, subscriptions : Bool, fulfillment : Bool }
refreshing model =
    MessagesPage.refreshing model.page


hasEligibleAccount : AccountsPanel.Model -> Bool
hasEligibleAccount accountsPanelModel =
    -- Any signed-in account has a Tags tab (approving tags needs no messaging permission), so the button is there
    -- for everyone; the Messages tab itself still only lists accounts that may read messages.
    Messages.hasEligibleAccount accountsPanelModel || not (List.isEmpty (AccountsPanel.enabledAccounts accountsPanelModel))


{-| See `MessagesPage.unreadCounts`'s own doc -- this just unwraps `model.page` to get at it. The nav
button shows the three counts in its corners: Messages top-right, Subscriptions bottom-right,
Fulfillment bottom-left (`UI.CornerBadges.view`).
-}
unreadCounts : Model -> { messages : Int, subscriptions : Int, fulfillment : Int }
unreadCounts model =
    MessagesPage.unreadCounts model.page


{-| See `Shared.StarredPanel.update`'s own doc for why this returns a
`Maybe AccountsPanel.Msg` to forward rather than dispatching it directly --
this can't import `Shared` (that's what would let it).
-}
update : AccountsPanel.Model -> Msg -> Model -> ( Model, Cmd Msg, Maybe AccountsPanel.Msg )
update accountsPanelModel msg model =
    case msg of
        ToggleOpen ->
            if model.open then
                ( { model | open = False }, Cmd.none, Nothing )

            else
                let
                    ( newPage, cmd, maybeAccountsPanelMsg ) =
                        MessagesPage.update accountsPanelModel MessagesPage.Poll model.page
                in
                ( { model | open = True, page = newPage }, Cmd.map PageMsg cmd, maybeAccountsPanelMsg )

        CloseMessagingPanel ->
            ( { model | open = False }, Cmd.none, Nothing )

        PageMsg subMsg ->
            let
                ( newPage, cmd, maybeAccountsPanelMsg ) =
                    MessagesPage.update accountsPanelModel subMsg model.page
            in
            ( { model | page = newPage }, Cmd.map PageMsg cmd, maybeAccountsPanelMsg )


{-| `MessagesPage.pushSubscription` on its own is _not_ gated behind `model.open` -- a push
notification needs to be able to refresh this panel's own data (see `MessagesPage.PushNotificationReceived`)
whether or not its dropdown happens to be open at the moment it arrives, so it doesn't show stale
data for however long it stayed closed after. `timerAndAnimationSubscriptions` (the 30s poll timer,
FLIP animations) stays gated behind `open` as before -- pointless to keep polling/animating a
closed panel nobody's looking at.
-}
subscriptions : Model -> Sub Msg
subscriptions model =
    Sub.batch
        [ Sub.map PageMsg MessagesPage.pushSubscription
        , if model.open then
            Sub.map PageMsg (MessagesPage.timerAndAnimationSubscriptions model.page)

          else
            Sub.none
        ]


view : SharedTime.Model -> String -> AccountsPanel.Model -> Model -> Html Msg
view time basePath accountsPanelModel model =
    div [ classes [ "messaging-panel", "nav-panel", openClosedClass model.open ] ]
        [ Html.map PageMsg (MessagesPage.view time basePath accountsPanelModel model.page) ]
