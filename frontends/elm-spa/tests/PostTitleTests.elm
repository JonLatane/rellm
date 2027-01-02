module PostTitleTests exposing (suite)

import Components.Posts as Posts
import Expect
import Html.Attributes as Attributes
import Proto.Rellm exposing (defaultPost)
import Support.World as World
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector
import Time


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
        , describe "a character written as a reference"
            (List.map
                (\( written, read ) -> test written <| \_ -> titleOf ("<p>a" ++ written ++ "b</p>") |> Expect.equal ("a" ++ read ++ "b"))
                [ ( "&lt;", "<" )
                , ( "&gt;", ">" )
                , ( "&quot;", "\"" )
                , ( "&apos;", "'" )
                , ( "&nbsp;", " " )
                , ( "&hellip;", "…" )
                , ( "&mdash;&ndash;", "—–" )
                , ( "&lsquo;&rsquo;", "‘’" )
                , ( "&ldquo;&rdquo;", "“”" )
                , ( "&#39;", "'" )
                , ( "&#x27;", "'" )
                , ( "&#X1f600;", "😀" )
                , ( "&#x20AC;&#xBCDE;", "€볞" )
                , ( "&#x1;&#x987654;", "\u{0001}�" )
                , ( "&#xyz;", "&#xyz;" )
                , ( "&#x;", "&#x;" )
                , ( "&nothing;", "&nothing;" )
                , ( " & ", " & " )
                ]
            )
        , describe "when a post was made, and last touched"
            (List.map
                (\( name, ( created, updated, published ), ( shown, more ) ) ->
                    test name <|
                        \_ ->
                            { defaultPost | createdAt = Maybe.map (World.hours >> World.timestamp) created, updatedAt = Maybe.map (World.hours >> World.timestamp) updated, publishedAt = Maybe.map (World.hours >> World.timestamp) published }
                                |> Posts.timestampsText { now = Time.millisToPosix World.now, browserTimeZone = { zone = Time.utc, name = "UTC", abbreviation = "UTC", uses24Hour = False } }
                                |> Query.fromHtml
                                |> Query.has [ Selector.text shown, Selector.attribute (Attributes.title more) ]
                )
                [ ( "made", ( Just -96, Nothing, Nothing ), ( "Created January 11, 8AM", "" ) )
                , ( "made and published at once", ( Just -96, Nothing, Just -96 ), ( "Created January 11, 8AM", "" ) )
                , ( "made, published and never touched", ( Just -96, Just -96, Just -96 ), ( "Created January 11, 8AM", "" ) )
                , ( "made and published, then edited", ( Just -96, Just -72, Just -96 ), ( "Created January 11, 8AM*", "Updated January 12, 8AM" ) )
                , ( "published later", ( Just -96, Nothing, Just -72 ), ( "Published January 12, 8AM", "Created January 11, 8AM" ) )
                , ( "published later, which was the last edit", ( Just -96, Just -72, Just -72 ), ( "Published January 12, 8AM", "Created January 11, 8AM" ) )
                , ( "published later, then edited", ( Just -120, Just -72, Just -96 ), ( "Published January 11, 8AM*", "Updated January 12, 8AM, Created January 10, 8AM" ) )
                , ( "never published, never touched", ( Just -96, Just -96, Nothing ), ( "Created January 11, 8AM", "" ) )
                , ( "never published, edited", ( Just -96, Just -72, Nothing ), ( "Created January 11, 8AM*", "Updated January 12, 8AM" ) )
                , ( "only known to be published and edited", ( Nothing, Just -72, Just -96 ), ( "Published January 11, 8AM*", "Updated January 12, 8AM" ) )
                , ( "only known to be published, untouched", ( Nothing, Just -96, Just -96 ), ( "Published January 11, 8AM", "" ) )
                , ( "only known to be edited", ( Nothing, Just -96, Nothing ), ( "Updated January 11, 8AM", "" ) )
                , ( "only known to be published", ( Nothing, Nothing, Just -96 ), ( "Published January 11, 8AM", "" ) )
                , ( "not known", ( Nothing, Nothing, Nothing ), ( "", "" ) )
                ]
            )
        ]
