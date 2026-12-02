module SessionsPageTests exposing (suite)

{-| Tests for `Components.Pages.SessionsPage`'s pure parts -- how a session is labelled and ordered -- and that
`sessions` (the route) can't be a username (`Components.Users.Username`).
-}

import Components.Pages.SessionsPage as SessionsPage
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
            [ test "sessionsByActivity puts the most recently active first, whatever the server's order" <|
                \_ ->
                    SessionsPage.sessionsByActivity [ activeAt 1 100, activeAt 2 300, activeAt 3 200 ]
                        |> idsOf
                        |> Expect.equal [ 2, 3, 1 ]
            , test "a tie is settled by id, newest first, so the order never flickers between polls" <|
                \_ ->
                    SessionsPage.sessionsByActivity [ activeAt 1 100, activeAt 2 100, activeAt 3 100 ]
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
