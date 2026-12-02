module FlipTrackerTests exposing (suite)

{-| Tests for `UI.FlipTracker`'s pure parts: where a leaving item stays (`mergeOrder`), and what `reconcile` does to the
rendered order -- new items arrive, gone ones stay (leaving) in their place, and while the old positions are being measured
the old order keeps being rendered.
-}

import Expect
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
        ]
