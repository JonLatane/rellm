module EventPageTests exposing (suite)

{-| An event's page: what it says, its dates, its owner's editors, and RSVPs by account and by name.
-}

import Components.Pages.EventPage as EventPage exposing (Msg(..), RsvpSettingEdit(..))
import Components.Rsvps as Rsvps
import Expect exposing (Expectation)
import Gen.Msg
import Html.Attributes as Attributes
import Proto.Rellm exposing (Event, Occasion, Post, Rsvp, defaultAnonymousAttendee, defaultGetSyncDestinationsResponse, defaultRsvp, defaultRsvps, defaultSyncDestination, defaultSyncDestinationStatus, defaultUserAttendee)
import Proto.Rellm.Moderation exposing (Moderation(..))
import Proto.Rellm.Rsvp.Attendee as Attendee
import Proto.Rellm.RsvpStatus exposing (RsvpStatus(..))
import Proto.Rellm.Visibility exposing (Visibility(..))
import Shared
import Shared.AccountsPanel.RellmAccounts as RellmAccounts
import Shared.MyMediaPanel as MyMediaPanel
import Support.App as App exposing (App)
import Support.World as World exposing (Viewer(..))
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector


suite : Test
suite =
    describe "An event's page"
        [ describe "reading it" readingTests
        , describe "its dates" dateTests
        , describe "its owner's editors" ownerTests
        , describe "RSVP settings" settingsTests
        , describe "an RSVP with an account" accountRsvpTests
        , describe "an anonymous RSVP" anonymousRsvpTests
        , describe "everyone's RSVPs" everyoneTests
        ]


{-| Ada's, with a date tomorrow, one next week and two that are over.
-}
party : Event
party =
    World.event "ev" World.ada "Block party" [ World.days 1, World.days 8, World.days -3, World.days -30 ]


send : EventPage.Msg -> App -> App
send =
    Gen.Msg.Event__PostId_ >> App.page


sendAll : List EventPage.Msg -> App -> App
sendAll messages app =
    List.foldl send app messages


opened : Viewer -> Event -> App
opened viewer event =
    App.open viewer "/event/ev-0"
        |> send (GotEvent (World.account viewer World.mainHost |> Maybe.map RellmAccounts.rellmAccountId) (Ok ( Nothing, World.eventsResponse [ event ] )))


onFirstDate : (Occasion -> Occasion) -> Event -> Event
onFirstDate change event =
    { event | occasions = List.indexedMap (\index occasion -> if index == 0 then change occasion else occasion) event.occasions }


{-| Runs a check on the event's post, which its editors' answers carry.
-}
partyPost : (Post -> Post) -> Post
partyPost change =
    change (World.post "ev" World.ada "Block party")


dateChips : Int -> App -> Expectation
dateChips expected app =
    case app of
        Ok model ->
            App.html model
                |> Query.find [ Selector.tag "main" ]
                |> Query.findAll [ Selector.tag "a", Selector.class "event-occasion-chip" ]
                |> Query.count (Expect.equal expected)

        Err problem ->
            Expect.fail problem



-- READING


readingTests : List Test
readingTests =
    [ test "anyone reads what, who, when and where" <|
        \_ ->
            opened Guest party
                |> Expect.all
                    [ App.shows [ "Block party", "ada", "Tomorrow, January 16, 8-10AM", "1 Main St, Durham" ]
                    , App.reads "The text of Block party"
                    , App.hides [ "Edit Title", "Edit Time", "Delete Event", "RSVP Settings", "Moderate" ]
                    ]
    , test "its owner can edit and delete it" <|
        \_ -> opened Ada party |> App.shows [ "Edit Title", "Edit Link", "Edit Time", "Edit Location", "Edit Visibility", "Delete Event", "Delete Occasion", "RSVP Settings" ]
    , test "an admin moderates it, and edits the date's own post" <|
        \_ -> opened Admin party |> App.shows [ "Moderate", "Edit Occasion Title", "Edit Occasion Content" ]
    , test "an event with a single date has no date to delete apart" <|
        \_ -> opened Ada (World.event "ev" World.ada "Block party" [ World.days 1 ]) |> Expect.all [ App.shows [ "Delete Event" ], App.hides [ "Delete Occasion" ] ]
    , test "one that can't be read isn't there" <|
        \_ -> App.open Guest "/event/ev-0" |> send (GotEvent Nothing (Err (World.refused "event_not_found"))) |> Expect.all [ App.hides [ "Block party" ], App.shows [ "Couldn't load Event ev-0@rellm.test." ] ]
    , test "the answer to an account that was since switched is left alone" <|
        \_ ->
            App.open Ada "/event/ev-0"
                |> send (GotEvent Nothing (Ok ( Nothing, World.eventsResponse [ party ] )))
                |> App.hides [ "Block party" ]
    , test "its calendar links" <|
        \_ ->
            opened Guest party
                |> App.clickTitled "Add to calendar"
                |> Expect.all
                    [ App.shows [ "This date (iCal)", "All dates (iCal)", "Google Calendar" ]
                    , App.sees [ Selector.attribute (Attributes.href "https://rellm.test/calendar.ics?post_id=ev-0") ]
                    , App.sees [ Selector.attribute (Attributes.href "https://rellm.test/calendar.ics?post_id=ev") ]
                    ]
    ]



-- DATES


dateTests : List Test
dateTests =
    [ test "the strip shows what is coming up, then more on request" <|
        \_ ->
            opened Guest party
                |> Expect.all
                    [ dateChips 2
                    , App.clickText "3 dates since 2 weeks ago" >> dateChips 3
                    , App.clickText "4 total dates" >> dateChips 4
                    ]
    , test "opening a date that is over shows the past dates at once" <|
        \_ ->
            App.open Guest "/event/ev-3"
                |> send (GotEvent Nothing (Ok ( Nothing, World.eventsResponse [ party ] )))
                |> dateChips 4
    , test "another date of the same event is shown without loading anything" <|
        \_ ->
            opened Guest party |> send (OccasionUrlChanged "ev-1") |> Expect.all [ App.shows [ "January 23, 8-10AM" ], App.hides [ "January 16, 8-10AM" ] ]
    , test "the strip becomes a grid and back" <|
        \_ ->
            opened Guest party
                |> App.clickTitled "Grid view"
                |> Expect.all
                    [ App.sees [ Selector.attribute (Attributes.title "List view") ]
                    , App.clickTitled "List view" >> App.sees [ Selector.attribute (Attributes.title "Grid view") ]
                    ]
    , test "the owner adds more dates, so many, so far apart" <|
        \_ ->
            opened Ada party
                |> App.clickTitled "Add More"
                |> App.clickText "3 more"
                |> Expect.all
                    [ App.shows [ "Daily", "Weekly", "Monthly", "3rd Saturdays" ]
                    , App.clickText "← Back" >> App.shows [ "Add more dates" ]
                    , send AddMoreClosed >> App.hides [ "Weekly" ]
                    , App.clickText "Weekly"
                        >> Expect.all
                            [ send (GotAddMoreResult (Err (World.refused "not today"))) >> App.shows [ "not today" ]
                            , send (GotAddMoreResult (Ok ( Nothing, World.event "ev" World.ada "Block party" [ World.days 1, World.days 8, World.days 15, World.days 22, World.days 29 ] )))
                                >> Expect.all [ dateChips 5, App.hides [ "Weekly" ] ]
                            ]
                    ]
    ]



-- OWNER


ownerTests : List Test
ownerTests =
    let
        mine : () -> App
        mine () =
            opened Ada party

        input : String -> List Selector.Selector
        input class =
            [ Selector.tag "input", Selector.class class ]

        valued : String -> String -> App -> Expectation
        valued class value =
            App.sees [ Selector.tag "input", Selector.class class, Selector.attribute (Attributes.value value) ]
    in
    [ App.editor
        { start = mine
        , edit = App.clickText "Edit Title" >> App.typeNth 0 "Street party" (input "event-post-field-edit-title")
        , editing = valued "event-post-field-edit-title" "Street party"
        , refuse = send (GotPostFieldSaveResult (Err (World.refused "not today")))
        , accept = send (GotPostFieldSaveResult (Ok ( Nothing, partyPost (\post -> { post | title = Just "Street party" }) )))
        , accepted = Expect.all [ App.shows [ "Street party", "Edit Title" ], App.hides [ "Block party" ] ]
        }
        "the title"
    , App.editor
        { start = mine
        , edit = App.clickText "Edit Link" >> App.typeNth 0 "https://party.test" (input "event-post-field-edit-link")
        , editing = valued "event-post-field-edit-link" "https://party.test"
        , refuse = send (GotPostFieldSaveResult (Err (World.refused "not today")))
        , accept = send (GotPostFieldSaveResult (Ok ( Nothing, partyPost (\post -> { post | link = Just "https://party.test" }) )))
        , accepted = App.sees [ Selector.attribute (Attributes.href "https://party.test") ]
        }
        "the link"
    , App.editor
        { start = mine
        , edit = App.clickText "Edit Visibility" >> send (VisibilityChanged "Limited")
        , editing = App.sees [ Selector.tag "option", Selector.selected True, Selector.containing [ Selector.text "Limited" ] ]
        , refuse = send (GotVisibilitySaveResult (Err (World.refused "not today")))
        , accept = send (GotVisibilitySaveResult (Ok ( Nothing, partyPost (\post -> { post | visibility = LIMITED }) )))
        , accepted = App.shows [ "· Limited" ]
        }
        "who may see it"
    , App.editor
        { start = \_ -> opened Admin party
        , edit = App.clickText "Moderate" >> send (ModerationChanged "Rejected")
        , editing = App.sees [ Selector.tag "option", Selector.selected True, Selector.containing [ Selector.text "Rejected" ] ]
        , refuse = send (GotModerationSaveResult (Err (World.refused "not today")))
        , accept = send (GotModerationSaveResult (Ok ( Nothing, partyPost (\post -> { post | moderation = REJECTED }) )))
        , accepted = App.shows [ "· Rejected" ]
        }
        "an admin's moderation"
    , App.editor
        { start = \_ -> opened Admin party
        , edit = App.clickText "Edit Occasion Title" >> App.typeNth 0 "Rain date" [ Selector.tag "input", Selector.attribute (Attributes.type_ "text") ]
        , editing = App.sees [ Selector.tag "input", Selector.attribute (Attributes.value "Rain date") ]
        , refuse = send (GotOccasionTitleSaveResult (Err (World.refused "not today")))
        , accept = send (GotOccasionTitleSaveResult (Ok ( Nothing, World.post "ev-0" World.ada "Rain date" )))
        , accepted = App.shows [ "Rain date", "Block party" ]
        }
        "a date's own title"
    , App.editor
        { start = mine
        , edit =
            App.clickText "Edit Time"
                >> App.typeNth 0 "2027-01-16T18:30" (input "event-occasion-time-edit-input")
                >> App.typeNth 1 "2027-01-16T21:00" (input "event-occasion-time-edit-input")
                >> send (OccasionTimezoneChanged "America/New_York")
        , editing = Expect.all [ valued "event-occasion-time-edit-input" "2027-01-16T18:30", valued "event-occasion-time-edit-input" "2027-01-16T21:00" ]
        , refuse = send (GotOccasionTimeSaveResult (Err (World.refused "not today")))
        , accept = send (GotOccasionTimeSaveResult (Ok ( Nothing, World.event "ev" World.ada "Block party" [ World.days 2 ] )))
        , accepted = App.shows [ "January 17, 8-10AM" ]
        }
        "a date's time"
    , App.editor
        { start = mine
        , edit = App.clickText "Edit Location" >> send (OccasionLocationChanged "The park")
        , editing = App.sees [ Selector.attribute (Attributes.value "The park") ]
        , refuse = send (GotOccasionLocationSaveResult (Err (World.refused "not today")))
        , accept = send (GotOccasionLocationSaveResult (Ok ( Nothing, onFirstDate (\occasion -> { occasion | location = occasion.location |> Maybe.map (\location -> { location | uniformlyFormattedAddress = "The park" }) }) party )))
        , accepted = Expect.all [ App.shows [ "The park" ], App.hides [ "1 Main St" ] ]
        }
        "a date's place"
    , test "the text opens in the editor panel" <|
        \_ -> mine () |> App.clickText "Edit Content" |> App.sees [ Selector.class "markdown-panel", Selector.containing [ Selector.attribute (Attributes.value "The text of Block party") ] ]
    , test "pictures come from My Media" <|
        \_ ->
            mine ()
                |> App.clickText "Edit Media"
                |> App.shared (Shared.MyMediaPanelMsg (MyMediaPanel.SaveMediaClicked [ World.mediaReference (World.media "m1" World.ada "image/png") ]))
                |> Expect.all
                    [ send (GotMediaUpdateResult (Ok ( Nothing, partyPost (\post -> { post | media = [ World.mediaReference (World.media "m1" World.ada "image/png") ] }) )))
                        >> App.sees [ Selector.tag "main", Selector.containing [ Selector.attribute (Attributes.alt "File m1") ] ]
                    ]
    , test "people are tagged in place" <|
        \_ ->
            mine ()
                |> App.clickText "Edit Tags"
                |> Expect.all
                    [ App.shows [ "Save", "Cancel" ]
                    , App.clickText "Cancel" >> App.shows [ "Edit Tags" ]
                    ]
    , test "deleting it asks first" <|
        \_ -> mine () |> App.clickText "Delete Event" |> App.sees [ Selector.text "Delete Event?" ]
    , test "deleting a date asks first" <|
        \_ -> mine () |> App.clickText "Delete Occasion" |> App.sees [ Selector.text "Delete This Date?" ]
    , test "a date that couldn't be deleted says why" <|
        \_ ->
            mine () |> App.shared (Shared.GotOccasionDeleteResult (Err (World.refused "not today"))) |> App.shows [ "Couldn't delete the date: not today" ]
    , test "where it is posted elsewhere, and where it could be" <|
        \_ ->
            opened Ada (onFirstDate (\occasion -> { occasion | syncDestinations = [ { defaultSyncDestinationStatus | syncDestinationId = "sync-1", destinationUrl = Just "https://elsewhere.test/1", syncedAt = Just (World.timestamp 0) } ] }) party)
                |> send (GotSyncDestinationsResult (Ok ( Nothing, { defaultGetSyncDestinationsResponse | destinations = [ { defaultSyncDestination | id = "sync-1" }, { defaultSyncDestination | id = "sync-2" } ] } )))
                |> send (PushSyncDestinationClicked "sync-2")
                |> Expect.all
                    [ App.sees [ Selector.attribute (Attributes.href "https://elsewhere.test/1") ]
                    , send (GotSyncDestinationPushResult "sync-2" (Err (World.refused "not today"))) >> App.shows [ "not today" ]
                    ]
    ]



-- RSVP SETTINGS


settingsTests : List Test
settingsTests =
    let
        mine : () -> App
        mine () =
            opened Ada party |> send RsvpSettingsToggled

        edited : RsvpSettingEdit -> App -> App
        edited edit =
            send (RsvpSettingEdited edit)

        fresh : RsvpSettingEdit -> App -> App
        fresh edit =
            send (GotFreshEventForRsvpEdit edit (Ok ( Nothing, World.eventsResponse [ party ] )))

        check : Int -> App -> Expectation
        check expected app =
            case app of
                Ok model ->
                    App.html model
                        |> Query.find [ Selector.class "event-rsvp-settings" ]
                        |> Query.findAll [ Selector.tag "input", Selector.checked True ]
                        |> Query.count (Expect.equal expected)

                Err problem ->
                    Expect.fail problem
    in
    [ test "switching RSVPs off folds them away" <|
        \_ ->
            mine ()
                |> Expect.all
                    [ App.lacks [ Selector.class "event-rsvp-collapsible", Selector.class "is-closed", Selector.containing [ Selector.text "Anonymously" ] ]
                    , edited (SetAllowsRsvps False) >> App.sees [ Selector.class "event-rsvp-collapsible", Selector.class "is-closed", Selector.containing [ Selector.text "Anonymously" ] ]
                    ]
    , test "anonymous RSVPs can be left out alone" <|
        \_ -> mine () |> edited (SetAllowsAnonymousRsvps False) |> Expect.all [ App.hides [ "Anonymously" ], App.shows [ "RSVP" ] ]
    , test "a refused change says so" <|
        \_ ->
            mine ()
                |> edited (SetHideLocationUntilApproved True)
                |> Expect.all
                    [ fresh (SetHideLocationUntilApproved True) >> send (GotRsvpSettingSaveResult (Err (World.refused "not today"))) >> App.shows [ "not today" ]
                    , send (GotFreshEventForRsvpEdit (SetHideLocationUntilApproved True) (Err (World.refused "not today"))) >> App.shows [ "not today" ]
                    ]
    , test "each setting shows at once" <|
        \_ ->
            mine ()
                |> Expect.all
                    [ check 1
                    , edited (SetHideLocationUntilApproved True) >> check 2
                    , edited (SetEventMaxAttendees (Just 20)) >> Expect.all [ check 2, App.sees [ Selector.attribute (Attributes.value "20") ] ]
                    , edited (SetOccasionMaxAttendees (Just 7)) >> Expect.all [ check 2, App.sees [ Selector.attribute (Attributes.value "7") ] ]
                    , edited (SetDefaultRsvpModeration PENDING) >> App.sees [ Selector.tag "option", Selector.selected True, Selector.containing [ Selector.text "Pending" ] ]
                    ]
    , test "a typed limit is saved when the field is left" <|
        \_ ->
            mine ()
                |> sendAll [ RsvpSettingEdited (SetEventMaxAttendees (Just 20)) ]
                |> App.typeNth 0 "35" [ Selector.class "event-rsvp-max-attendees" ]
                |> App.sees [ Selector.class "event-rsvp-max-attendees", Selector.attribute (Attributes.value "35") ]
    ]



-- RSVPS


rsvps : Rsvps.Msg -> App -> App
rsvps =
    RsvpsMsg "ev-0" >> send


adasRsvp : (Rsvp -> Rsvp) -> Rsvp
adasRsvp change =
    change
        { defaultRsvp
            | id = "r-ada"
            , occasionId = "ev-0"
            , attendee = Just (Attendee.UserAttendee { defaultUserAttendee | userId = World.ada.id, username = Just "ada", realName = Just "Ada Example" })
            , numberOfGuests = 1
            , status = GOING
            , moderation = APPROVED
        }


samsRsvp : (Rsvp -> Rsvp) -> Rsvp
samsRsvp change =
    change
        { defaultRsvp
            | id = "r-sam"
            , occasionId = "ev-0"
            , attendee = Just (Attendee.AnonymousAttendee { defaultAnonymousAttendee | name = "Sam", authToken = Just "token-1" })
            , numberOfGuests = 2
            , status = INTERESTED
            , moderation = PENDING
        }


monasParty : Event
monasParty =
    World.event "ev" World.mona "Mona's party" [ World.days 1 ]


accountRsvpTests : List Test
accountRsvpTests =
    let
        answering : () -> App
        answering () =
            opened Ada monasParty |> App.clickText "RSVP"

        saved : (Rsvp -> Rsvp) -> App -> App
        saved change =
            rsvps (Rsvps.GotUpsert True (Ok ( Nothing, adasRsvp change )))
    in
    [ test "someone signed out has only the anonymous way" <|
        \_ -> opened Guest monasParty |> App.clickNth 0 "RSVP" |> App.shows [ "Enter a name to RSVP anonymously." ]
    , test "a status saves at once" <|
        \_ ->
            answering ()
                |> App.clickText "Going"
                |> Expect.all
                    [ App.shows [ "Saving…" ]
                    , saved identity >> App.shows [ "✓ Saved", "1 RSVP" ]
                    , saved (\rsvp -> { rsvp | moderation = PENDING }) >> App.shows [ "🛡 Saved. Hidden from others until the event owner approves." ]
                    , saved (\rsvp -> { rsvp | moderation = REJECTED }) >> App.shows [ "⚠ Rejected by the event owner." ]
                    , rsvps (Rsvps.GotUpsert True (Err (World.refused "not today"))) >> App.shows [ "not today" ]
                    ]
    , test "guests and notes wait for Save" <|
        \_ ->
            answering ()
                |> App.clickText "Going"
                |> saved identity
                |> App.clickText "Attendees & Notes"
                |> rsvps (Rsvps.GuestsChanged "4")
                |> App.typeNth 0 "See you there" [ Selector.attribute (Attributes.placeholder "Public note (optional). Markdown is supported.") ]
                |> App.typeNth 0 "I'm late" [ Selector.attribute (Attributes.placeholder "Private note for the event owner (optional). Markdown is supported.") ]
                |> Expect.all
                    [ App.shows [ "⚠ Unsaved changes", "4 attendees" ]
                    , App.clickText "Save" >> saved (\rsvp -> { rsvp | numberOfGuests = 4, publicNote = "See you there" }) >> Expect.all [ App.hides [ "⚠ Unsaved changes" ], App.shows [ "1 RSVP | 4 attendees" ] ]
                    ]
    , test "an RSVP is deleted after a second look" <|
        \_ ->
            answering ()
                |> App.clickText "Going"
                |> saved identity
                |> App.clickText "Delete"
                |> Expect.all
                    [ App.shows [ "Really delete this RSVP?" ]
                    , App.clickText "Cancel" >> App.hides [ "Really delete this RSVP?" ]
                    , rsvps Rsvps.DeleteConfirmed
                        >> Expect.all
                            [ rsvps (Rsvps.GotDelete (adasRsvp identity) (Ok ( Nothing, {} ))) >> App.hides [ "1 RSVP" ]
                            , rsvps (Rsvps.GotDelete (adasRsvp identity) (Err (World.refused "not today"))) >> App.shows [ "not today" ]
                            ]
                    ]
    ]


anonymousRsvpTests : List Test
anonymousRsvpTests =
    let
        answering : () -> App
        answering () =
            opened Guest monasParty |> App.clickText "Anonymously"

        named : () -> App
        named () =
            answering () |> App.typeNth 0 "Sam" [ Selector.class "rsvp-name-input" ]
    in
    [ test "needs a name, and says how it is kept" <|
        \_ -> answering () |> App.shows [ "Enter a name to RSVP anonymously.", "You will be assigned a private RSVP link." ]
    , test "gets a private link to change it by" <|
        \_ ->
            named ()
                |> App.clickText "Interested"
                |> Expect.all
                    [ App.shows [ "Saving…" ]
                    , rsvps (Rsvps.GotUpsert True (Ok ( Nothing, samsRsvp identity )))
                        >> Expect.all
                            [ App.shows [ "this private RSVP link", "Hidden from others until the event owner approves." ]
                            , App.sees [ Selector.attribute (Attributes.href "/event/ev-0?anonymousAuthToken=token-1") ]
                            ]
                    ]
    , test "a link whose token is unknown says so" <|
        \_ ->
            App.open Guest "/event/ev-0?anonymousAuthToken=lost"
                |> send (GotEvent Nothing (Ok ( Nothing, World.eventsResponse [ monasParty ] )))
                |> App.shows [ "Your anonymous RSVP token was not found." ]
    , test "a new one is started only after a warning" <|
        \_ ->
            named ()
                |> App.clickText "Interested"
                |> rsvps (Rsvps.GotUpsert True (Ok ( Nothing, samsRsvp identity )))
                |> App.clickText "New RSVP"
                |> Expect.all
                    [ App.sees [ Selector.class "modal", Selector.containing [ Selector.text "RSVP" ] ]
                    , App.shared Shared.ConfirmDelete >> App.shared (Shared.NewAnonymousRsvpConfirmed "ev-0" World.mainHost) >> App.hides [ "this private RSVP link" ]
                    ]
    ]


everyoneTests : List Test
everyoneTests =
    let
        answered : Event -> Event
        answered =
            onFirstDate
                (\occasion ->
                    { occasion
                        | rsvps =
                            Just
                                { defaultRsvps
                                    | rsvps =
                                    [ adasRsvp (\rsvp -> { rsvp | publicNote = "Bringing cake", privateNote = "No nuts" })
                                    , samsRsvp identity
                                    , samsRsvp (\rsvp -> { rsvp | id = "r-kim", moderation = REJECTED, attendee = Just (Attendee.AnonymousAttendee { defaultAnonymousAttendee | name = "Kim" }) })
                                    ]
                                    , goingCount = 1
                                    , goingAttendees = 1
                                    , pendingCount = 1
                                    , pendingAttendees = 2
                                }
                    }
                )
    in
    [ test "are listed on request, by how they stand" <|
        \_ ->
            opened Ada (answered party)
                |> rsvps Rsvps.ToggleCards
                |> Expect.all [ App.shows [ "Going", "Interested", "Your RSVP", "Private Note", "Sam", "Pending RSVPs", "Kim", "Rejected RSVPs" ], App.reads "Bringing cake", App.reads "No nuts" ]
    , test "the owner decides about one" <|
        \_ ->
            opened Ada (answered party)
                |> rsvps Rsvps.ToggleCards
                |> rsvps (Rsvps.ModerationChanged (samsRsvp identity) "approved")
                |> rsvps (Rsvps.GotUpsert False (Ok ( Nothing, samsRsvp (\rsvp -> { rsvp | moderation = APPROVED }) )))
                |> Expect.all [ App.hides [ "Pending RSVPs" ], App.shows [ "Others' RSVPs" ] ]
    ]
