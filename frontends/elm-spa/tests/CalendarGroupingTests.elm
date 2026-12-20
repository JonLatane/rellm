module CalendarGroupingTests exposing (suite)

import Components.Pages.EventsPage.CalendarGrouping as Grouping exposing (Span(..))
import Expect
import Test exposing (Test, describe, test)
import Time


{-| 2026-06-10T00:00:00Z.
-}
tenthOfJune : Int
tenthOfJune =
    1781049600000


at : Int -> Int -> Int
at hour minute =
    tenthOfJune + (hour * 60 + minute) * 60000


item : String -> Int -> Int -> Grouping.Item
item key start end =
    { key = key, source = "a.example", startMs = start, endMs = end }


stacksOf : Time.Zone -> Span -> List Grouping.Item -> List Grouping.Stack
stacksOf zone span items =
    (Grouping.layout zone span items).stacks


stackKeys : List Grouping.Stack -> List (List String)
stackKeys =
    List.map .keys


suite : Test
suite =
    describe "Components.Pages.EventsPage.CalendarGrouping"
        [ test "many events at the same time become one stack, in key order, as long as what it holds" <|
            \_ ->
                let
                    events : List Grouping.Item
                    events =
                        List.range 0 39 |> List.map (\i -> item ("e" ++ String.padLeft 2 '0' (String.fromInt i)) (at 9 0) (at 10 0))
                in
                case stacksOf Time.utc Week events of
                    [ stack ] ->
                        Expect.all
                            [ \s -> Expect.equal (List.length s.keys) 40
                            , \s -> Expect.equal (List.head s.keys) (Just "e00")
                            , \s -> Expect.equal s.id "stack:e00@20260610"
                            , \s -> Expect.equal s.startMs (at 9 0)
                            , \s -> Expect.equal s.endMs (at 10 0)
                            ]
                            stack

                    other ->
                        Expect.fail ("expected one stack, got " ++ String.fromInt (List.length other))
        , test "a stack that crosses a clock change ends at the instant the wall clock says, not an hour off" <|
            \_ ->
                let
                    -- New York on 2026-03-08: at 2:00 EST (07:00Z) the clocks jump to 3:00 EDT.
                    newYork : Time.Zone
                    newYork =
                        Time.customZone -300 [ { start = 29549220, offset = -240 } ]

                    -- 1:55 EST to 3:30 EDT is 95 minutes on the wall clock but only 35 minutes of real time.
                    start : Int
                    start =
                        1772949600000 + 55 * 60000

                    end : Int
                    end =
                        start + 35 * 60000
                in
                stacksOf newYork Week [ item "a" start end, item "b" start end ]
                    |> List.map (\s -> ( s.startMs, s.endMs ))
                    |> Expect.equal [ ( start, end ) ]
        , test "events that only overlap and fit the lanes are not grouped" <|
            \_ ->
                -- Half an hour apart is not "at the same time", and these three fit in the day view's four lanes.
                stacksOf Time.utc Day
                    [ item "a" (at 9 0) (at 11 0), item "b" (at 9 30) (at 11 30), item "c" (at 10 0) (at 12 0) ]
                    |> Expect.equal []
        , test "two events at the same time are a stack even when their ends differ by half an hour" <|
            \_ ->
                stacksOf Time.utc Day [ item "short" (at 19 0) (at 20 0), item "long" (at 19 0) (at 20 30) ]
                    |> List.map (\s -> ( s.keys, s.startMs, s.endMs ))
                    |> Expect.equal [ ( [ "long", "short" ], at 19 0, at 20 30 ) ]
        , test "the tolerance is half an hour on the end and ten minutes on the start" <|
            \_ ->
                Expect.equal
                    [ stacksOf Time.utc Day [ item "a" (at 19 0) (at 20 0), item "b" (at 19 0) (at 20 31) ] |> stackKeys
                    , stacksOf Time.utc Day [ item "a" (at 19 0) (at 20 0), item "b" (at 19 10) (at 20 0) ] |> stackKeys
                    , stacksOf Time.utc Day [ item "a" (at 19 0) (at 20 0), item "b" (at 19 11) (at 20 0) ] |> stackKeys
                    ]
                    [ [], [ [ "a", "b" ] ], [] ]
        , test "events at different times are not pulled into a group" <|
            \_ ->
                stacksOf Time.utc Day
                    [ item "early" (at 9 0) (at 10 0), item "a" (at 19 0) (at 20 0), item "b" (at 19 5) (at 20 10) ]
                    |> stackKeys
                    |> Expect.equal [ [ "a", "b" ] ]
        , test "a quiet part of the day keeps its blocks while the crowd is grouped" <|
            \_ ->
                let
                    crowd : List Grouping.Item
                    crowd =
                        List.range 0 9 |> List.map (\i -> item ("c" ++ String.fromInt i) (at 9 0) (at 9 45))
                in
                stacksOf Time.utc Week (item "lunch" (at 12 0) (at 13 0) :: crowd)
                    |> List.map (\s -> List.length s.keys)
                    |> Expect.equal [ 10 ]
        , test "eighteen long events ten minutes apart are grouped by slot until the lanes fit, and nothing is lost" <|
            \_ ->
                let
                    events : List Grouping.Item
                    events =
                        List.range 0 17
                            |> List.map (\i -> item ("e" ++ String.padLeft 2 '0' (String.fromInt i)) (at 9 (i * 10)) (at 12 (i * 10)))

                    inStacks : List String
                    inStacks =
                        stacksOf Time.utc Week events |> List.concatMap .keys
                in
                Expect.all
                    [ \_ -> Expect.atMost (Grouping.maxLanes Week) (Grouping.widestAfterGrouping Time.utc Week events)
                    , \_ -> Expect.equal (List.sort inStacks) (List.sort (List.foldl (\k acc -> if List.member k acc then acc else k :: acc) [] inStacks))
                    , \_ -> Expect.atLeast 2 (List.length inStacks)
                    ]
                    ()
        , test "long events starting in different half hours of one morning merge into coarser groups until the lanes fit" <|
            \_ ->
                let
                    events : List Grouping.Item
                    events =
                        List.range 0 7 |> List.map (\i -> item ("e" ++ String.fromInt i) (at 9 (i * 30)) (at 19 (i * 30)))
                in
                Expect.all
                    [ \_ -> Expect.atMost (Grouping.maxLanes Week) (Grouping.widestAfterGrouping Time.utc Week events)
                    , \_ -> Expect.equal (List.concatMap .keys (stacksOf Time.utc Week events) |> List.sort) (List.map .key events |> List.sort)
                    ]
                    ()
        , test "events that run past midnight are grouped on each day they are on, clipped to the day" <|
            \_ ->
                let
                    -- 7 PM to 7 PM the next day, many times over.
                    events : List Grouping.Item
                    events =
                        List.range 0 11 |> List.map (\i -> item ("n" ++ String.padLeft 2 '0' (String.fromInt i)) (at 19 0) (at 43 0))

                    layout : Grouping.Stacked
                    layout =
                        Grouping.layout Time.utc Week events
                in
                Expect.all
                    [ \l -> Expect.equal (List.map (\s -> ( List.length s.keys, s.startMs, s.endMs )) l.stacks) [ ( 12, at 19 0, at 24 0 ), ( 12, at 24 0, at 43 0 ) ]
                    , \l -> Expect.equal (List.map .id l.stacks) [ "stack:n00@20260610", "stack:n00@20260611" ]
                    , \l -> Expect.equal l.segments []
                    ]
                    layout
        , test "a stack on one day and a lone block on the next leaves the lone part as a segment" <|
            \_ ->
                let
                    -- All start at 7 PM and end by 11 PM the next day; on the 11th `z` ends well after the others.
                    events : List Grouping.Item
                    events =
                        [ item "a" (at 19 0) (at 43 0), item "b" (at 19 0) (at 43 0), item "c" (at 19 0) (at 43 0), item "z" (at 19 0) (at 47 0) ]
                in
                Grouping.layout Time.utc Week events
                    |> Expect.all
                        [ \l -> Expect.equal (List.map .keys l.stacks) [ [ "a", "b", "c", "z" ], [ "a", "b", "c" ] ]
                        , \l -> Expect.equal (List.map (\g -> ( g.key, g.startMs, g.endMs )) l.segments) [ ( "z", at 24 0, at 47 0 ) ]
                        ]
        , test "an event in no stack is not mentioned" <|
            \_ ->
                Grouping.layout Time.utc Week [ item "a" (at 19 0) (at 43 0), item "b" (at 9 0) (at 10 0) ]
                    |> Expect.equal { stacks = [], segments = [] }
        , test "a stack that starts in the first of two repeated hours starts at that instant, not an hour later" <|
            \_ ->
                let
                    -- New York on 2026-11-01: at 2:00 EDT (06:00Z) the clocks go back to 1:00 EST, so 1:30 happens twice.
                    newYork : Time.Zone
                    newYork =
                        Time.customZone -240 [ { start = 29891880, offset = -300 } ]

                    -- The first 1:30 (EDT).
                    start : Int
                    start =
                        1793511000000

                    end : Int
                    end =
                        1793520000000
                in
                stacksOf newYork Week [ item "a" start end, item "b" start end ]
                    |> List.map .startMs
                    |> Expect.equal [ start ]
        , test "an event on more days than the layout reaches is left out of it whole, so FullCalendar still draws every day" <|
            \_ ->
                let
                    seventyDays : Grouping.Item
                    seventyDays =
                        item "long" (at 9 0) (at 9 0 + 70 * 86400000)

                    layout : Grouping.Stacked
                    layout =
                        Grouping.layout Time.utc Week [ seventyDays, item "a" (at 9 0) (at 10 0), item "b" (at 9 0) (at 10 0), item "c" (at 9 0) (at 10 0) ]
                in
                Expect.all
                    [ \l -> Expect.equal (List.map .keys l.stacks) [ [ "a", "b", "c" ] ]
                    , \l -> Expect.equal l.segments []
                    ]
                    layout
        , test "an event that ends exactly at midnight is on its own day only" <|
            \_ ->
                -- Two on the 10th until midnight and two on the 11th starting at midnight: two stacks, not one.
                stacksOf Time.utc Week
                    [ item "a" (at 20 0) (at 24 0), item "b" (at 20 0) (at 24 0), item "c" (at 24 0) (at 25 0), item "d" (at 24 0) (at 25 0) ]
                    |> stackKeys
                    |> Expect.equal [ [ "a", "b" ], [ "c", "d" ] ]
        , test "a stack is colored by one source when its members agree, else lists them" <|
            \_ ->
                let
                    other : Grouping.Item
                    other =
                        { key = "b", source = "b.example", startMs = at 9 0, endMs = at 10 0 }
                in
                stacksOf Time.utc Week [ item "a" (at 9 0) (at 10 0), other, item "c" (at 9 0) (at 10 0) ]
                    |> List.map .sources
                    |> Expect.equal [ [ "a.example", "b.example" ] ]
        , test "a single event, or none, never makes a stack" <|
            \_ ->
                Expect.equal
                    ( stacksOf Time.utc Day [ item "a" (at 9 0) (at 10 0) ], stacksOf Time.utc Day [] )
                    ( [], [] )
        , describe "isAllDay"
            [ test "a whole day, midnight to midnight, or to one second short of it" <|
                \_ ->
                    Expect.equal
                        [ Grouping.isAllDay Time.utc { startMs = at 0 0, endMs = at 24 0 }
                        , Grouping.isAllDay Time.utc { startMs = at 0 0, endMs = at 24 0 - 1000 }
                        , Grouping.isAllDay Time.utc { startMs = at 0 0, endMs = at 72 0 }
                        ]
                        [ True, True, True ]
            , test "anything else is timed" <|
                \_ ->
                    Expect.equal
                        [ Grouping.isAllDay Time.utc { startMs = at 0 0, endMs = at 12 0 }
                        , Grouping.isAllDay Time.utc { startMs = at 1 0, endMs = at 24 0 }
                        , Grouping.isAllDay Time.utc { startMs = at 0 0, endMs = at 0 0 }
                        ]
                        [ False, False, False ]
            ]
        ]

