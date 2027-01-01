module Support.ServerEditor exposing (Editor, Reply, admin, answer, configured, editorTests, refusal)

{-| What the editors of the server information page's tabs have in common: an admin opens one, types, saves, and the server
takes it or refuses.
-}

import Components.Pages.ServerInformationPage as ServerInformationPage
import Expect
import Gen.Msg
import Grpc
import Proto.Rellm exposing (ServerConfiguration)
import Proto.Rellm.Permission exposing (Permission(..))
import Shared.AccountsPanel as AccountsPanel
import Support.App as App exposing (App)
import Support.World as World exposing (Viewer(..))
import Test exposing (Test, describe, test)


{-| What a server answers a save, or a read: the configuration as it now is.
-}
type alias Reply =
    Result Grpc.Error ( Maybe AccountsPanel.Msg, ServerConfiguration )


answer : ServerConfiguration -> Reply
answer config =
    Ok ( Nothing, config )


refusal : Reply
refusal =
    Err (World.refused "not today")


{-| The main server's usual configuration, to change what a test is about.
-}
configured : ServerConfiguration
configured =
    World.configuration World.mainHost


{-| A tab of `/about` as an admin sees it, on a server configured like this.
-}
admin : ServerConfiguration -> String -> App
admin config tab =
    let
        plain : App.Setup
        plain =
            App.setup Admin
    in
    App.openWith { plain | configure = always config, me = \user -> { user | permissions = EDITCLUSTERSETTINGS :: user.permissions } } ("/about?tab=" ++ tab)


{-| An editor: the button that opens it (the first with this text after `opensAfter` others), what its fields start with, what
is typed into them, its switches, the message a save's answer arrives as, and what is then shown.
-}
type alias Editor =
    { opensWith : String
    , opensAfter : Int
    , startsWith : List ( String, String )
    , fields : List ( String, String )
    , switches : List String
    , result : Reply -> ServerInformationPage.Msg
    , saved : ServerConfiguration
    , savedShows : List String
    }


editorTests : (() -> App) -> Editor -> Test
editorTests start editor =
    let
        opened : () -> App
        opened () =
            start () |> App.clickNth editor.opensAfter editor.opensWith

        fillAll : App -> App
        fillAll app =
            List.foldl (\( label, typed ) -> App.fill label typed) app editor.fields

        submitted : () -> App
        submitted () =
            opened () |> fillAll |> App.clickText "Save"

        answered : Reply -> App -> App
        answered =
            editor.result >> Gen.Msg.About >> App.page
    in
    describe (editor.opensWith ++ " " ++ String.join ", " (List.map Tuple.first editor.fields ++ editor.switches))
        [ test "opens with what is stored, secrets left blank" <|
            \_ ->
                opened () |> Expect.all (App.shows [ "Save", "Cancel" ] :: List.map (\( label, stored ) -> App.holds label stored) editor.startsWith)
        , test "keeps what is typed" <|
            \_ ->
                opened () |> fillAll |> Expect.all (App.shows [ "Save" ] :: List.map (\( label, typed ) -> App.holds label typed) editor.fields)
        , test "its switches flip, and flip back" <|
            \_ ->
                let
                    flips : String -> App -> Expect.Expectation
                    flips label app =
                        Expect.equal
                            [ App.settingIsOn label app |> Result.map not, App.settingIsOn label app ]
                            [ app |> App.flip label |> App.settingIsOn label, app |> App.flip label |> App.flip label |> App.settingIsOn label ]
                in
                opened () |> Expect.all (App.shows [ "Save" ] :: List.map flips editor.switches)
        , test "Cancel closes it" <|
            \_ ->
                opened () |> App.clickText "Cancel" |> App.hides [ "Cancel" ]
        , test "a refused save stays open and says why" <|
            \_ ->
                submitted () |> answered refusal |> App.shows [ "not today", "Save" ]
        , test "a save closes it and shows what the server now has" <|
            \_ ->
                submitted ()
                    |> Expect.all
                        [ App.shows [ "Saving" ]
                        , answered (answer editor.saved) >> Expect.all [ App.hides [ "Cancel" ], App.shows editor.savedShows ]
                        ]
        ]
