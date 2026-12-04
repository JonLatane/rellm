module Shared.MessagingPanel exposing (Model, Msg(..), hasEligibleAccount, init, isOpen, subscriptions, unreadCounts, update, view)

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
    { open = False, page = MessagesPage.hidden }


isOpen : Model -> Bool
isOpen model =
    model.open


hasEligibleAccount : AccountsPanel.Model -> Bool
hasEligibleAccount accountsPanelModel =
    -- Any signed-in account has a Tags tab (approving tags needs no messaging permission), so the button is there
    -- for everyone; the Messages tab itself still only lists accounts that may read messages.
    Messages.hasEligibleAccount accountsPanelModel || not (List.isEmpty (AccountsPanel.enabledAccounts accountsPanelModel))


{-| See `MessagesPage.unreadCounts`'s own doc -- this just unwraps `model.page` to get at it. The nav
button shows the four counts in its corners: Messages top-right, Tags bottom-right, Subscriptions bottom-left,
Fulfillment top-left (`UI.CornerBadges.view`).
-}
unreadCounts : Model -> { messages : Int, tags : Int, subscriptions : Int, fulfillment : Int }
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
            -- Nothing to fetch on opening but threads that changed while it was closed: the streams keep `model.page` current
            -- whether or not it is open.
            setOpen accountsPanelModel (not model.open) model

        CloseMessagingPanel ->
            setOpen accountsPanelModel False model

        PageMsg subMsg ->
            let
                ( newPage, cmd, maybeAccountsPanelMsg ) =
                    MessagesPage.update accountsPanelModel subMsg model.page
            in
            ( { model | page = newPage }, Cmd.map PageMsg cmd, maybeAccountsPanelMsg )


{-| Opens or closes the dropdown, telling the page whether it is on screen (`MessagesPage.ShownChanged`). -}
setOpen : AccountsPanel.Model -> Bool -> Model -> ( Model, Cmd Msg, Maybe AccountsPanel.Msg )
setOpen accountsPanelModel open model =
    let
        ( newPage, cmd, maybeAccountsPanelMsg ) =
            MessagesPage.update accountsPanelModel (MessagesPage.ShownChanged open) model.page
    in
    ( { model | open = open, page = newPage }, Cmd.map PageMsg cmd, maybeAccountsPanelMsg )


{-| FLIP animations only run while the dropdown is open -- pointless to animate a closed panel nobody's looking at.
The data needs no subscription: `Shared` pushes every stream change into `model.page`.
-}
subscriptions : Model -> Sub Msg
subscriptions model =
    if model.open then
        Sub.map PageMsg (MessagesPage.timerAndAnimationSubscriptions model.page)

    else
        Sub.none


view : SharedTime.Model -> String -> AccountsPanel.Model -> Model -> Html Msg
view time basePath accountsPanelModel model =
    div [ classes [ "messaging-panel", "nav-panel", openClosedClass model.open ] ]
        [ Html.map PageMsg (MessagesPage.view time basePath accountsPanelModel model.page) ]
