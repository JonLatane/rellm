module CustomNavTests exposing (suite)

import Expect
import Proto.Rellm.NavigationTab exposing (NavigationTab(..))
import Test exposing (Test, describe, test)
import UI.CustomNav as CustomNav


suite : Test
suite =
    describe "UI.CustomNav target kinds"
        [ describe "subdomainTargetKinds (what a Rellm Subdomain's tab editor offers)"
            [ test "has no People, Market or Profile tab -- a one-user site has none of them" <|
                \_ ->
                    CustomNav.subdomainTargetKinds
                        |> List.filter (\kind -> List.member kind [ CustomNav.KindTab PEOPLETAB, CustomNav.KindTab MARKETTAB, CustomNav.KindProfile ])
                        |> Expect.equal []
            , test "keeps every other page and Custom Post" <|
                \_ ->
                    CustomNav.subdomainTargetKinds
                        |> List.sortBy CustomNav.targetKindText
                        |> Expect.equal
                            (List.sortBy CustomNav.targetKindText
                                [ CustomNav.KindTab EVENTSTAB
                                , CustomNav.KindTab POSTSTAB
                                , CustomNav.KindTab VIDEOTAB
                                , CustomNav.KindTab AUDIOTAB
                                , CustomNav.KindTab IMAGESTAB
                                , CustomNav.KindTab MEDIATAB
                                , CustomNav.KindTab ABOUTTAB
                                , CustomNav.KindPost
                                ]
                            )
            , test "is a subset of what a full server offers" <|
                \_ ->
                    CustomNav.subdomainTargetKinds
                        |> List.all (\kind -> List.member kind CustomNav.selectableTargetKinds)
                        |> Expect.equal True
            ]
        ]
