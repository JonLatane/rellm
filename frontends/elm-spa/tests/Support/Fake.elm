module Support.Fake exposing (file, key)

{-| Values only a browser hands out, for tests: a `Browser.Navigation.Key`, which every page's `init` and `Shared.update` take (and
nothing in a test uses, as no `Cmd` is run), and a `File`, of which only the name and size are read.

`as_` makes one of something else. The types agree because of how a tail-recursive function is compiled: as a loop, whose variables are
JavaScript `var`s. Both branches of `go` name their list `items`, so they share one: what `Typed` put in the closure is, by the time
`Swapped` asks for it, the other branch's. Should a later compiler give each turn of the loop its own variables, `go` returns `[]` and
`missing` ends the tests with a stack overflow right here; these values then have to come from somewhere else.

-}

import Browser.Navigation exposing (Key)
import File exposing (File)


key : Key
key =
    as_ ()


file : { name : String, size : Int } -> File
file =
    as_


as_ : a -> b
as_ value =
    case go (Typed value []) of
        fake :: _ ->
            fake

        [] ->
            missing ()


type Step a b
    = Typed a (List b)
    | Swapped (List a) (() -> List b)


go : Step a b -> List b
go step =
    case step of
        Typed value items ->
            go (Swapped [ value ] (\() -> items))

        Swapped items later ->
            if List.isEmpty items then
                []

            else
                later ()


missing : () -> b
missing () =
    missing ()
