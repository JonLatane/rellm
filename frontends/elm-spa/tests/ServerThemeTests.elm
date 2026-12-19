module ServerThemeTests exposing (suite)

{-| `UI.ServerTheme` is the one definition of a server's colors; the native iOS and Android apps port it
(`frontends/ios/Sources/RellmCore/ServerTheme.swift`, `frontends/android/core/.../Theme.kt`) and run the *same* table in their own
tests (`ServerThemeParityTests`). This table is what every port is held to: change an expectation here and the two ports'
tables must change with it, or one of the three suites fails.

The `anchor` colors are the ones that matter most on screen -- `primaryAnchorColor` is the color of every link (`a { color }`),
switch and starred heart, and it is the *lighter* variant in dark mode so that it reads on the page. The `*ContrastColor`s keep a
saturated color as it is, so they are fills (`background-color-nav-contrast`), never text on the page.

-}

import Expect
import Test exposing (Test, describe, test)
import UI.ServerTheme as ServerTheme


suite : Test
suite =
    describe "UI.ServerTheme"
        [ describe "colorMetaFromArgb" (List.map metaTest metas)
        , describe "fromColorMetas" (List.map themeTest themes)
        , test "a link on a primary-filled element uses the nav color's variant that contrasts with a light/dark fill" <|
            \_ ->
                let
                    onLight : ServerTheme.ServerTheme
                    onLight =
                        ServerTheme.fromColorMetas False (ServerTheme.colorMetaFromArgb 0xFFFFD700) (ServerTheme.colorMetaFromArgb 0xFF1E3D66)

                    onDark : ServerTheme.ServerTheme
                    onDark =
                        ServerTheme.fromColorMetas False (ServerTheme.colorMetaFromArgb 0xFF1E3D66) (ServerTheme.colorMetaFromArgb 0xFF1E3D66)
                in
                Expect.equal ( onLight.linkOnPrimaryColor, onDark.linkOnPrimaryColor )
                    ( onLight.navDarkColor, onDark.navLightColor )
        ]


metaTest : { hex : String, textColor : String, darkColor : String, lightColor : String, isDark : Bool } -> Test
metaTest { hex, textColor, darkColor, lightColor, isDark } =
    test hex <|
        \_ ->
            let
                meta : ServerTheme.ColorMeta
                meta =
                    ServerTheme.colorMetaFromArgb (ServerTheme.argbFromHex hex)
            in
            Expect.equal
                ( ( meta.color, meta.textColor ), ( meta.darkColor, meta.lightColor ), meta.isDark )
                ( ( hex, textColor ), ( darkColor, lightColor ), isDark )


themeTest : { primary : String, nav : String, darkMode : Bool, expected : List ( String, String ) } -> Test
themeTest { primary, nav, darkMode, expected } =
    test (primary ++ " / " ++ nav ++ (if darkMode then " dark" else " light")) <|
        \_ ->
            let
                theme : ServerTheme.ServerTheme
                theme =
                    ServerTheme.fromColorMetas darkMode
                        (ServerTheme.colorMetaFromArgb (ServerTheme.argbFromHex primary))
                        (ServerTheme.colorMetaFromArgb (ServerTheme.argbFromHex nav))
            in
            Expect.equal
                [ ( "primaryColor", theme.primaryColor )
                , ( "primaryTextColor", theme.primaryTextColor )
                , ( "primaryDarkColor", theme.primaryDarkColor )
                , ( "primaryLightColor", theme.primaryLightColor )
                , ( "primaryBgColor", theme.primaryBgColor )
                , ( "primaryAnchorColor", theme.primaryAnchorColor )
                , ( "primaryContrastColor", theme.primaryContrastColor )
                , ( "navColor", theme.navColor )
                , ( "navTextColor", theme.navTextColor )
                , ( "navDarkColor", theme.navDarkColor )
                , ( "navLightColor", theme.navLightColor )
                , ( "navBgColor", theme.navBgColor )
                , ( "navAnchorColor", theme.navAnchorColor )
                , ( "navContrastColor", theme.navContrastColor )
                , ( "accentColor", theme.accentColor )
                , ( "accentTextColor", theme.accentTextColor )
                , ( "accentDarkColor", theme.accentDarkColor )
                , ( "accentLightColor", theme.accentLightColor )
                , ( "accentBgColor", theme.accentBgColor )
                , ( "accentAnchorColor", theme.accentAnchorColor )
                , ( "accentContrastColor", theme.accentContrastColor )
                ]
                expected


metas : List { hex : String, textColor : String, darkColor : String, lightColor : String, isDark : Bool }
metas =
    [ { hex = "#424242", textColor = "#ffffff", darkColor = "#424242", lightColor = "#898989", isDark = False }
    , { hex = "#ffffff", textColor = "#000000", darkColor = "#686868", lightColor = "#ffffff", isDark = True }
    , { hex = "#1e3d66", textColor = "#ffffff", darkColor = "#1e3d66", lightColor = "#4a98fc", isDark = False }
    , { hex = "#2e86ab", textColor = "#ffffff", darkColor = "#2e86ab", lightColor = "#37a1cd", isDark = False }
    , { hex = "#a23b72", textColor = "#ffffff", darkColor = "#a23b72", lightColor = "#ff66c5", isDark = False }
    , { hex = "#ffd700", textColor = "#000000", darkColor = "#826e00", lightColor = "#ffd700", isDark = True }
    , { hex = "#00b200", textColor = "#ffffff", darkColor = "#00b200", lightColor = "#01d601", isDark = False }
    , { hex = "#808080", textColor = "#000000", darkColor = "#666666", lightColor = "#808080", isDark = True }
    , { hex = "#000000", textColor = "#ffffff", darkColor = "#000000", lightColor = "#959595", isDark = False }
    , { hex = "#f5c542", textColor = "#000000", darkColor = "#9d7e2a", lightColor = "#f5c542", isDark = True }
    , { hex = "#7a7a7a", textColor = "#ffffff", darkColor = "#7a7a7a", lightColor = "#929292", isDark = False }
    , { hex = "#fffaf0", textColor = "#000000", darkColor = "#686662", lightColor = "#fffaf0", isDark = True }
    ]


themes : List { primary : String, nav : String, darkMode : Bool, expected : List ( String, String ) }
themes =
    [ { primary = "#1e3d66"
      , nav = "#f5c542"
      , darkMode = False
      , expected =
            [ ( "primaryColor", "#1e3d66" ),
            ( "primaryTextColor", "#ffffff" ),
            ( "primaryDarkColor", "#1e3d66" ),
            ( "primaryLightColor", "#4a98fc" ),
            ( "primaryBgColor", "#4a98fc" ),
            ( "primaryAnchorColor", "#1e3d66" ),
            ( "primaryContrastColor", "#1e3d66" ),
            ( "navColor", "#f5c542" ),
            ( "navTextColor", "#000000" ),
            ( "navDarkColor", "#9d7e2a" ),
            ( "navLightColor", "#f5c542" ),
            ( "navBgColor", "#9d7e2a" ),
            ( "navAnchorColor", "#9d7e2a" ),
            ( "navContrastColor", "#f5c542" ),
            ( "accentColor", "#f5c542" ),
            ( "accentTextColor", "#000000" ),
            ( "accentDarkColor", "#9d7e2a" ),
            ( "accentLightColor", "#f5c542" ),
            ( "accentBgColor", "#9d7e2a" ),
            ( "accentAnchorColor", "#9d7e2a" ),
            ( "accentContrastColor", "#f5c542" ) ]
      }
    , { primary = "#1e3d66"
      , nav = "#f5c542"
      , darkMode = True
      , expected =
            [ ( "primaryColor", "#1e3d66" ),
            ( "primaryTextColor", "#ffffff" ),
            ( "primaryDarkColor", "#1e3d66" ),
            ( "primaryLightColor", "#4a98fc" ),
            ( "primaryBgColor", "#1e3d66" ),
            ( "primaryAnchorColor", "#4a98fc" ),
            ( "primaryContrastColor", "#1e3d66" ),
            ( "navColor", "#f5c542" ),
            ( "navTextColor", "#000000" ),
            ( "navDarkColor", "#9d7e2a" ),
            ( "navLightColor", "#f5c542" ),
            ( "navBgColor", "#f5c542" ),
            ( "navAnchorColor", "#f5c542" ),
            ( "navContrastColor", "#f5c542" ),
            ( "accentColor", "#f5c542" ),
            ( "accentTextColor", "#000000" ),
            ( "accentDarkColor", "#9d7e2a" ),
            ( "accentLightColor", "#f5c542" ),
            ( "accentBgColor", "#f5c542" ),
            ( "accentAnchorColor", "#f5c542" ),
            ( "accentContrastColor", "#f5c542" ) ]
      }
    , { primary = "#424242"
      , nav = "#ffffff"
      , darkMode = False
      , expected =
            [ ( "primaryColor", "#424242" ),
            ( "primaryTextColor", "#ffffff" ),
            ( "primaryDarkColor", "#424242" ),
            ( "primaryLightColor", "#898989" ),
            ( "primaryBgColor", "#898989" ),
            ( "primaryAnchorColor", "#424242" ),
            ( "primaryContrastColor", "#424242" ),
            ( "navColor", "#ffffff" ),
            ( "navTextColor", "#000000" ),
            ( "navDarkColor", "#686868" ),
            ( "navLightColor", "#ffffff" ),
            ( "navBgColor", "#686868" ),
            ( "navAnchorColor", "#686868" ),
            ( "navContrastColor", "#686868" ),
            ( "accentColor", "#ffffff" ),
            ( "accentTextColor", "#000000" ),
            ( "accentDarkColor", "#686868" ),
            ( "accentLightColor", "#ffffff" ),
            ( "accentBgColor", "#686868" ),
            ( "accentAnchorColor", "#686868" ),
            ( "accentContrastColor", "#686868" ) ]
      }
    , { primary = "#424242"
      , nav = "#ffffff"
      , darkMode = True
      , expected =
            [ ( "primaryColor", "#424242" ),
            ( "primaryTextColor", "#ffffff" ),
            ( "primaryDarkColor", "#424242" ),
            ( "primaryLightColor", "#898989" ),
            ( "primaryBgColor", "#424242" ),
            ( "primaryAnchorColor", "#898989" ),
            ( "primaryContrastColor", "#898989" ),
            ( "navColor", "#ffffff" ),
            ( "navTextColor", "#000000" ),
            ( "navDarkColor", "#686868" ),
            ( "navLightColor", "#ffffff" ),
            ( "navBgColor", "#ffffff" ),
            ( "navAnchorColor", "#ffffff" ),
            ( "navContrastColor", "#ffffff" ),
            ( "accentColor", "#ffffff" ),
            ( "accentTextColor", "#000000" ),
            ( "accentDarkColor", "#686868" ),
            ( "accentLightColor", "#ffffff" ),
            ( "accentBgColor", "#ffffff" ),
            ( "accentAnchorColor", "#ffffff" ),
            ( "accentContrastColor", "#ffffff" ) ]
      }
    , { primary = "#2e86ab"
      , nav = "#a23b72"
      , darkMode = False
      , expected =
            [ ( "primaryColor", "#2e86ab" ),
            ( "primaryTextColor", "#ffffff" ),
            ( "primaryDarkColor", "#2e86ab" ),
            ( "primaryLightColor", "#37a1cd" ),
            ( "primaryBgColor", "#37a1cd" ),
            ( "primaryAnchorColor", "#2e86ab" ),
            ( "primaryContrastColor", "#2e86ab" ),
            ( "navColor", "#a23b72" ),
            ( "navTextColor", "#ffffff" ),
            ( "navDarkColor", "#a23b72" ),
            ( "navLightColor", "#ff66c5" ),
            ( "navBgColor", "#a23b72" ),
            ( "navAnchorColor", "#a23b72" ),
            ( "navContrastColor", "#a23b72" ),
            ( "accentColor", "#a23b72" ),
            ( "accentTextColor", "#ffffff" ),
            ( "accentDarkColor", "#a23b72" ),
            ( "accentLightColor", "#ff66c5" ),
            ( "accentBgColor", "#a23b72" ),
            ( "accentAnchorColor", "#a23b72" ),
            ( "accentContrastColor", "#a23b72" ) ]
      }
    , { primary = "#2e86ab"
      , nav = "#a23b72"
      , darkMode = True
      , expected =
            [ ( "primaryColor", "#2e86ab" ),
            ( "primaryTextColor", "#ffffff" ),
            ( "primaryDarkColor", "#2e86ab" ),
            ( "primaryLightColor", "#37a1cd" ),
            ( "primaryBgColor", "#2e86ab" ),
            ( "primaryAnchorColor", "#37a1cd" ),
            ( "primaryContrastColor", "#2e86ab" ),
            ( "navColor", "#a23b72" ),
            ( "navTextColor", "#ffffff" ),
            ( "navDarkColor", "#a23b72" ),
            ( "navLightColor", "#ff66c5" ),
            ( "navBgColor", "#ff66c5" ),
            ( "navAnchorColor", "#ff66c5" ),
            ( "navContrastColor", "#a23b72" ),
            ( "accentColor", "#a23b72" ),
            ( "accentTextColor", "#ffffff" ),
            ( "accentDarkColor", "#a23b72" ),
            ( "accentLightColor", "#ff66c5" ),
            ( "accentBgColor", "#ff66c5" ),
            ( "accentAnchorColor", "#ff66c5" ),
            ( "accentContrastColor", "#a23b72" ) ]
      }
    , { primary = "#ffd700"
      , nav = "#424242"
      , darkMode = False
      , expected =
            [ ( "primaryColor", "#ffd700" ),
            ( "primaryTextColor", "#000000" ),
            ( "primaryDarkColor", "#826e00" ),
            ( "primaryLightColor", "#ffd700" ),
            ( "primaryBgColor", "#ffd700" ),
            ( "primaryAnchorColor", "#826e00" ),
            ( "primaryContrastColor", "#ffd700" ),
            ( "navColor", "#424242" ),
            ( "navTextColor", "#ffffff" ),
            ( "navDarkColor", "#424242" ),
            ( "navLightColor", "#898989" ),
            ( "navBgColor", "#424242" ),
            ( "navAnchorColor", "#424242" ),
            ( "navContrastColor", "#424242" ),
            ( "accentColor", "#ffd700" ),
            ( "accentTextColor", "#000000" ),
            ( "accentDarkColor", "#826e00" ),
            ( "accentLightColor", "#ffd700" ),
            ( "accentBgColor", "#ffd700" ),
            ( "accentAnchorColor", "#826e00" ),
            ( "accentContrastColor", "#ffd700" ) ]
      }
    , { primary = "#ffd700"
      , nav = "#424242"
      , darkMode = True
      , expected =
            [ ( "primaryColor", "#ffd700" ),
            ( "primaryTextColor", "#000000" ),
            ( "primaryDarkColor", "#826e00" ),
            ( "primaryLightColor", "#ffd700" ),
            ( "primaryBgColor", "#826e00" ),
            ( "primaryAnchorColor", "#ffd700" ),
            ( "primaryContrastColor", "#ffd700" ),
            ( "navColor", "#424242" ),
            ( "navTextColor", "#ffffff" ),
            ( "navDarkColor", "#424242" ),
            ( "navLightColor", "#898989" ),
            ( "navBgColor", "#898989" ),
            ( "navAnchorColor", "#898989" ),
            ( "navContrastColor", "#898989" ),
            ( "accentColor", "#ffd700" ),
            ( "accentTextColor", "#000000" ),
            ( "accentDarkColor", "#826e00" ),
            ( "accentLightColor", "#ffd700" ),
            ( "accentBgColor", "#826e00" ),
            ( "accentAnchorColor", "#ffd700" ),
            ( "accentContrastColor", "#ffd700" ) ]
      }
    , { primary = "#00b200"
      , nav = "#fffaf0"
      , darkMode = False
      , expected =
            [ ( "primaryColor", "#00b200" ),
            ( "primaryTextColor", "#ffffff" ),
            ( "primaryDarkColor", "#00b200" ),
            ( "primaryLightColor", "#01d601" ),
            ( "primaryBgColor", "#01d601" ),
            ( "primaryAnchorColor", "#00b200" ),
            ( "primaryContrastColor", "#00b200" ),
            ( "navColor", "#fffaf0" ),
            ( "navTextColor", "#000000" ),
            ( "navDarkColor", "#686662" ),
            ( "navLightColor", "#fffaf0" ),
            ( "navBgColor", "#686662" ),
            ( "navAnchorColor", "#686662" ),
            ( "navContrastColor", "#686662" ),
            ( "accentColor", "#00b200" ),
            ( "accentTextColor", "#ffffff" ),
            ( "accentDarkColor", "#00b200" ),
            ( "accentLightColor", "#01d601" ),
            ( "accentBgColor", "#01d601" ),
            ( "accentAnchorColor", "#00b200" ),
            ( "accentContrastColor", "#00b200" ) ]
      }
    , { primary = "#00b200"
      , nav = "#fffaf0"
      , darkMode = True
      , expected =
            [ ( "primaryColor", "#00b200" ),
            ( "primaryTextColor", "#ffffff" ),
            ( "primaryDarkColor", "#00b200" ),
            ( "primaryLightColor", "#01d601" ),
            ( "primaryBgColor", "#00b200" ),
            ( "primaryAnchorColor", "#01d601" ),
            ( "primaryContrastColor", "#00b200" ),
            ( "navColor", "#fffaf0" ),
            ( "navTextColor", "#000000" ),
            ( "navDarkColor", "#686662" ),
            ( "navLightColor", "#fffaf0" ),
            ( "navBgColor", "#fffaf0" ),
            ( "navAnchorColor", "#fffaf0" ),
            ( "navContrastColor", "#fffaf0" ),
            ( "accentColor", "#00b200" ),
            ( "accentTextColor", "#ffffff" ),
            ( "accentDarkColor", "#00b200" ),
            ( "accentLightColor", "#01d601" ),
            ( "accentBgColor", "#00b200" ),
            ( "accentAnchorColor", "#01d601" ),
            ( "accentContrastColor", "#00b200" ) ]
      }
    , { primary = "#808080"
      , nav = "#000000"
      , darkMode = False
      , expected =
            [ ( "primaryColor", "#808080" ),
            ( "primaryTextColor", "#000000" ),
            ( "primaryDarkColor", "#666666" ),
            ( "primaryLightColor", "#808080" ),
            ( "primaryBgColor", "#808080" ),
            ( "primaryAnchorColor", "#666666" ),
            ( "primaryContrastColor", "#666666" ),
            ( "navColor", "#000000" ),
            ( "navTextColor", "#ffffff" ),
            ( "navDarkColor", "#000000" ),
            ( "navLightColor", "#959595" ),
            ( "navBgColor", "#000000" ),
            ( "navAnchorColor", "#000000" ),
            ( "navContrastColor", "#000000" ),
            ( "accentColor", "#000000" ),
            ( "accentTextColor", "#ffffff" ),
            ( "accentDarkColor", "#000000" ),
            ( "accentLightColor", "#959595" ),
            ( "accentBgColor", "#000000" ),
            ( "accentAnchorColor", "#000000" ),
            ( "accentContrastColor", "#000000" ) ]
      }
    , { primary = "#808080"
      , nav = "#000000"
      , darkMode = True
      , expected =
            [ ( "primaryColor", "#808080" ),
            ( "primaryTextColor", "#000000" ),
            ( "primaryDarkColor", "#666666" ),
            ( "primaryLightColor", "#808080" ),
            ( "primaryBgColor", "#666666" ),
            ( "primaryAnchorColor", "#808080" ),
            ( "primaryContrastColor", "#808080" ),
            ( "navColor", "#000000" ),
            ( "navTextColor", "#ffffff" ),
            ( "navDarkColor", "#000000" ),
            ( "navLightColor", "#959595" ),
            ( "navBgColor", "#959595" ),
            ( "navAnchorColor", "#959595" ),
            ( "navContrastColor", "#959595" ),
            ( "accentColor", "#000000" ),
            ( "accentTextColor", "#ffffff" ),
            ( "accentDarkColor", "#000000" ),
            ( "accentLightColor", "#959595" ),
            ( "accentBgColor", "#959595" ),
            ( "accentAnchorColor", "#959595" ),
            ( "accentContrastColor", "#959595" ) ]
      }
    ]
