module Components.Pages.EventsPage.CalendarGrouping exposing
    ( Item
    , Span(..)
    , Segment
    , Stack
    , Stacked
    , allDayVisibleCount
    , isAllDay
    , layout
    , maxLanes
    , widestAfterGrouping
    )

{-| "Group Crowded Events" for the Events calendar's week and day views -- the Elm counterpart of the iOS app's
`EventCalendar.timeGridDay(_:events:groupingAbove:)` and the Android app's `timeGridDay`, with the same rules, so a
crowded day looks the same on all three:

  - events *at about the same time* -- starting within `groupStartToleranceMinutes` of the first one in a group and
    ending within `groupEndToleranceMinutes` of its end, so 7:00-8:00 and 7:00-8:30 are "2 events" -- become one
    `Stack` each, however few there are;
  - where more than `maxLanes` blocks would still have to sit side by side, the ones that start in the same
    `groupingSlots` window (30 minutes, then 60, 120, 240 and the whole day, until the lanes fit) are grouped too, so
    a day with hundreds of events is a few blocks, not hundreds of slivers. Only a crowded cluster is grouped; a quiet
    part of the day keeps its blocks.

Pure: no FullCalendar, no `Model`. `Components.Pages.EventsPage` turns the `Stack`s into FullCalendar events (one
"N events" block each, in place of its members) for the week and day views.

An event that runs past midnight is laid out one day at a time, as the apps do: on each day it is on it is a block from
where it starts (or the top of the column, on a day it carried on into) to where it ends (or the bottom of the column),
and on each day it is grouped, or not, with whatever else is at about the same time *on that day*. So 7 PM to 7 PM the
next day, many times over, is one "N events" block from 7 PM to midnight and another from midnight to 7 PM. FullCalendar
draws an event it is given across the columns as one piece, so what this module returns is per day: a `Stack` is one day's
block (`startMs`/`endMs` are that day's clipped instants), and an event that is in a stack on one of its days is returned
by `layout` as `Segment`s for the days it isn't, so the caller can draw it as pieces too. Every event is in at most one
stack a day. A day is read on the viewer's own wall clock, as the columns are.

-}

import Dict exposing (Dict)
import Set
import Time


{-| One timed event, as its instants (milliseconds since the epoch). `key` identifies it to the caller; `source` is
the server it is from (a stack's color follows it when they all agree).
-}
type alias Item =
    { key : String
    , source : String
    , startMs : Int
    , endMs : Int
    }


{-| Many events at about the same time on one day, drawn as one block: its members' keys in start order (ties by key),
the distinct sources they are from, and the instants the block covers on that day -- from the earliest member's start
(the start of the day, for members that carried on into it) to where the block ends (the end of the day, for members that
run on past it). `id` is unique per day.
-}
type alias Stack =
    { id : String
    , keys : List String
    , sources : List String
    , startMs : Int
    , endMs : Int
    }


{-| The part of an event that is on one day when the event is also in a stack on another of its days, so it can't be
drawn as one piece: its `key` and the instants it covers on that day (`id` is unique per day).
-}
type alias Segment =
    { id : String
    , key : String
    , startMs : Int
    , endMs : Int
    }


{-| What `stacked` makes of the timed events: the stacks, and the pieces of the events that are in one.
-}
type alias Stacked =
    { stacks : List Stack
    , segments : List Segment
    }


{-| Which of FullCalendar's time-grid views: a week's columns are narrow, a day's are not.
-}
type Span
    = Week
    | Day


{-| How many events may sit side by side in a day's column before the ones at about the same time are grouped.
-}
maxLanes : Span -> Int
maxLanes span =
    case span of
        Day ->
            4

        Week ->
            2


{-| The shortest a block is drawn (and counted as overlapping for), as FullCalendar's default slot of 30 minutes.
-}
minimumBlockMinutes : Float
minimumBlockMinutes =
    30


{-| How far apart events' starts may be and still be "at the same time" (a group's first event is what the others are
measured against), and how far apart their ends.
-}
groupStartToleranceMinutes : Float
groupStartToleranceMinutes =
    10


groupEndToleranceMinutes : Float
groupEndToleranceMinutes =
    30


{-| How many minutes of start time one group takes in, finest first: events starting in the same slot become a group,
and a day that is still too crowded is grouped again with the next, wider slot (the last is the whole day).
-}
groupingSlots : List Float
groupingSlots =
    [ 30, 60, 120, 240, 1440 ]


{-| How many all-day events a day's strip lists before "+N more" (with grouping on) -- the strip only collapses when
there are more than `allDayLimit + 1`, so it never says "+1 more" where listing that one takes no more room.
-}
allDayLimit : Int
allDayLimit =
    3


{-| The rows a day's all-day strip may take with grouping on: the events plus FullCalendar's "+N more" link share them
(`dayMaxEventRows`), so `allDayLimit` events and the link.
-}
allDayVisibleCount : Int
allDayVisibleCount =
    allDayLimit + 1


{-| A whole number of local days, midnight to midnight -- starts at a midnight and ends at one, or one second short of
it (how some clients write "until the end of the day"). The iOS `EventCalendar.isAllDay`.
-}
isAllDay : Time.Zone -> { a | startMs : Int, endMs : Int } -> Bool
isAllDay zone event =
    isMidnight zone event.startMs
        && (event.endMs > event.startMs)
        && (isMidnight zone event.endMs || isMidnight zone (event.endMs + 1000))
        && (dayKey zone (event.endMs + 1000) > dayKey zone event.startMs)


isMidnight : Time.Zone -> Int -> Bool
isMidnight zone ms =
    let
        posix : Time.Posix
        posix =
            Time.millisToPosix ms
    in
    Time.toHour zone posix == 0 && Time.toMinute zone posix == 0 && Time.toSecond zone posix == 0 && Time.toMillis zone posix == 0



-- DAYS


{-| A calendar day on the viewer's wall clock as one sortable number, `20260610`.
-}
dayKey : Time.Zone -> Int -> Int
dayKey zone ms =
    let
        posix : Time.Posix
        posix =
            Time.millisToPosix ms
    in
    Time.toYear zone posix * 10000 + monthNumber (Time.toMonth zone posix) * 100 + Time.toDay zone posix


monthNumber : Time.Month -> Int
monthNumber month =
    case month of
        Time.Jan ->
            1

        Time.Feb ->
            2

        Time.Mar ->
            3

        Time.Apr ->
            4

        Time.May ->
            5

        Time.Jun ->
            6

        Time.Jul ->
            7

        Time.Aug ->
            8

        Time.Sep ->
            9

        Time.Oct ->
            10

        Time.Nov ->
            11

        Time.Dec ->
            12


nextDay : Int -> Int
nextDay key =
    let
        year : Int
        year =
            key // 10000

        month : Int
        month =
            modBy 10000 key // 100

        day : Int
        day =
            modBy 100 key
    in
    if day < daysInMonth year month then
        key + 1

    else if month < 12 then
        year * 10000 + (month + 1) * 100 + 1

    else
        (year + 1) * 10000 + 101


daysInMonth : Int -> Int -> Int
daysInMonth year month =
    case month of
        2 ->
            if (modBy 4 year == 0 && modBy 100 year /= 0) || modBy 400 year == 0 then
                29

            else
                28

        4 ->
            30

        6 ->
            30

        9 ->
            30

        11 ->
            30

        _ ->
            31


{-| Minutes since midnight on the wall clock (so a day whose clocks changed still reads 9:00 as 540).
-}
wallMinutes : Time.Zone -> Int -> Float
wallMinutes zone ms =
    let
        posix : Time.Posix
        posix =
            Time.millisToPosix ms
    in
    toFloat (Time.toHour zone posix * 60 + Time.toMinute zone posix) + toFloat (Time.toSecond zone posix) / 60


{-| A day with no end to its list of events is capped: an event touching more days than this is not laid out (see
`fitsDayCap`).
-}
maxDaysPerEvent : Int
maxDaysPerEvent =
    62



-- BLOCKS


type alias Member =
    { key : String
    , source : String
    , startMs : Int
    }


{-| One block in a day's column: an event, or -- once grouped -- a stack of them.
-}
type alias Block =
    { id : String
    , members : List Member
    , isStack : Bool
    , day : Int
    , dayRef : Int
    , startMinute : Float
    , endMinute : Float
    , lane : Int
    , lanes : Int
    }


{-| What grouping makes of `items` (the timed events -- not the all-day ones, see `isAllDay`) in the `span` view: the
stacks, day by day, and the pieces (`Segment`s) of the events that are in a stack on some day but not on another. An
event that is in no stack is not mentioned: it is drawn as it is.
-}
layout : Time.Zone -> Span -> List Item -> Stacked
layout zone span items =
    let
        grouped : List Block
        grouped =
            List.foldl (addToDays zone) Dict.empty (List.filter (fitsDayCap zone) items)
                |> Dict.values
                |> List.concatMap (assignLanesGrouping (maxLanes span))

        stacks : List Stack
        stacks =
            grouped
                |> List.filter .isStack
                |> List.map (stackOf zone)
                |> List.sortBy (\stack -> ( stack.startMs, stack.id ))

        inAStack : Set.Set String
        inAStack =
            stacks |> List.concatMap .keys |> Set.fromList

        segments : List Segment
        segments =
            grouped
                |> List.filter (\block -> not block.isStack && Set.member block.id inAStack)
                |> List.map (segmentOf zone)
                |> List.sortBy (\segment -> ( segment.startMs, segment.id ))
    in
    { stacks = stacks, segments = segments }


{-| The most blocks side by side on any day once `span`'s grouping is done (what the stacks and the events left over
need) -- 1 for no events. For specs: grouping is meant to bring this down to `maxLanes span`.
-}
widestAfterGrouping : Time.Zone -> Span -> List Item -> Int
widestAfterGrouping zone span items =
    List.foldl (addToDays zone) Dict.empty (List.filter (fitsDayCap zone) items)
        |> Dict.values
        |> List.concatMap (assignLanesGrouping (maxLanes span))
        |> List.map .lanes
        |> List.maximum
        |> Maybe.withDefault 1


{-| Whether `item` is on no more than `maxDaysPerEvent` days. One that is on more is not laid out at all (a year-long
"event" is not a crowd, and an event that is left out here is drawn by FullCalendar as it is, whole -- laid out on its
first days only, the rest of its days would be missing).
-}
fitsDayCap : Time.Zone -> Item -> Bool
fitsDayCap zone item =
    let
        startKey : Int
        startKey =
            dayKey zone item.startMs

        lastKey : Int
        lastKey =
            if item.endMs <= item.startMs then
                startKey

            else
                dayKey zone (item.endMs - 1)
    in
    List.length (daysFrom startKey lastKey (maxDaysPerEvent + 1)) <= maxDaysPerEvent


addToDays : Time.Zone -> Item -> Dict Int (List Block) -> Dict Int (List Block)
addToDays zone rawItem byDay =
    let
        -- (An end before the start is read as an instant.)
        item : Item
        item =
            { rawItem | endMs = max rawItem.endMs rawItem.startMs }

        startKey : Int
        startKey =
            dayKey zone item.startMs

        -- The last day it is on: one that ends exactly at midnight stays out of the next day, an instant is on its own day.
        lastKey : Int
        lastKey =
            if item.endMs == item.startMs then
                startKey

            else
                dayKey zone (item.endMs - 1)

        endDayKey : Int
        endDayKey =
            dayKey zone item.endMs

        days : List ( Int, Int )
        days =
            daysFrom startKey lastKey maxDaysPerEvent |> List.indexedMap (\index day -> ( index, day ))

        blockOn : ( Int, Int ) -> Block
        blockOn ( index, day ) =
            let
                from : Float
                from =
                    if day > startKey then
                        0

                    else
                        wallMinutes zone item.startMs

                -- The end, on the wall-clock axis the hours are labeled by. Where the clocks jumped inside the event, the
                -- wall clock alone gets it wrong one way or the other (the repeated hour of a fall-back runs *backwards*, a
                -- spring-forward hour doesn't exist but the elapsed time doesn't count it), so take whichever is later of
                -- the wall-clock end and the start plus the real elapsed time: never shorter than it lasts, and on the
                -- labeled hour it ends on.
                to : Float
                to =
                    if endDayKey > day then
                        1440

                    else if day == startKey then
                        max (wallMinutes zone item.endMs) (from + toFloat (item.endMs - item.startMs) / 60000)

                    else
                        wallMinutes zone item.endMs
            in
            { id = item.key
            , members = [ { key = item.key, source = item.source, startMs = item.startMs } ]
            , isStack = False
            , day = day
            , dayRef = item.startMs + index * 86400000
            , startMinute = from

            -- A short event is drawn at least `minimumBlockMinutes` tall, but always from where it really starts; one that
            -- starts near midnight is cut at the day's end.
            , endMinute = min 1440 (max to (from + minimumBlockMinutes))
            , lane = 0
            , lanes = 1
            }
    in
    List.foldl (\( index, day ) -> Dict.update day (\blocks -> Just (blockOn ( index, day ) :: Maybe.withDefault [] blocks))) byDay days


daysFrom : Int -> Int -> Int -> List Int
daysFrom first last remaining =
    if first > last || remaining <= 0 then
        []

    else
        first :: daysFrom (nextDay first) last (remaining - 1)


stackOf : Time.Zone -> Block -> Stack
stackOf zone block =
    { id = block.id ++ "@" ++ String.fromInt block.day
    , keys = List.map .key block.members
    , sources = block.members |> List.map .source |> uniqueInOrder
    , startMs = startInstant zone block
    , endMs = instantOnDay zone block block.endMinute
    }


segmentOf : Time.Zone -> Block -> Segment
segmentOf zone block =
    { id = block.id ++ "@" ++ String.fromInt block.day
    , key = block.id
    , startMs = startInstant zone block
    , endMs = instantOnDay zone block block.endMinute
    }


{-| Where `block` starts, as an instant. A member that really starts there on this day gives it exactly -- the wall clock
alone can't say which of the two 1:30s of a clock change back was meant -- else (the block carries on from the day
before, so it starts at the top of the column) it is that day's midnight.
-}
startInstant : Time.Zone -> Block -> Int
startInstant zone block =
    block.members
        |> List.filter (\member -> dayKey zone member.startMs == block.day && wallMinutes zone member.startMs == block.startMinute)
        |> List.map .startMs
        |> List.minimum
        |> Maybe.withDefault (instantOnDay zone block block.startMinute)


{-| The instant at which the wall clock of `block`'s day reads `minute` minutes past midnight (1440 = the next midnight).
-}
instantOnDay : Time.Zone -> Block -> Float -> Int
instantOnDay zone block minute =
    instantAtWallMinute zone (somewhereOnDay zone block.day block.dayRef) minute


{-| An instant on local day `day`, given one within a day of it (a clock change can move "24 hours later" onto the
neighboring day, so the guess is taken to the middle of its own day first, which is a long way from any midnight).
-}
somewhereOnDay : Time.Zone -> Int -> Int -> Int
somewhereOnDay zone day guess =
    let
        midday : Int
        midday =
            guess + round ((720 - wallMinutes zone guess) * 60000)
    in
    case compare (dayKey zone midday) day of
        EQ ->
            midday

        LT ->
            midday + 86400000

        GT ->
            midday - 86400000


{-| The instant, on the same local day as `startMs`, at which the wall clock reads `minute` minutes past midnight (1440 =
the next midnight). A block's length is in wall-clock minutes (that is what the hour rows are labeled by), so on a day
the clocks change, "start + that many minutes" is an hour off the instant FullCalendar must be given; the guess is
corrected by how far its own wall-clock reading is from the wanted one.
-}
instantAtWallMinute : Time.Zone -> Int -> Float -> Int
instantAtWallMinute zone startMs minute =
    let
        startDay : Int
        startDay =
            dayKey zone startMs

        wallSinceMidnight : Int -> Float
        wallSinceMidnight ms =
            -- (a block never runs further than into the next day)
            wallMinutes zone ms + 1440 * toFloat (compare (dayKey zone ms) startDay |> dayOffset)

        correct : Int -> Int
        correct guess =
            guess + round ((minute - wallSinceMidnight guess) * 60000)

        first : Int
        first =
            startMs + round ((minute - wallSinceMidnight startMs) * 60000)
    in
    correct (correct first)


dayOffset : Order -> Int
dayOffset order =
    case order of
        LT ->
            -1

        EQ ->
            0

        GT ->
            1


uniqueInOrder : List String -> List String
uniqueInOrder values =
    List.foldl
        (\value ( seen, acc ) ->
            if Set.member value seen then
                ( seen, acc )

            else
                ( Set.insert value seen, value :: acc )
        )
        ( Set.empty, [] )
        values
        |> Tuple.second
        |> List.reverse



-- GROUPING


{-| Lanes for `blocks`, the crowded clusters (those needing more than `limit` lanes) first grouped.
-}
assignLanesGrouping : Int -> List Block -> List Block
assignLanesGrouping limit blocks =
    if limit < 1 then
        assignLanes blocks

    else
        groupBySlots limit groupingSlots (groupingSimilar blocks)


groupBySlots : Int -> List Float -> List Block -> List Block
groupBySlots limit slots blocks =
    case slots of
        [] ->
            assignLanes blocks

        slot :: rest ->
            let
                laned : List Block
                laned =
                    assignLanes blocks
            in
            if not (List.any (\block -> block.lanes > limit) laned) then
                laned

            else
                let
                    ( crowded, quiet ) =
                        List.partition (\block -> block.lanes > limit) laned

                    -- Only what is in a crowded cluster is grouped.
                    bySlot : Dict Int (List Block)
                    bySlot =
                        List.foldl
                            (\block -> Dict.update (floor (block.startMinute / slot)) (\existing -> Just (block :: Maybe.withDefault [] existing)))
                            Dict.empty
                            crowded

                    grouped : List Block
                    grouped =
                        bySlot
                            |> Dict.values
                            |> List.concatMap
                                (\group ->
                                    case group of
                                        [ _ ] ->
                                            group

                                        _ ->
                                            -- As short as any block: what it stands for is in what it opens into, not in its height.
                                            let
                                                start : Float
                                                start =
                                                    group |> List.map .startMinute |> List.minimum |> Maybe.withDefault 0
                                            in
                                            [ stacked group (start + minimumBlockMinutes) ]
                                )
                in
                groupBySlots limit rest (quiet ++ grouped)


{-| One block standing for all of `group` (several events, or groups): from the earliest start to `endMinute`.
-}
stacked : List Block -> Float -> Block
stacked group endMinute =
    let
        members : List Member
        members =
            group
                |> List.concatMap .members
                |> List.sortWith (\a b -> compare ( a.startMs, a.key ) ( b.startMs, b.key ))

        start : Float
        start =
            group |> List.map .startMinute |> List.minimum |> Maybe.withDefault 0

        -- (All on one day.)
        first : Block
        first =
            List.head group |> Maybe.withDefault emptyBlock
    in
    { id = "stack:" ++ (members |> List.head |> Maybe.map .key |> Maybe.withDefault "")
    , members = members
    , isStack = True
    , day = first.day
    , dayRef = first.dayRef
    , startMinute = start
    , endMinute = min 1440 (max endMinute (start + minimumBlockMinutes))
    , lane = 0
    , lanes = 1
    }


{-| Joins the events at about the same time into one block each: an event joins the most recent group whose first
event it starts within `groupStartToleranceMinutes` of and ends within `groupEndToleranceMinutes` of. The block runs
to the latest end among them. Single events stay as they are.
-}
groupingSimilar : List Block -> List Block
groupingSimilar blocks =
    let
        sorted : List Block
        sorted =
            List.sortWith (\a b -> compare ( a.startMinute, a.endMinute, a.id ) ( b.startMinute, b.endMinute, b.id )) blocks

        -- Groups newest first, each as ( its first block, every block in it newest first ).
        groups : List ( Block, List Block )
        groups =
            List.foldl joinOrStart [] sorted
    in
    groups
        |> List.reverse
        |> List.map
            (\( _, members ) ->
                case members of
                    [ single ] ->
                        single

                    _ ->
                        stacked (List.reverse members) (members |> List.map .endMinute |> List.maximum |> Maybe.withDefault 0)
            )


joinOrStart : Block -> List ( Block, List Block ) -> List ( Block, List Block )
joinOrStart block groups =
    case tryJoin block groups of
        Just joined ->
            joined

        Nothing ->
            ( block, [ block ] ) :: groups


{-| The groups with `block` added to the most recent one it fits (groups are in order of their first start: once one
starts too far back, no earlier one can be close enough either).
-}
tryJoin : Block -> List ( Block, List Block ) -> Maybe (List ( Block, List Block ))
tryJoin block groups =
    case groups of
        [] ->
            Nothing

        ( first, members ) :: older ->
            if block.startMinute - first.startMinute > groupStartToleranceMinutes then
                Nothing

            else if abs (block.endMinute - first.endMinute) <= groupEndToleranceMinutes then
                Just (( first, block :: members ) :: older)

            else
                tryJoin block older |> Maybe.map (\rest -> ( first, members ) :: rest)


emptyBlock : Block
emptyBlock =
    { id = ""
    , members = []
    , isStack = False
    , day = 0
    , dayRef = 0
    , startMinute = 0
    , endMinute = 0
    , lane = 0
    , lanes = 1
    }


type alias LaneState =
    { done : List Block, cluster : List Block, laneEnds : List Float, clusterEnd : Float }


{-| Gives every block of a cluster of overlapping events a lane, so none covers another: each takes the first lane that
is free by its start, and the whole cluster shares as many lanes as it needed.
-}
assignLanes : List Block -> List Block
assignLanes blocks =
    let
        sorted : List Block
        sorted =
            List.sortWith
                (\a b ->
                    case compare a.startMinute b.startMinute of
                        EQ ->
                            case compare (b.endMinute - b.startMinute) (a.endMinute - a.startMinute) of
                                EQ ->
                                    compare a.id b.id

                                other ->
                                    other

                        other ->
                            other
                )
                blocks

        step : Block -> LaneState -> LaneState
        step block state =
            let
                opened : LaneState
                opened =
                    if block.startMinute >= state.clusterEnd then
                        closeCluster state

                    else
                        state

                lane : Int
                lane =
                    firstFreeLane block.startMinute opened.laneEnds
            in
            { done = opened.done
            , cluster = { block | lane = lane } :: opened.cluster
            , laneEnds = setLane lane block.endMinute opened.laneEnds
            , clusterEnd =
                if List.isEmpty opened.cluster then
                    block.endMinute

                else
                    max opened.clusterEnd block.endMinute
            }

        closeCluster : LaneState -> LaneState
        closeCluster state =
            let
                lanes : Int
                lanes =
                    max 1 (List.length state.laneEnds)
            in
            { done = List.map (\block -> { block | lanes = lanes }) state.cluster ++ state.done
            , cluster = []
            , laneEnds = []
            , clusterEnd = -1 / 0
            }

        final : LaneState
        final =
            List.foldl step { done = [], cluster = [], laneEnds = [], clusterEnd = -1 / 0 } sorted
                |> closeCluster
    in
    List.reverse final.done


firstFreeLane : Float -> List Float -> Int
firstFreeLane start laneEnds =
    laneEnds
        |> List.indexedMap Tuple.pair
        |> List.filter (\( _, end ) -> end <= start)
        |> List.head
        |> Maybe.map Tuple.first
        |> Maybe.withDefault (List.length laneEnds)


setLane : Int -> Float -> List Float -> List Float
setLane lane end laneEnds =
    if lane >= List.length laneEnds then
        laneEnds ++ [ end ]

    else
        List.indexedMap
            (\i existing ->
                if i == lane then
                    end

                else
                    existing
            )
            laneEnds
