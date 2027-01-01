module Support.FakeKey exposing (key)

{-| A `Browser.Navigation.Key` for tests. Only `Browser.application` hands out a real one, yet every page's `init` and
`Shared.update` take one. Nothing in a test ever uses it (no `Cmd` is run), so any value will do -- as long as the types agree.

They do here because of how a tail-recursive function is compiled: as a loop, whose variables are JavaScript `var`s. Both branches of
`go` name their list `items`, so they share one: what `Typed` put in the closure is, by the time `Swapped` asks for it, the other
branch's `[ () ]`. Should a later compiler give each turn of the loop its own variables, `go` returns `[]` and `missing` ends the
tests with a stack overflow right here; a key then has to come from somewhere else.

-}

import Browser.Navigation exposing (Key)


key : Key
key =
    case go (Typed []) of
        fake :: _ ->
            fake

        [] ->
            missing ()


type Step
    = Typed (List Key)
    | Swapped (List ()) (() -> List Key)


go : Step -> List Key
go step =
    case step of
        Typed items ->
            go (Swapped [ () ] (\() -> items))

        Swapped items later ->
            if List.isEmpty items then
                []

            else
                later ()


missing : () -> Key
missing () =
    missing ()
