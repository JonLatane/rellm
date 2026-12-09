module UserPickerReplyTests exposing (suite)

import Components.UserPicker as UserPicker
import Expect
import Test exposing (Test, describe, test)


{-| A picker on `example.com` whose search box is on its third edit.
-}
isCurrent : String -> Int -> Bool
isCurrent =
    UserPicker.isCurrentReply "example.com" 3


suite : Test
suite =
    describe "UserPicker.isCurrentReply"
        [ test "a reply to the search the box is on is kept" <|
            \_ -> isCurrent "example.com" 3 |> Expect.equal True
        , test "a reply to an earlier search (typed on, cleared, a user picked) is dropped" <|
            \_ -> isCurrent "example.com" 2 |> Expect.equal False
        , test "a reply from another server is dropped" <|
            \_ -> isCurrent "other.example" 3 |> Expect.equal False
        , test "two searches finishing in reverse order leave the newer one's results" <|
            \_ ->
                -- The broad search (edit 2) lands after the narrow one (edit 3) already did.
                [ isCurrent "example.com" 3, isCurrent "example.com" 2 ]
                    |> Expect.equal [ True, False ]
        ]
