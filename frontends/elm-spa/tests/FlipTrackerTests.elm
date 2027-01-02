module FlipTrackerTests exposing (suite)

{-| Tests for `UI.FlipTracker`'s pure parts: where a leaving item stays (`mergeOrder`), and what `reconcile` does to the
rendered order -- new items arrive, gone ones stay (leaving) in their place, and while the old positions are being measured
the old order keeps being rendered.
-}

import Expect
import Json.Encode as Encode
import Support.Measured as Measured
import Test exposing (Test, describe, test)
import UI.FlipTracker as Flip


config : Flip.Config
config =
    { owner = "test" }


item : String -> String -> Flip.Item ()
item level key =
    { key = key, level = level, parent = Nothing, data = () }


keysOf : String -> Flip.Tracker () -> List String
keysOf level tracker =
    Flip.levelEntries level tracker |> List.map (.item >> .key)


leavingOf : String -> Flip.Tracker () -> List String
leavingOf level tracker =
    Flip.levelEntries level tracker |> List.filter (.flip >> .removing) |> List.map (.item >> .key)


tracked : List String -> Flip.Tracker ()
tracked keys =
    Flip.reconcile config (List.map (item "l") keys) Flip.init |> Tuple.first


send : Flip.Msg -> Flip.Tracker () -> Flip.Tracker ()
send msg =
    Flip.update config msg >> Tuple.first


measured : List ( String, Float ) -> Flip.Tracker () -> Flip.Tracker ()
measured places =
    send (Flip.GotMeasured (Measured.at "test" (List.map (Tuple.mapSecond (\y -> ( 0, y ))) places)))


slidingOf : String -> Flip.Tracker () -> List String
slidingOf level tracker =
    Flip.levelEntries level tracker |> List.filter (.move >> .moving) |> List.map (.item >> .key)


reordering : Flip.Tracker ()
reordering =
    Flip.reconcile config (List.map (item "l") [ "b", "a", "c" ]) (tracked [ "a", "b", "c" ]) |> Tuple.first


{-| Two accounts with a session each, which then change places.
-}
nested : List String -> List (Flip.Item ())
nested =
    List.concatMap (\key -> [ item "accounts" key, { key = key ++ "-session", level = key, parent = Just key, data = () } ])


suite : Test
suite =
    describe "UI.FlipTracker"
        [ describe "mergeOrder"
            [ test "puts a leaving key back at its old index" <|
                \_ -> Flip.mergeOrder [ "a", "c" ] [ ( 1, "b" ) ] |> Expect.equal [ "a", "b", "c" ]
            , test "clamps to the end when the list is now shorter" <|
                \_ -> Flip.mergeOrder [ "a" ] [ ( 5, "z" ) ] |> Expect.equal [ "a", "z" ]
            , test "restores several, lowest index first" <|
                \_ -> Flip.mergeOrder [ "b", "d" ] [ ( 2, "c" ), ( 0, "a" ) ] |> Expect.equal [ "a", "b", "c", "d" ]
            , test "is the identity with nothing leaving" <|
                \_ -> Flip.mergeOrder [ "x", "y" ] [] |> Expect.equal [ "x", "y" ]
            ]
        , describe "reconcile"
            [ test "renders items in the order given" <|
                \_ -> tracked [ "a", "b", "c" ] |> keysOf "l" |> Expect.equal [ "a", "b", "c" ]
            , test "adds a new item where it belongs" <|
                \_ ->
                    tracked [ "a", "c" ]
                        |> (\t -> Flip.reconcile config (List.map (item "l") [ "a", "b", "c" ]) t |> Tuple.first)
                        |> keysOf "l"
                        |> Expect.equal [ "a", "b", "c" ]
            , test "keeps a gone item in its place, leaving, while the rest carry on" <|
                \_ ->
                    let
                        after : Flip.Tracker ()
                        after =
                            Flip.reconcile config (List.map (item "l") [ "a", "c" ]) (tracked [ "a", "b", "c" ]) |> Tuple.first
                    in
                    ( keysOf "l" after, leavingOf "l" after ) |> Expect.equal ( [ "a", "b", "c" ], [ "b" ] )
            , test "keeps rendering the old order while the old positions are measured" <|
                \_ ->
                    let
                        after : Flip.Tracker ()
                        after =
                            Flip.reconcile config (List.map (item "l") [ "c", "a", "b" ]) (tracked [ "a", "b", "c" ]) |> Tuple.first
                    in
                    keysOf "l" after |> Expect.equal [ "a", "b", "c" ]
            , test "keeps levels apart" <|
                \_ ->
                    let
                        tracker : Flip.Tracker ()
                        tracker =
                            Flip.reconcile config [ item "one" "a", item "two" "b", item "one" "c" ] Flip.init |> Tuple.first
                    in
                    ( keysOf "one" tracker, keysOf "two" tracker, keysOf "three" tracker )
                        |> Expect.equal ( [ "a", "c" ], [ "b" ], [] )
            , test "refreshes the data of an item that stays" <|
                \_ ->
                    let
                        withData : Int -> Flip.Item Int
                        withData n =
                            { key = "k", level = "l", parent = Nothing, data = n }

                        tracker : Flip.Tracker Int
                        tracker =
                            Flip.reconcile config [ withData 1 ] Flip.init
                                |> Tuple.first
                                |> (\t -> Flip.reconcile config [ withData 2 ] t |> Tuple.first)
                    in
                    Flip.levelEntries "l" tracker |> List.map (.item >> .data) |> Expect.equal [ 2 ]
            ]
        , describe "a change of order"
            [ test "shows once the old places are known, and what moved slides to its new one" <|
                \_ ->
                    let
                        shown : Flip.Tracker ()
                        shown =
                            reordering |> measured [ ( "a", 0 ), ( "b", 50 ), ( "c", 100 ) ] |> send Flip.ReadyToMeasureNew
                    in
                    ( keysOf "l" shown, shown |> measured [ ( "a", 50 ), ( "b", 0 ), ( "c", 100 ) ] |> slidingOf "l" )
                        |> Expect.equal ( [ "b", "a", "c" ], [ "b", "a" ] )
            , test "is over when each has arrived" <|
                \_ ->
                    reordering
                        |> measured [ ( "a", 0 ), ( "b", 50 ) ]
                        |> measured [ ( "a", 50 ), ( "b", 0 ) ]
                        |> send (Flip.MoveSettled "a")
                        |> slidingOf "l"
                        |> Expect.equal [ "b" ]
            , test "takes no notice of what others measured" <|
                \_ -> reordering |> send (Flip.GotMeasured (Measured.at "someone else" [])) |> keysOf "l" |> Expect.equal [ "a", "b", "c" ]
            , test "shows at once when the places can't be had" <|
                \_ ->
                    reordering
                        |> send (Flip.GotMeasured (Encode.object [ ( "owner", Encode.string "test" ), ( "results", Encode.null ) ]))
                        |> Expect.all [ keysOf "l" >> Expect.equal [ "b", "a", "c" ], slidingOf "l" >> Expect.equal [] ]
            , test "doesn't slide what only moves along with what it is in" <|
                \_ ->
                    Flip.reconcile config (nested [ "x", "y" ]) Flip.init
                        |> Tuple.first
                        |> Flip.reconcile config (nested [ "y", "x" ])
                        |> Tuple.first
                        |> measured [ ( "x", 0 ), ( "x-session", 10 ), ( "y", 50 ), ( "y-session", 60 ) ]
                        |> measured [ ( "x", 50 ), ( "x-session", 60 ), ( "y", 0 ), ( "y-session", 30 ) ]
                        |> Expect.all
                            [ slidingOf "accounts" >> Expect.equal [ "y", "x" ]
                            , slidingOf "x" >> Expect.equal []
                            , slidingOf "y" >> Expect.equal [ "y-session" ]
                            ]
            ]
        , test "what has faded out is gone, even while the order is being changed" <|
            \_ ->
                Flip.reconcile config (List.map (item "l") [ "c", "a" ]) (tracked [ "a", "b", "c" ])
                    |> Tuple.first
                    |> Expect.all
                        [ keysOf "l" >> Expect.equal [ "a", "b", "c" ]
                        , send (Flip.Removed "b") >> keysOf "l" >> Expect.equal [ "a", "c" ]
                        ]
        ]
