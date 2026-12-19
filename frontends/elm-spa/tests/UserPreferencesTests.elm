module UserPreferencesTests exposing (suite)

import Expect
import Json.Encode as Encode
import Shared.UserPreferences as UserPreferences
import Test exposing (Test, describe, test)


suite : Test
suite =
    describe "Shared.UserPreferences"
        [ test "Group Crowded Events starts on, with nothing saved or something saved without it" <|
            \_ ->
                Expect.equal
                    [ (UserPreferences.init Encode.null).groupsCrowdedEvents
                    , (UserPreferences.init (Encode.object [ ( "prefersCalendar", Encode.bool False ) ])).groupsCrowdedEvents
                    ]
                    [ True, True ]
        , test "...and reads back what the reader chose" <|
            \_ ->
                Expect.equal
                    [ (UserPreferences.init (Encode.object [ ( "groupsCrowdedEvents", Encode.bool False ) ])).groupsCrowdedEvents
                    , (UserPreferences.init (Encode.object [ ( "groupsCrowdedEvents", Encode.bool True ) ])).groupsCrowdedEvents
                    ]
                    [ False, True ]
        ]
