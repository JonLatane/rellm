module Components.SessionPushRegistrations exposing (label, summary)

{-| How the Sessions page describes the push-notification registrations a session made
(`RefreshTokenMetadata.push_registrations`): where each delivers -- a browser's push service, an app's bundle ID or
package name -- never the secret endpoint or token, which the server doesn't send.
-}

import Proto.Rellm exposing (SessionPushRegistration)
import Proto.Rellm.SessionPushRegistration.Channel as Channel


{-| One registration: `Browser (fcm.googleapis.com)`, `iOS app (org.rellm.app, sandbox)`, `Android app (org.rellm.android)`.
-}
label : SessionPushRegistration -> String
label registration =
    let
        kind : String
        kind =
            case registration.channel of
                Channel.WEB ->
                    "Browser"

                Channel.APNS ->
                    "iOS app"

                Channel.FCM ->
                    "Android app"

                _ ->
                    "Device"

        details : List String
        details =
            List.filter (not << String.isEmpty) [ String.trim registration.target ]
                ++ (if registration.sandbox then
                        [ "sandbox" ]

                    else
                        []
                   )
    in
    if List.isEmpty details then
        kind

    else
        kind ++ " (" ++ String.join ", " details ++ ")"


{-| All of a session's registrations on one line, or `Nothing` when it made none (nothing is shown then).
-}
summary : List SessionPushRegistration -> Maybe String
summary registrations =
    if List.isEmpty registrations then
        Nothing

    else
        Just ("Push notifications: " ++ String.join "; " (List.map label registrations))
