module PostTitleTests exposing (suite)

import Components.Posts as Posts
import Expect
import Proto.Rellm exposing (defaultPost)
import Test exposing (Test, describe, test)


titleOf : String -> String
titleOf content =
    Posts.postTitleText { defaultPost | content = Just content }


suite : Test
suite =
    describe "Components.Posts.postTitleText (untitled posts read as their content)"
        [ test "a Mastodon post's tags are stripped and its entities decoded" <|
            \_ ->
                titleOf "<p>Fish &amp; <a href=\"https://x/y\">chips</a></p>"
                    |> Expect.equal "Fish & chips"
        , test "a custom emoji reads as its :shortcode:, so an emoji-only post still has a title" <|
            \_ ->
                titleOf "<p><img class=\"custom-emoji\" src=\"https://x/blobcat.png\" alt=\":blobcat:\" title=\":blobcat:\"></p>"
                    |> Expect.equal ":blobcat:"
        , test "a custom emoji keeps its place in the surrounding text" <|
            \_ ->
                titleOf "<p>hi <img class=\"custom-emoji\" src=\"https://x/a.png\" alt=\":a:\" title=\":a:\"> there</p>"
                    |> Expect.equal "hi :a: there"
        , test "an image with no alt contributes nothing" <|
            \_ ->
                titleOf "<p>x<img src=\"https://x/a.png\">y</p>"
                    |> Expect.equal "xy"
        ]
