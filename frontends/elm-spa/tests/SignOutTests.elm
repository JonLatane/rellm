module SignOutTests exposing (suite)

import Components.SignOut as SignOut exposing (Sessions(..))
import Expect
import Protobuf.Types.Int64 as Int64
import Test exposing (Test, describe, test)


{-| The native apps' `SignOutQuestionTests` expect the same words: change them in all three or in none.
-}
suite : Test
suite =
    describe "What is asked before signing out"
        ([ ( OneSession { id = Int64.fromInts 0 1, name = "Phone" }, "Sign Out “Phone”?", "It will need to sign in again to use jon@rellm.org." )
         , ( EverywhereElse, "Sign Out Everywhere Else?", "Every device but this one will need to sign in again to use jon@rellm.org." )
         , ( InactiveSessions, "Sign Out Sessions Inactive For A Month?", "Devices that haven’t used jon@rellm.org for a month will need to sign in again." )
         ]
            |> List.map
                (\( sessions, heading, message ) ->
                    test heading <|
                        \_ ->
                            SignOut.question { cardKey = "", account = "jon@rellm.org", sessions = sessions }
                                |> Expect.equal { heading = heading, message = message }
                )
            |> (::)
                (test "before disconnecting one" <|
                    \_ ->
                        SignOut.disconnectQuestion "@jon.example"
                            |> Expect.equal { heading = "Disconnect?", message = "Disconnect @jon.example from this device? You’ll need to connect it again to use it." }
                )
            |> (::)
                (test "of the account itself" <|
                    \_ ->
                        SignOut.accountQuestion "jon@rellm.org"
                            |> Expect.equal { heading = "Sign Out?", message = "Sign out of jon@rellm.org on this device? You’ll need to sign in again to use it." }
                )
        )
