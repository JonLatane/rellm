module DeleteConfirmationTests exposing (suite)

{-| The dialog every deletion goes through: what it asks, what it does, and what it says when the server refuses.
-}

import Components.SignOut as SignOut
import Expect
import Grpc
import Proto.Google.Protobuf
import Proto.Rellm exposing (ContactMethod, Event, Occasion, Post, SyncSource, defaultContactMethod, defaultSyncSource)
import Proto.Rellm.SyncSource.Configuration as Configuration
import Protobuf.Types.Int64 as Int64
import Shared exposing (DeleteConfirmation(..), Msg(..))
import Shared.AccountsPanel as AccountsPanel
import Shared.AccountsPanel.RellmAccounts exposing (RellmAccount, rellmAccountId)
import Support.App as App exposing (App)
import Support.World as World exposing (Viewer(..))
import Test exposing (Test, describe, test)
import Test.Html.Selector as Selector


suite : Test
suite =
    describe "The confirmation dialog"
        [ describe "asks" questionTests
        , describe "says when a deletion failed" failureTests
        , describe "takes away what was deleted" resultTests
        ]


dialog : App.Area
dialog =
    App.within [ Selector.class "confirm-delete-modal" ]


closed : App -> Expect.Expectation
closed =
    dialog.sees [ Selector.class "is-closed" ]


asked : DeleteConfirmation -> App
asked confirmation =
    App.open Ada "/about" |> App.shared (RequestDelete confirmation)


ada : RellmAccount
ada =
    World.accountOf World.ada World.mainHost


hello : Post
hello =
    World.post "p1" World.ada "Hello"


picnic : List Int -> Event
picnic =
    World.event "ev" World.ada "Picnic"


date : Occasion
date =
    World.occasion "ev" "ev-0" (World.hours 20)


phone : Bool -> ContactMethod
phone verified =
    { defaultContactMethod
        | value = Just "tel:+15555550100"
        , verifiedAt =
            if verified then
                Just (World.timestamp 0)

            else
                Nothing
    }


email : ContactMethod
email =
    { defaultContactMethod | value = Just "mailto:ada@rellm.test", verifiedAt = Just (World.timestamp 0) }


source : (SyncSource -> SyncSource) -> SyncSource
source configure =
    configure { defaultSyncSource | id = "s1", eventCount = Int64.fromInts 0 2, occasionCount = Int64.fromInts 0 5 }


questionTests : List Test
questionTests =
    [ ( "an account is signed out of", ConfirmAccountDelete ada, [ "ada@rellm.test", "Sign Out" ] )
    , ( "a session is", ConfirmSessionSignOut { cardKey = "x", account = "ada@rellm.test", sessions = SignOut.EverywhereElse }, [ "Sign Out Everywhere Else?" ] )
    , ( "a Bluesky account is taken off this device", ConfirmBlueskyDisconnect "ada.sky.test", [ "@ada.sky.test", "Disconnect" ] )
    , ( "a media item goes", ConfirmMediaDelete (World.media "m1" World.ada "image/png"), [ "Delete File m1? This can't be undone." ] )
    , ( "unsaved text is thrown away", ConfirmMarkdownEditingDataLost, [ "Discard your unsaved changes? This can't be undone.", "Delete Changes" ] )
    , ( "a source goes with what it brought", ConfirmSyncSourceDelete (source (\plain -> { plain | configuration = Just (Configuration.IcsSubscriptionUrl "https://a.test/c.ics") })) True World.mainHost, [ "Stop syncing from https://a.test/c.ics, deleting the" ] )
    , ( "a source goes and leaves what it brought", ConfirmSyncSourceDelete (source (\plain -> { plain | configuration = Just (Configuration.RssSubscriptionUrl "https://a.test/rss") })) False World.mainHost, [ "Stop syncing from https://a.test/rss? This will leave the" ] )
    , ( "a calendar plugin's source goes", ConfirmSyncSourceDelete (source (\plain -> { plain | configuration = Just (Configuration.StellarwpIcsSubscriptionUrl "https://a.test/wp") })) False World.mainHost, [ "https://a.test/wp" ] )
    , ( "an Atom source goes", ConfirmSyncSourceDelete (source (\plain -> { plain | configuration = Just (Configuration.AtomSubscriptionUrl "https://a.test/atom") })) False World.mainHost, [ "https://a.test/atom" ] )
    , ( "a source without an address goes", ConfirmSyncSourceDelete (source identity) False World.mainHost, [ "Stop syncing from this source?" ] )
    , ( "every link preview goes", ConfirmDeleteLinkPreviewImages World.mainHost, [ "Delete Link Preview Images?" ] )
    , ( "a post goes", ConfirmPostDelete hello World.mainHost, [ "Delete \"Hello\"? This can't be undone." ] )
    , ( "a post on another network goes", ConfirmFederatedPostDelete hello "bluesky:", [ "This deletes it from the service it was posted on" ] )
    , ( "an event goes", ConfirmEventDelete (picnic [ 1 ]) World.mainHost, [ "Delete \"Picnic\"? This can't be undone." ] )
    , ( "an event goes with all its dates", ConfirmEventDelete (picnic [ 1, 2, 3 ]) World.mainHost, [ "Delete \"Picnic\" and all 3 of its dates?" ] )
    , ( "one date of an event goes", ConfirmOccasionDelete date (picnic [ 1, 2 ]) World.mainHost, [ "Delete This Date?", "from \"Picnic\"?" ] )
    , ( "an RSVP is started over", ConfirmNewAnonymousRsvp "ev-0" World.mainHost, [ "Make sure you've saved your private RSVP link first.", "New RSVP" ] )
    , ( "a person's account goes", ConfirmUserDelete World.mona World.mainHost, [ "Delete User?" ] )
    , ( "a date's copy elsewhere is left alone", ConfirmOccasionSyncDestinationDelete date "d1" "Ada's Page" World.mainHost, [ "Stop syncing this event to Ada's Page? This won't delete the post already made there." ] )
    , ( "a post's copy elsewhere is left alone", ConfirmPostSyncDestinationDelete hello "d1" "Ada's Page" World.mainHost, [ "Stop syncing this post to Ada's Page?" ] )
    , ( "a phone number goes", ConfirmPhoneDelete (phone False) World.mainHost, [ "Delete your phone number (+15555550100)?" ] )
    , ( "a verified phone number goes", ConfirmPhoneDelete (phone True) World.mainHost, [ "you'll need to verify it again" ] )
    , ( "an email address goes", ConfirmEmailDelete email World.mainHost, [ "Delete your email address (ada@rellm.test)?", "you'll need to verify it again" ] )
    ]
        |> List.map
            (\( name, confirmation, texts ) ->
                test ("before " ++ name) <|
                    \_ ->
                        asked confirmation
                            |> Expect.all
                                [ dialog.shows texts
                                , dialog.clickText "Cancel" >> closed
                                , App.shared ConfirmDelete >> closed
                                ]
            )


failureTests : List Test
failureTests =
    let
        refusal : Result Grpc.Error a
        refusal =
            Err (World.refused "not today")
    in
    (([ ( "a post", ConfirmPostDelete hello World.mainHost, GotPostDeleteResult refusal )
      , ( "an event", ConfirmEventDelete (picnic [ 1 ]) World.mainHost, GotEventDeleteResult refusal )
      , ( "a sync source", ConfirmSyncSourceDelete (source identity) True World.mainHost, GotSyncSourceDeleteResult refusal )
      , ( "an event's sync", ConfirmOccasionSyncDestinationDelete date "d1" "Page" World.mainHost, GotOccasionSyncDestinationDeleteResult World.mainHost refusal )
      , ( "a post's sync", ConfirmPostSyncDestinationDelete hello "d1" "Page" World.mainHost, GotPostSyncDestinationDeleteResult World.mainHost refusal )
      , ( "a phone number", ConfirmPhoneDelete (phone False) World.mainHost, GotPhoneDeleteResult World.mainHost refusal )
      , ( "an email address", ConfirmEmailDelete email World.mainHost, GotEmailDeleteResult World.mainHost refusal )
      , ( "an account", ConfirmUserDelete World.ada World.mainHost, GotUserDeleteResult World.ada World.mainHost refusal )
      ]
        |> List.map
            (\( name, confirmation, result ) ->
                test name <|
                    \_ -> asked confirmation |> App.shared ConfirmDelete |> App.shared result |> Expect.all [ dialog.shows [ "Couldn't Delete", "not today." ], dialog.hides [ "Cancel" ], dialog.clickText "OK" >> closed ]
            )
     )
        ++ [ test "an account with purchases isn't worth trying again" <|
                \_ ->
                    asked (ConfirmUserDelete World.ada World.mainHost)
                        |> App.shared (GotUserDeleteResult World.ada World.mainHost (Err (World.refused "account_has_purchases")))
                        |> dialog.hides [ "please try again" ]
           ]
    )


resultTests : List Test
resultTests =
    let
        faded : App -> App
        faded =
            App.shared (AccountsPanelMsg (AccountsPanel.FinishRemoveAccount (rellmAccountId ada)))

        accounts : App -> Result String (List String)
        accounts =
            App.state >> Result.map (.accounts >> .accounts >> List.map (\account -> account.username ++ "@" ++ account.server))
    in
    [ test "an account that is signed out of" <|
        \_ -> asked (ConfirmAccountDelete ada) |> dialog.clickText "Sign Out" |> faded |> accounts |> Expect.equal (Ok [ "ada@oak.test" ])
    , test "a deleted person's account" <|
        \_ ->
            asked (ConfirmUserDelete World.ada World.mainHost)
                |> App.shared (GotUserDeleteResult World.ada World.mainHost (Ok ( Nothing, Proto.Google.Protobuf.defaultEmpty )))
                |> faded
                |> accounts
                |> Expect.equal (Ok [ "ada@oak.test" ])
    , test "a server" <|
        \_ ->
            App.open Guest "/about"
                |> App.shared (RequestDelete (ConfirmServerDelete ({ frontendHost = World.otherHost, enabled = True, connected = Nothing, sortOrder = 1 })))
                |> Expect.all
                    [ dialog.shows [ "Remove oak.test from your server list?" ]
                    , dialog.clickText "Delete"
                        >> App.shared (AccountsPanelMsg (AccountsPanel.FinishRemoveServer World.otherHost))
                        >> App.state
                        >> Result.map (.accounts >> .servers >> List.map .frontendHost)
                        >> Expect.equal (Ok [ World.mainHost ])
                    ]
    ]
