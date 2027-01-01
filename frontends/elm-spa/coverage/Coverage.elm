module Coverage exposing (track)

{-| Called by instrumented code (see run.cjs). elm-with-tracking.cjs gives `track` its body, once compiled.
-}


track : String -> Int -> ()
track _ _ =
    ()
