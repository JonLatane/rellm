module SessionsPageTests exposing (suite)

{-| Tests for `Components.Pages.SessionsPage`'s pure parts -- how a session is labelled and ordered -- and that
`sessions` (the route) can't be a username (`Components.Users.Username`).
-}

import Components.Pages.SessionsPage as SessionsPage exposing (Load(..), Tab(..))
import Components.Users.Username as Username
import Dict
import Expect
import Proto.Rellm exposing (RefreshTokenMetadata, defaultRefreshTokenMetadata)
import Protobuf.Types.Int64 as Int64
import Test exposing (Test, describe, test)
import Time


activeAt : Int -> Int -> RefreshTokenMetadata
activeAt id seconds =
    { defaultRefreshTokenMetadata
        | id = Int64.fromInts 0 id
        , lastActiveAt = Just { seconds = Int64.fromInts 0 seconds, nanos = 0 }
    }


loadedCard : SessionsPage.Card
loadedCard =
    SessionsPage.freshCard "token"
        |> SessionsPage.applyListReply "token" 0 (Ok [ session 1 Nothing False ])


thisDevice : RefreshTokenMetadata -> RefreshTokenMetadata
thisDevice s =
    { s | isThisDevice = True }


session : Int -> Maybe String -> Bool -> RefreshTokenMetadata
session id deviceName isThisDevice =
    { defaultRefreshTokenMetadata | id = Int64.fromInts 0 id, deviceName = deviceName, isThisDevice = isThisDevice }


idsOf : List RefreshTokenMetadata -> List Int
idsOf =
    List.map (\s -> Int64.toInts s.id |> Tuple.second)


suite : Test
suite =
    describe "Sessions page"
        [ describe "deviceLabel"
            [ test "is the device's name" <|
                \_ -> SessionsPage.deviceLabel (session 1 (Just "Kitchen laptop") False) |> Expect.equal "Kitchen laptop"
            , test "says so when there is no name" <|
                \_ -> SessionsPage.deviceLabel (session 1 Nothing False) |> Expect.equal "Unnamed device"
            , test "treats a blank name as none" <|
                \_ -> SessionsPage.deviceLabel (session 1 (Just "   ") False) |> Expect.equal "Unnamed device"
            ]
        , describe "orderedSessions"
            [ test "puts this device first and keeps the server's order for the rest" <|
                \_ ->
                    SessionsPage.orderedSessions
                        [ session 5 Nothing False, session 4 Nothing False, session 3 Nothing True, session 2 Nothing False ]
                        |> idsOf
                        |> Expect.equal [ 3, 5, 4, 2 ]
            , test "is a no-op when this device is already first" <|
                \_ ->
                    SessionsPage.orderedSessions [ session 2 Nothing True, session 1 Nothing False ]
                        |> idsOf
                        |> Expect.equal [ 2, 1 ]
            , test "copes with nothing" <|
                \_ -> SessionsPage.orderedSessions [] |> Expect.equal []
            ]
        , describe "ordering by activity"
            [ test "the most recently active come first, whatever the server's order" <|
                \_ ->
                    SessionsPage.orderedSessions [ activeAt 1 100, activeAt 2 300, activeAt 3 200 ]
                        |> idsOf
                        |> Expect.equal [ 2, 3, 1 ]
            , test "a tie is settled by id, newest first, so the order never flickers between polls" <|
                \_ ->
                    SessionsPage.orderedSessions [ activeAt 1 100, activeAt 2 100, activeAt 3 100 ]
                        |> idsOf
                        |> Expect.equal [ 3, 2, 1 ]
            , test "orderedSessions puts this device first, then the most recently active" <|
                \_ ->
                    SessionsPage.orderedSessions [ activeAt 1 500, thisDevice (activeAt 2 100), activeAt 3 900 ]
                        |> idsOf
                        |> Expect.equal [ 2, 3, 1 ]
            , test "latestActivity is the most recent of an account's sessions" <|
                \_ ->
                    SessionsPage.latestActivity [ activeAt 1 100, activeAt 2 300, activeAt 3 200 ]
                        |> Maybe.map Time.posixToMillis
                        |> Expect.equal (Just 300000)
            , test "...and nothing for an account with no sessions" <|
                \_ -> SessionsPage.latestActivity [] |> Expect.equal Nothing
            ]
        , describe "the rows of an account's sessions"
            (let
                now : Time.Posix
                now =
                    Time.millisToPosix (100 * 24 * 60 * 60 * 1000)

                daysAgo : Int -> Int -> RefreshTokenMetadata
                daysAgo id days =
                    activeAt id ((100 - days) * 24 * 60 * 60)

                rowsOf : List RefreshTokenMetadata -> List String
                rowsOf =
                    SessionsPage.sessionListRows now >> List.map SessionsPage.sessionListRowKey
             in
             [ test "this device, the button for all the others, those, and the button for the inactive ones above them" <|
                \_ ->
                    rowsOf [ daysAgo 1 60, daysAgo 2 1, thisDevice (daysAgo 3 90), daysAgo 4 45, daysAgo 5 2 ]
                        |> Expect.equal [ "3", "sign-out-elsewhere", "2", "5", "sign-out-inactive", "4", "1" ]
             , test "no button for inactive ones when there are none" <|
                \_ -> rowsOf [ thisDevice (daysAgo 1 0), daysAgo 2 1 ] |> Expect.equal [ "1", "sign-out-elsewhere", "2" ]
             , test "no button at all when this is the only device, however long ago" <|
                \_ -> rowsOf [ thisDevice (daysAgo 1 60) ] |> Expect.equal [ "1" ]
             ]
            )
        , describe "isInactive"
            (let
                day : Int
                day =
                    24 * 60 * 60

                now : Time.Posix
                now =
                    Time.millisToPosix (100 * day * 1000)
             in
             [ test "is a session last active more than 30 days ago" <|
                \_ ->
                    [ activeAt 1 (99 * day), activeAt 2 (70 * day), activeAt 3 (70 * day - 1), activeAt 4 day ]
                        |> List.filter (SessionsPage.isInactive now)
                        |> idsOf
                        |> Expect.equal [ 3, 4 ]
             , test "...never this device" <|
                \_ -> SessionsPage.isInactive now (thisDevice (activeAt 1 day)) |> Expect.equal False
             , test "...nor one whose server doesn't say when it was last active" <|
                \_ ->
                    { defaultRefreshTokenMetadata | createdAt = Just { seconds = Int64.fromInts 0 day, nanos = 0 } }
                        |> SessionsPage.isInactive now
                        |> Expect.equal False
             ]
            )
        , describe "list replies (a poll can arrive after the change it predates)"
            [ test "a reply for the current generation is applied" <|
                \_ ->
                    SessionsPage.freshCard "token"
                        |> SessionsPage.applyListReply "token" 0 (Ok [ session 1 (Just "Laptop") False ])
                        |> .load
                        |> Expect.equal (Loaded [ session 1 (Just "Laptop") False ])
            , test "one sent before a change started (an older generation) is dropped" <|
                \_ ->
                    let
                        renaming : SessionsPage.Card
                        renaming =
                            SessionsPage.freshCard "token"
                                |> SessionsPage.applyListReply "token" 0 (Ok [ session 1 (Just "New name") False ])
                                |> SessionsPage.bumpGeneration
                    in
                    renaming
                        |> SessionsPage.applyListReply "token" 0 (Ok [ session 1 (Just "Old name") False ])
                        |> .load
                        |> Expect.equal (Loaded [ session 1 (Just "New name") False ])
            , test "...and does not clear a sign-out in flight" <|
                \_ ->
                    let
                        signingOut : SessionsPage.Card
                        signingOut =
                            SessionsPage.bumpGeneration { loadedCard | signingOut = True }
                    in
                    (SessionsPage.applyListReply "token" 0 (Ok [ session 1 Nothing False, session 2 Nothing False ]) signingOut).signingOut
                        |> Expect.equal True
            , test "one sent after it is applied (and ends the sign-out)" <|
                \_ ->
                    let
                        signingOut : SessionsPage.Card
                        signingOut =
                            SessionsPage.bumpGeneration { loadedCard | signingOut = True }
                    in
                    SessionsPage.applyListReply "token" 1 (Ok [ session 1 Nothing False ]) signingOut
                        |> (\card -> ( card.signingOut, card.load ))
                        |> Expect.equal ( False, Loaded [ session 1 Nothing False ] )
            , test "the reload after a refused sign-out shows what is left, and still says what was refused" <|
                \_ ->
                    { loadedCard | signingOut = True, refused = Just "Nope" }
                        |> SessionsPage.applyListReply "token" 0 (Ok [ session 1 Nothing False ])
                        |> (\card -> ( card.signingOut, card.load, card.refused ))
                        |> Expect.equal ( False, Loaded [ session 1 Nothing False ], Just "Nope" )
            , test "one for another session of the account (another token) is dropped" <|
                \_ ->
                    loadedCard
                        |> SessionsPage.applyListReply "other token" 0 (Ok [])
                        |> .load
                        |> Expect.equal loadedCard.load
            , test "a failed reply keeps what is on screen, and says what went wrong" <|
                \_ ->
                    loadedCard
                        |> SessionsPage.applyListReply "token" 0 (Err "Couldn't reach the server.")
                        |> (\card -> ( card.load, card.error ))
                        |> Expect.equal ( loadedCard.load, Just "Couldn't reach the server." )
            , test "a failed first load is a failed load" <|
                \_ ->
                    SessionsPage.freshCard "token"
                        |> SessionsPage.applyListReply "token" 0 (Err "Nope")
                        |> .load
                        |> Expect.equal (LoadFailed "Nope")
            ]
        , describe "visibleTab"
            [ test "an admin sees the tab they picked" <|
                \_ -> SessionsPage.visibleTab True Admin |> Expect.equal Admin
            , test "someone who isn't an admin (any more) is on Personal, whatever tab was open" <|
                \_ -> SessionsPage.visibleTab False Admin |> Expect.equal Personal
            ]
        , describe "the tab and server in the URL"
            [ test "no query is the Personal tab" <|
                \_ -> SessionsPage.tabFromQuery Dict.empty |> Expect.equal Personal
            , test "tab=admin is the Admin tab" <|
                \_ -> SessionsPage.tabFromQuery (Dict.fromList [ ( "tab", "admin" ) ]) |> Expect.equal Admin
            , test "anything else is Personal, and a server alone doesn't open the Admin tab" <|
                \_ ->
                    [ SessionsPage.tabFromQuery (Dict.fromList [ ( "tab", "personal" ) ])
                    , SessionsPage.tabFromQuery (Dict.fromList [ ( "tab", "Admin" ) ])
                    , SessionsPage.tabFromQuery (Dict.fromList [ ( "server", "other.com" ) ])
                    ]
                        |> Expect.equal [ Personal, Personal, Personal ]
            , test "the plain page is /sessions: Personal has no query, whatever server was chosen" <|
                \_ ->
                    [ SessionsPage.sessionsQuery Personal Nothing, SessionsPage.sessionsQuery Personal (Just "other.com") ]
                        |> Expect.equal [ "", "" ]
            , test "the Admin tab on the default server is ?tab=admin" <|
                \_ -> SessionsPage.sessionsQuery Admin Nothing |> Expect.equal "?tab=admin"
            , test "another server is ?tab=admin&server=host" <|
                \_ -> SessionsPage.sessionsQuery Admin (Just "otherhost.com") |> Expect.equal "?tab=admin&server=otherhost.com"
            , test "a host with a port is escaped" <|
                \_ -> SessionsPage.sessionsQuery Admin (Just "localhost:8000") |> Expect.equal "?tab=admin&server=localhost%3A8000"
            ]
        , describe "adminHostToShow"
            [ test "the server asked for, when the reader is an admin there" <|
                \_ ->
                    SessionsPage.adminHostToShow { asked = Just "b.com", current = "a.com", adminOn = [ "a.com", "b.com" ] }
                        |> Expect.equal (Just "b.com")
            , test "else the host the page is served from" <|
                \_ ->
                    SessionsPage.adminHostToShow { asked = Nothing, current = "b.com", adminOn = [ "a.com", "b.com" ] }
                        |> Expect.equal (Just "b.com")
            , test "a server asked for that the reader isn't an admin on falls back to the current host" <|
                \_ ->
                    SessionsPage.adminHostToShow { asked = Just "nope.com", current = "b.com", adminOn = [ "a.com", "b.com" ] }
                        |> Expect.equal (Just "b.com")
            , test "when the current host isn't one either, the first" <|
                \_ ->
                    SessionsPage.adminHostToShow { asked = Nothing, current = "c.com", adminOn = [ "a.com", "b.com" ] }
                        |> Expect.equal (Just "a.com")
            , test "none when the reader is an admin nowhere" <|
                \_ ->
                    SessionsPage.adminHostToShow { asked = Just "a.com", current = "a.com", adminOn = [] }
                        |> Expect.equal Nothing
            ]
        , describe "keepCurrent"
            [ test "drops the cards of accounts that are gone, and of a session that has been replaced" <|
                \_ ->
                    Dict.fromList [ ( "host/1/old-token", "stale" ), ( "host/2/token", "kept" ), ( "host/3/token", "removed" ) ]
                        |> SessionsPage.keepCurrent [ "host/1/new-token", "host/2/token" ]
                        |> Dict.toList
                        |> Expect.equal [ ( "host/2/token", "kept" ) ]
            , test "keeps everything while nothing has changed" <|
                \_ ->
                    Dict.fromList [ ( "a", 1 ), ( "b", 2 ) ]
                        |> SessionsPage.keepCurrent [ "b", "a" ]
                        |> Expect.equal (Dict.fromList [ ( "a", 1 ), ( "b", 2 ) ])
            ]
        , describe "the /sessions route"
            [ test "is not available as a username" <|
                \_ -> Username.validate "sessions" |> Expect.equal (Just "That username is reserved.")
            , test "...in any case, since it is the URL segment that collides" <|
                \_ -> Username.isReserved "Sessions" |> Expect.equal True
            , test "but a longer name is fine" <|
                \_ -> Username.validate "sessions_of_jon" |> Expect.equal Nothing
            ]
        ]
