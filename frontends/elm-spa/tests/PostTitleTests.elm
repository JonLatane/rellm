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
    describe "Components.Posts plain-text views of content (titles, preview fade)"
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
        , test "a short post of several emoji images isn't cut off, however long their markup is" <|
            \_ ->
                String.repeat 4 "<img class=\"custom-emoji\" src=\"https://files.example/emoji/blobcat.png\" alt=\":blobcat:\" title=\":blobcat:\">"
                    |> (\imgs -> "<p>" ++ imgs ++ "</p>")
                    |> Posts.contentPreviewIsCutOff
                    |> Expect.equal False
        , test "long visible text in HTML content is cut off" <|
            \_ ->
                ("<p>" ++ String.repeat 300 "x" ++ "</p>")
                    |> Posts.contentPreviewIsCutOff
                    |> Expect.equal True
        , test "many short paragraphs are cut off even though their text is short" <|
            \_ ->
                String.repeat 40 "<p>x</p>"
                    |> Posts.contentPreviewIsCutOff
                    |> Expect.equal True
        , test "a few short paragraphs aren't" <|
            \_ ->
                String.repeat 3 ("<p class=\"" ++ String.repeat 80 "a" ++ "\">x</p>")
                    |> Posts.contentPreviewIsCutOff
                    |> Expect.equal False
        , test "Markdown is measured as written" <|
            \_ ->
                ( Posts.contentPreviewIsCutOff (String.repeat 100 "x"), Posts.contentPreviewIsCutOff (String.repeat 300 "x") )
                    |> Expect.equal ( False, True )
        ]
