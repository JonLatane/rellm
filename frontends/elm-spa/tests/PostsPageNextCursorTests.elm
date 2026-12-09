module PostsPageNextCursorTests exposing (suite)

{-| Tests for `Components.Pages.PostsPage.nextPageCursor`: whether a `GetPosts` page has a successor. A server that sends
`has_next_page` is believed -- even over a full page that happens to be the last -- and only one that doesn't makes a full
page the sign of more.
-}

import Components.Pages.PostsPage as PostsPage
import Expect
import Proto.Rellm exposing (GetPostsResponse, defaultGetPostsResponse, defaultPost)
import Test exposing (Test, describe, test)


response : Int -> Maybe Bool -> GetPostsResponse
response count hasNextPage =
    { defaultGetPostsResponse
        | posts = List.repeat count defaultPost
        , hasNextPage = hasNextPage
    }


suite : Test
suite =
    describe "PostsPage.nextPageCursor"
        [ test "a server that says there is a next page is believed, even for a short page" <|
            \_ -> PostsPage.nextPageCursor 2 (response 3 (Just True)) |> Expect.equal (Just "3")
        , test "a server that says there is none is believed, even for a full page" <|
            \_ -> PostsPage.nextPageCursor 0 (response 200 (Just False)) |> Expect.equal Nothing
        , test "a server that doesn't say: a full page has a successor" <|
            \_ -> PostsPage.nextPageCursor 1 (response 200 Nothing) |> Expect.equal (Just "2")
        , test "a server that doesn't say: a short page is the last" <|
            \_ -> PostsPage.nextPageCursor 1 (response 199 Nothing) |> Expect.equal Nothing
        ]
