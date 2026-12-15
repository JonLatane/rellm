module SessionPushRegistrationsTests exposing (suite)

import Components.SessionPushRegistrations as SessionPushRegistrations
import Expect
import Proto.Rellm exposing (SessionPushRegistration, defaultSessionPushRegistration)
import Proto.Rellm.SessionPushRegistration.Channel as Channel
import Test exposing (Test, describe, test)


registration : Channel.Channel -> String -> Bool -> SessionPushRegistration
registration channel target sandbox =
    { defaultSessionPushRegistration | channel = channel, target = target, sandbox = sandbox }


suite : Test
suite =
    describe "SessionPushRegistrations"
        [ test "a browser subscription names its push service" <|
            \_ ->
                SessionPushRegistrations.label (registration Channel.WEB "fcm.googleapis.com" False)
                    |> Expect.equal "Browser (fcm.googleapis.com)"
        , test "an iOS device says when it is a sandbox token" <|
            \_ ->
                SessionPushRegistrations.label (registration Channel.APNS "org.rellm.app" True)
                    |> Expect.equal "iOS app (org.rellm.app, sandbox)"
        , test "an Android device names its package" <|
            \_ ->
                SessionPushRegistrations.label (registration Channel.FCM "org.rellm.android" False)
                    |> Expect.equal "Android app (org.rellm.android)"
        , test "a registration with nothing to say about where it goes is just its kind" <|
            \_ ->
                SessionPushRegistrations.label (registration Channel.WEB "" False)
                    |> Expect.equal "Browser"
        , test "a session with no registrations shows nothing" <|
            \_ ->
                SessionPushRegistrations.summary []
                    |> Expect.equal Nothing
        , test "several registrations share one line" <|
            \_ ->
                SessionPushRegistrations.summary [ registration Channel.APNS "org.rellm.app" False, registration Channel.FCM "org.rellm.android" False ]
                    |> Expect.equal (Just "Push notifications: iOS app (org.rellm.app); Android app (org.rellm.android)")
        ]
