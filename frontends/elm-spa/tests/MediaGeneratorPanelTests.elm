module MediaGeneratorPanelTests exposing (suite)

import Expect exposing (Expectation)
import Gen.Msg
import Html.Attributes as Attributes
import Pages.About
import Proto.Rellm exposing (AIModel, MediaReference, Post, defaultAIModel, defaultAIProvider, defaultAIProviderGrant)
import Proto.Rellm.AIModelCapability exposing (AIModelCapability(..))
import Shared
import Shared.Conversions as Conversions
import Shared.MediaGeneratorPanel as MediaGeneratorPanel exposing (Msg(..), Target(..))
import Shared.MyMediaPanel as MyMediaPanel
import Support.App as App exposing (App)
import Support.World as World exposing (Viewer(..))
import Test exposing (Test, describe, test)
import Test.Html.Selector as Selector exposing (class, tag)


panel : App.Area
panel =
    App.within [ class "media-generator-panel" ]


send : MediaGeneratorPanel.Msg -> App -> App
send msg =
    App.shared (Shared.MediaGeneratorPanelMsg msg)


{-| "draws" makes pictures from words, "paints" also from other pictures, "talks" neither. "paints" is Mona's, lent to the reader.
-}
models : List AIModel
models =
    [ { defaultAIModel | modelName = "talks" }
    , { defaultAIModel | modelName = "draws", capabilities = [ AIMODELCAPABILITYIMAGEGENERATION ], provider = Just { defaultAIProvider | id = "p1", owner = Just (World.author World.ada) } }
    , { defaultAIModel
        | modelName = "paints"
        , capabilities = [ AIMODELCAPABILITYIMAGEGENERATION, AIMODELCAPABILITYIMAGEEDITING ]
        , provider = Just { defaultAIProvider | id = "p2", owner = Just (World.author World.mona) }
        , grant = Just { defaultAIProviderGrant | tokensRemaining = Conversions.int64FromInt 500 }
      }
    , { defaultAIModel
        | modelName = "sketches"
        , capabilities = [ AIMODELCAPABILITYIMAGEGENERATION ]
        , grant = Just { defaultAIProviderGrant | overage = Conversions.int64FromInt 20 }
      }
    ]


openedFor : List AIModel -> Maybe Target -> App
openedFor available target =
    let
        setup : App.Setup
        setup =
            App.setup Ada
    in
    App.openWith { setup | me = \user -> { user | aiModels = available } } "/about"
        |> App.page (Gen.Msg.About (Pages.About.fromShared Shared.NoOp))
        |> send (Open target World.mainHost)


picture : String -> MediaReference
picture id =
    World.mediaReference (World.media id World.ada "image/png")


illustrated : Post
illustrated =
    let
        post : Post
        post =
            World.post "p1" World.ada "Hello"
    in
    { post | media = [ picture "m1" ] }


failure : String -> App -> Expectation
failure text =
    panel.sees [ class "media-generator-panel-error", Selector.containing [ Selector.text text ] ]


chosen : String -> App -> Expectation
chosen text =
    panel.sees [ tag "option", Selector.selected True, Selector.containing [ Selector.text text ] ]


canGenerate : Bool -> App -> Expectation
canGenerate can =
    panel.sees [ class "media-generator-panel-generate", Selector.disabled (not can) ]


suite : Test
suite =
    describe "The Generate Media panel"
        [ test "offers the models that make pictures, whose they are and what is left of them" <|
            \_ ->
                openedFor models Nothing
                    |> Expect.all
                        [ panel.sees [ class "is-open" ]
                        , panel.shows [ "draws", "paints (500 tokens left) — via mona", "sketches (20 over budget)", "No media selected." ]
                        , panel.hides [ "talks", "via ada" ]
                        , chosen "draws"
                        ]
        , test "another can be chosen" <|
            \_ -> openedFor models Nothing |> panel.type_ "|sketches" [ class "media-generator-panel-model-select" ] |> chosen "sketches"
        , test "for a post: with its pictures, a prompt to start from, and the models that take pictures" <|
            \_ ->
                openedFor models (Just (TargetPost illustrated))
                    |> Expect.all
                        [ panel.shows [ "for Post: Hello", "paints" ]
                        , panel.hides [ "draws", "No media selected." ]
                        , panel.sees [ tag "textarea", Selector.attribute (Attributes.value "Please generate a square headline image for the following post. I've attached other media that may be useful for reference.") ]
                        ]
        , test "shows the post when its name is pressed" <|
            \_ ->
                openedFor models (Just (TargetPost illustrated))
                    |> Expect.all
                        [ panel.sees [ class "popover", class "is-closed" ]
                        , panel.click [ class "media-generator-panel-target-toggle" ] >> panel.sees [ class "popover", class "is-open" ]
                        ]
        , test "for an event: its pictures and its date's, each once" <|
            \_ ->
                let
                    occasion : Proto.Rellm.Occasion
                    occasion =
                        World.occasion "ev" "o1" (World.hours 24)
                in
                openedFor models
                    (Just
                        (TargetEvent
                            (World.event "ev" World.ada "Picnic" [] |> (\event -> { event | post = Just { illustrated | title = Just "Picnic" } }))
                            { occasion | post = Just { illustrated | media = [ picture "m1", picture "m2" ] } }
                        )
                    )
                    |> Expect.all
                        [ panel.shows [ "for Event: Picnic" ]
                        , App.state >> Result.map (.panels >> .mediaGeneratorPanel >> .media >> List.map .id) >> Expect.equal (Ok [ "m1", "m2" ])
                        ]
        , test "says when nothing can work from pictures, and what to do" <|
            \_ ->
                openedFor (List.take 2 models) (Just (TargetPost illustrated))
                    |> Expect.all [ panel.shows [ "No image-editing AI models available -- remove reference media to generate from a prompt alone instead." ], canGenerate False ]
        , test "or there is nothing at all" <|
            \_ -> openedFor [] Nothing |> Expect.all [ panel.shows [ "No AI models available." ], canGenerate False, send GenerateClicked >> failure "Choose a model." ]
        , test "other pictures are chosen from one's own, and the model follows" <|
            \_ ->
                openedFor models (Just (TargetPost illustrated))
                    |> panel.clickText "Edit Media…"
                    |> Expect.all
                        [ (App.within [ class "my-media-panel" ]).sees [ class "is-open" ]
                        , App.shared (Shared.MyMediaPanelMsg (MyMediaPanel.SaveMediaClicked [])) >> Expect.all [ panel.shows [ "draws", "No media selected." ], chosen "paints" ]
                        , App.shared (Shared.MyMediaPanelMsg MyMediaPanel.CloseClicked) >> panel.hides [ "No media selected." ]
                        ]
        , test "a model that can't work with what was chosen gives way" <|
            \_ ->
                openedFor models Nothing
                    |> panel.clickText "Edit Media…"
                    |> App.shared (Shared.MyMediaPanelMsg (MyMediaPanel.SaveMediaClicked [ picture "m1" ]))
                    |> chosen "paints"
        , test "generates, and closes when it has" <|
            \_ ->
                openedFor models Nothing
                    |> panel.type_ "A kite" [ tag "textarea" ]
                    |> panel.clickText "Generate"
                    |> Expect.all
                        [ Expect.all [ panel.shows [ "Generating…" ], canGenerate False ]
                        , send (GotGenerateResult (Ok ( Nothing, World.media "m9" World.ada "image/png" ))) >> panel.sees [ class "is-closed" ]
                        , send (GotGenerateResult (Err (World.refused "ai_tokens_exhausted")))
                            >> Expect.all [ failure "", panel.sees [ tag "textarea", Selector.attribute (Attributes.value "A kite") ], canGenerate True ]
                        ]
        , test "Cancel closes it" <|
            \_ -> openedFor models Nothing |> panel.clickText "Cancel" |> panel.sees [ class "is-closed" ]
        ]
