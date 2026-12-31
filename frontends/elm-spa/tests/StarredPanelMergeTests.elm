module StarredPanelMergeTests exposing (suite)

{-| `StarredPanel.mergeMarked`: an account's starred (or saved) posts and media as one list. The same cases as the native apps'
`MarkedListTests`.
-}

import Expect
import Proto.Google.Protobuf exposing (Timestamp)
import Proto.Rellm exposing (MarkedMedia, MarkedPost)
import Shared.Conversions exposing (int64FromInt)
import Shared.StarredPanel as StarredPanel
import Test exposing (Test, describe, test)


at : Int -> Maybe Timestamp
at seconds =
    Just { seconds = int64FromInt seconds, nanos = 0 }


posts : List MarkedPost
posts =
    [ { postId = "a@x.org", post = Nothing, markedAt = at 50 }, { postId = "b@x.org", post = Nothing, markedAt = at 10 } ]


media : List MarkedMedia
media =
    [ { mediaId = "m@x.org", media = Nothing, markedAt = at 30 }, { mediaId = "n@x.org", media = Nothing, markedAt = at 5 } ]


merged : Bool -> ( List String, List String )
merged morePosts =
    let
        list : { posts : List String, olderMedia : List String }
        list =
            StarredPanel.mergeMarked "rellm.org" ( posts, morePosts ) ( media, False )
                |> (\read -> { posts = List.map .id read.posts, olderMedia = List.map .id read.olderMedia })
    in
    ( list.posts, list.olderMedia )


suite : Test
suite =
    describe "StarredPanel.mergeMarked"
        [ test "posts and media are mixed by when they were marked" <|
            \_ -> merged False |> Expect.equal ( [ "a@x.org", "media:m@x.org", "b@x.org", "media:n@x.org" ], [] )
        , test "with posts still unread, older media waits apart, for the list of media alone" <|
            \_ -> merged True |> Expect.equal ( [ "a@x.org", "media:m@x.org", "b@x.org" ], [ "media:n@x.org" ] )
        ]
