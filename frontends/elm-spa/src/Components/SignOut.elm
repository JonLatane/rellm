module Components.SignOut exposing (Question, Request, Sessions(..), accountQuestion, disconnectQuestion, everywhereElseLabel, inactiveLabel, question)

{-| What signing sessions out is called, and what is asked before it is done -- the same words in every client (the native apps'
`SignOutQuestion`; keep the three in step). Asked by the shared confirmation dialog (`Shared.ConfirmSessionSignOut`,
`UI.deleteConfirmationModal`), on the `/sessions` page, a profile's "Signed-In Devices" and the Accounts panel.
-}

import Protobuf.Types.Int64 exposing (Int64)


{-| Which of an account's sessions to sign out -- never the one asking.
-}
type Sessions
    = OneSession { id : Int64, name : String }
    | EverywhereElse
    | InactiveSessions


{-| `account` is the account's `username@server` (the dialog names it); `cardKey` is what the page asking knows it by, so that the answer
(`Shared.SessionSignOutConfirmed`) finds its way back.
-}
type alias Request =
    { cardKey : String
    , account : String
    , sessions : Sessions
    }


type alias Question =
    { heading : String, message : String }


everywhereElseLabel : String
everywhereElseLabel =
    "Sign Out Everywhere Else"


inactiveLabel : String
inactiveLabel =
    "Sign Out Sessions Inactive For A Month"


question : Request -> Question
question { account, sessions } =
    case sessions of
        OneSession { name } ->
            { heading = "Sign Out “" ++ name ++ "”?"
            , message = "It will need to sign in again to use " ++ account ++ "."
            }

        EverywhereElse ->
            { heading = everywhereElseLabel ++ "?"
            , message = "Every device but this one will need to sign in again to use " ++ account ++ "."
            }

        InactiveSessions ->
            { heading = inactiveLabel ++ "?"
            , message = "Devices that haven’t used " ++ account ++ " for a month will need to sign in again."
            }


{-| Signing this device out of an account altogether (the Accounts panel).
-}
accountQuestion : String -> Question
accountQuestion account =
    { heading = "Sign Out?"
    , message = "Sign out of " ++ account ++ " on this device? You’ll need to sign in again to use it."
    }


{-| Taking a Bluesky account off this device.
-}
disconnectQuestion : String -> Question
disconnectQuestion account =
    { heading = "Disconnect?"
    , message = "Disconnect " ++ account ++ " from this device? You’ll need to connect it again to use it."
    }
