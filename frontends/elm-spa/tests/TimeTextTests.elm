module TimeTextTests exposing (suite)

{-| How dates and times are written, on both kinds of clock.
-}

import Expect
import Shared.Time as SharedTime
import Test exposing (Test, describe, test)
import Time


suite : Test
suite =
    describe "Dates and times in words"
        [ describe "from one time to another" (List.map (range twelve SharedTime.formatRange) ranges)
        , describe "on a 24-hour clock" (List.map (range twentyFour SharedTime.formatRange) ranges24)
        , describe "only the dates" (List.map (range twelve SharedTime.formatDateRange) dateRanges)
        , describe "every month by its name"
            (List.indexedMap
                (\index name ->
                    test name <|
                        \_ -> at ("2026-" ++ String.padLeft 2 '0' (String.fromInt (index + 1)) ++ "-03T18:30") |> SharedTime.formatMoment twelve |> Expect.equal (name ++ " 3, 6:30PM")
                )
                [ "January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December" ]
            )
        ]


{-| June 10, 2026, just before noon.
-}
twelve : SharedTime.Model
twelve =
    { now = at "2026-06-10T11:58", browserTimeZone = { zone = Time.utc, name = "UTC", abbreviation = "UTC", uses24Hour = False } }


twentyFour : SharedTime.Model
twentyFour =
    { twelve | browserTimeZone = { zone = Time.utc, name = "UTC", abbreviation = "UTC", uses24Hour = True } }


at : String -> Time.Posix
at written =
    SharedTime.posixFromDateTimeLocalInput Time.utc written |> Maybe.withDefault (Time.millisToPosix 0)


range : SharedTime.Model -> (SharedTime.Model -> Time.Posix -> Time.Posix -> String) -> ( String, String, String ) -> Test
range time format ( start, end, expected ) =
    test expected <| \_ -> format time (at start) (at end) |> Expect.equal expected


ranges : List ( String, String, String )
ranges =
    [ ( "2026-08-01T18:00", "2026-08-01T19:00", "August 1, 6-7PM" )
    , ( "2026-08-01T11:30", "2026-08-01T14:00", "August 1, 11:30AM-2PM" )
    , ( "2026-08-01T00:00", "2026-08-01T12:00", "August 1, 12AM-12PM" )
    , ( "2026-06-10T18:00", "2026-06-10T19:00", "Today, June 10, 6-7PM" )
    , ( "2026-08-01T18:00", "2026-08-02T01:00", "August 1, 6PM - August 2, 1AM" )

    -- Only one of two neighboring days is named.
    , ( "2026-06-10T22:00", "2026-06-11T02:00", "Today, June 10, 10PM - June 11, 2AM" )
    , ( "2026-06-09T22:00", "2026-06-10T02:00", "June 9, 10PM - Today, June 10, 2AM" )
    , ( "2026-06-09T22:00", "2026-06-11T02:00", "Yesterday, June 9, 10PM - Tomorrow, June 11, 2AM" )
    , ( "2026-12-31T22:00", "2027-01-01T02:00", "December 31, 10PM - January 1, 2027, 2AM" )
    ]


ranges24 : List ( String, String, String )
ranges24 =
    [ ( "2026-08-01T18:00", "2026-08-01T19:30", "August 1, 18:00-19:30" )
    , ( "2026-08-01T18:00", "2026-08-02T01:05", "August 1, 18:00 - August 2, 01:05" )
    ]


dateRanges : List ( String, String, String )
dateRanges =
    [ ( "2026-08-01T18:00", "2026-08-01T19:30", "August 1" )
    , ( "2025-08-01T18:00", "2025-08-02T19:30", "August 1, 2025 - August 2, 2025" )
    , ( "2026-06-10T00:00", "2026-06-12T00:00", "Today, June 10 - June 12" )
    ]
