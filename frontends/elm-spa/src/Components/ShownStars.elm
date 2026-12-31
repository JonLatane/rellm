module Components.ShownStars exposing (effect)

{-| How a page has the stars that other Rellm servers hold for the posts on it counted in: it reports the posts it shows, each with the
host it was read from, after every update. See `Shared.StarredPanel.postsShownMsg` (and `starsView`, which then counts them).
-}

import Effect exposing (Effect)
import Proto.Rellm exposing (Post)
import Shared
import Shared.StarredPanel as StarredPanel


{-| Reports whichever of `posts` haven't been reported yet: nothing at all on nearly every update.
-}
effect : Shared.Model -> List ( String, Post ) -> Effect msg
effect shared posts =
    StarredPanel.postsShownMsg posts shared.panels.starredPanel
        |> Maybe.map (Shared.StarredPanelMsg >> Effect.fromShared)
        |> Maybe.withDefault Effect.none
