module SubdomainSaveTests exposing (suite)

{-| `AccountsPanel.onlyChangedSiteSettings`: a subdomain save sends only the site settings that changed, so an edit of one
part can't write back a stale copy of another (or be refused over it).
-}

import Expect
import Proto.Rellm exposing (CustomNavigationTabSet, SubdomainSettings, defaultCustomNavigationTab, defaultCustomNavigationTabSet, defaultServerColors, defaultSubdomainSettings)
import Shared.AccountsPanel as AccountsPanel
import Test exposing (Test, describe, test)


stored : SubdomainSettings
stored =
    { defaultSubdomainSettings
        | siteName = Just "Old Name"
        , siteDescription = Just "About us"
        , customTabs = Just { defaultCustomNavigationTabSet | tabs = [] }
        , siteColors = Just { defaultServerColors | primary = Just 0xFF0000 }
        , customFrontendHost = Just "example.com"
    }


suite : Test
suite =
    describe "AccountsPanel.onlyChangedSiteSettings"
        [ test "an unchanged site sends nothing" <|
            \_ ->
                AccountsPanel.onlyChangedSiteSettings stored stored
                    |> Expect.equal defaultSubdomainSettings
        , test "a rename sends only the name -- not the tabs, colors, description or domain" <|
            \_ ->
                AccountsPanel.onlyChangedSiteSettings stored { stored | siteName = Just "New Name" }
                    |> Expect.equal { defaultSubdomainSettings | siteName = Just "New Name" }
        , test "a cleared text is sent blank, which the server clears" <|
            \_ ->
                AccountsPanel.onlyChangedSiteSettings stored { stored | siteDescription = Nothing }
                    |> Expect.equal { defaultSubdomainSettings | siteDescription = Just "" }
        , test "removed colors are sent as an empty set, which the server clears" <|
            \_ ->
                AccountsPanel.onlyChangedSiteSettings stored { stored | siteColors = Nothing }
                    |> Expect.equal { defaultSubdomainSettings | siteColors = Just defaultServerColors }
        , test "changed tabs send only the tabs" <|
            \_ ->
                let
                    tabs : CustomNavigationTabSet
                    tabs =
                        { defaultCustomNavigationTabSet | tabs = [ defaultCustomNavigationTab ] }
                in
                AccountsPanel.onlyChangedSiteSettings stored { stored | customTabs = Just tabs }
                    |> Expect.equal { defaultSubdomainSettings | customTabs = Just tabs }
        ]
