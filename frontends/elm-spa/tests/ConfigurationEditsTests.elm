module ConfigurationEditsTests exposing (suite)

{-| Saving one part of a server's configuration reads it afresh and lays just that part over it, so that nothing another admin
changed meanwhile, and no secret the server keeps to itself, is written over.
-}

import Components.Pages.ServerInformationPage.CdnTab as CdnTab
import Components.Pages.ServerInformationPage.ClusterTab as ClusterTab
import Components.Pages.ServerInformationPage.FederationTab as FederationTab
import Components.Pages.ServerInformationPage.MarketTab as MarketTab
import Components.Pages.ServerInformationPage.SettingsTab as SettingsTab exposing (FeatureSettingsSet(..), ServerPermissionsSet(..))
import Components.Pages.ServerInformationPage.SignInAndContactTab as SignInAndContactTab
import Components.Pages.ServerInformationPage.ThemeTab as ThemeTab exposing (LogoChoice(..), ServerColorField(..))
import Components.Pages.ServerInformationPage.ThemeTab.CustomTabsConfiguration as CustomTabs
import Dict
import Expect
import Proto.Rellm exposing (AppleConfig, ClusterResources, CustomNavigationTabSet, ExternalCDNConfig, FeatureSettings, FederationInfo, MarketSettings, MediaSettings, ServerConfiguration, ServerInfo, defaultAppStoreConnectConfig, defaultBlueskyServer, defaultClusterConductorState, defaultClusterResources, defaultCustomNavigationTab, defaultCustomNavigationTabSet, defaultEventSettings, defaultExternalCDNConfig, defaultFederatedServer, defaultFederationInfo, defaultMarketSettings, defaultMastodonServer, defaultMediaSettings, defaultPostSettings, defaultServerColors, defaultServerLogo, defaultStripeConfig)
import Proto.Rellm.CalendarDisplayMode exposing (CalendarDisplayMode(..))
import Proto.Rellm.ClusterResource exposing (ClusterResource(..))
import Proto.Rellm.CustomHomePage.Target as HomeTarget
import Proto.Rellm.CustomNavigationTab.Icon as Icon
import Proto.Rellm.CustomNavigationTab.Target as Target
import Proto.Rellm.DefaultPostsSort exposing (DefaultPostsSort(..))
import Proto.Rellm.Moderation exposing (Moderation(..))
import Proto.Rellm.NavigationTabStyle exposing (NavigationTabStyle(..))
import Proto.Rellm.Permission exposing (Permission(..))
import Proto.Rellm.Visibility exposing (Visibility(..))
import Protobuf.Types.Int64 as Int64
import Shared.AccountsPanel as AccountsPanel
import Shared.ByteFormat exposing (ByteUnit(..))
import Support.ServerEditor exposing (configured)
import Test exposing (Test, describe, test)
import UI.CustomNav as CustomNav
import UI.Drag


federation : FederationInfo
federation =
    { servers = [ { defaultFederatedServer | host = "elm.test" } ]
    , unsecureLocalhostFederatedAuthEnabled = Just False
    , facebookAuthConfig = Just { appId = "fb-1", appSecret = "" }
    , xTwitterAuthConfig = Just { clientId = "x-1", clientSecret = "" }
    , mastodonServers = [ { defaultMastodonServer | domain = "masto.test" } ]
    , blueskyServers = [ { defaultBlueskyServer | host = "sky.test" } ]
    }


{-| Each case starts from a server with everything set, or from one with nothing set yet.
-}
stored : ServerConfiguration
stored =
    { configured
        | federationInfo = Just federation
        , clusterResources = Just cluster
        , externalCdnConfig = Just cdn
        , marketSettings = Just market
        , stripeConfig = Just { defaultStripeConfig | stripeSecretKey = "old" }
        , appStoreConnectConfig = Just { defaultAppStoreConnectConfig | connectIssuerId = "issuer", connectKeyId = "key", connectPrivateKeySet = True }
        , webPushConfig = Just { publicVapidKey = "public", privateVapidKey = "" }
        , customTabs = Just tabs
        , postSettings = Just { defaultPostSettings | aliasSingular = Just "Note" }
        , eventSettings = Just { defaultEventSettings | aliasSingular = Just "Gig" }
        , mediaSettings = Just media
    }


bare : ServerConfiguration
bare =
    { stored
        | federationInfo = Nothing
        , clusterResources = Nothing
        , externalCdnConfig = Nothing
        , marketSettings = Nothing
        , stripeConfig = Nothing
        , appStoreConnectConfig = Nothing
        , webPushConfig = Nothing
        , customTabs = Nothing
        , mediaSettings = Nothing
    }


cluster : ClusterResources
cluster =
    { defaultClusterResources
        | namespaceId = "one"
        , conductorHost = "conductor.test"
        , conductorState = Just { defaultClusterConductorState | limits = [ { resource = [ CLUSTERRESOURCEBROWSER ], limit = [ 9 ] } ] }
    }


cdn : ExternalCDNConfig
cdn =
    { defaultExternalCDNConfig | frontendHost = "old.test", secureMedia = True, mediaIpv4Allowlist = Just "10.0.0.0/8", cdnGrpc = True }


market : MarketSettings
market =
    { defaultMarketSettings | enabled = True, stripeConfigured = True, appleConfig = Just apple }


apple : AppleConfig
apple =
    { appleEnabled = True, appleBundleId = "test.old", appleAllowSandbox = True, appleAppId = "42" }


tabs : CustomNavigationTabSet
tabs =
    { defaultCustomNavigationTabSet | tabs = [ { defaultCustomNavigationTab | path = "old" } ], tabStyle = NAVIGATIONTABTEXTONLY }


media : MediaSettings
media =
    { defaultMediaSettings | defaultUserMediaAllocationBytes = Int64.fromInts 0 7, serverMediaAllocationBytes = Int64.fromInts 0 8, serverMediaUsageBytes = Int64.fromInts 0 9 }


{-| A change, what it is made to, and what comes out.
-}
type alias Case =
    { name : String
    , apply : ServerConfiguration -> ServerConfiguration
    , from : ServerConfiguration
    , gives : ServerConfiguration
    }


cases : String -> List Case -> Test
cases name list =
    describe name (List.map (\case_ -> test case_.name (\_ -> case_.apply case_.from |> Expect.equal case_.gives)) list)


federated : String -> (ServerConfiguration -> ServerConfiguration) -> (FederationInfo -> FederationInfo) -> List Case
federated name apply change =
    [ { name = name, apply = apply, from = stored, gives = { stored | federationInfo = Just (change federation) } }
    , { name = name ++ ", the first thing set", apply = apply, from = bare, gives = { bare | federationInfo = Just (change defaultFederationInfo) } }
    ]


suite : Test
suite =
    describe "Saving one part of a server's configuration"
        [ cases "Federation" <|
            List.concat
                [ federated "its servers" (FederationTab.applyFederatedServers []) (\info -> { info | servers = [] })
                , federated "its Mastodon servers" (FederationTab.applyMastodonServers []) (\info -> { info | mastodonServers = [] })
                , federated "its Bluesky servers" (FederationTab.applyBlueskyServers []) (\info -> { info | blueskyServers = [] })
                , federated "localhost sign-ins" (FederationTab.applyUnsecureLocalhost True) (\info -> { info | unsecureLocalhostFederatedAuthEnabled = Just True })
                , federated "a Facebook app ID, with no secret (the server keeps it)" (FederationTab.applyFacebookAppId "fb-2") (\info -> { info | facebookAuthConfig = Just { appId = "fb-2", appSecret = "" } })
                , federated "a Facebook secret keeps the app ID"
                    (FederationTab.applyFacebookAppSecret "hush")
                    (\info -> { info | facebookAuthConfig = Just { appId = info.facebookAuthConfig |> Maybe.map .appId |> Maybe.withDefault "", appSecret = "hush" } })
                , federated "an X client ID, with no secret" (FederationTab.applyXTwitterClientId "x-2") (\info -> { info | xTwitterAuthConfig = Just { clientId = "x-2", clientSecret = "" } })
                , federated "an X secret keeps the client ID"
                    (FederationTab.applyXTwitterClientSecret "hush")
                    (\info -> { info | xTwitterAuthConfig = Just { clientId = info.xTwitterAuthConfig |> Maybe.map .clientId |> Maybe.withDefault "", clientSecret = "hush" } })
                ]
        , cases "Theme"
            [ { name = "a logo keeps the wide one", apply = ThemeTab.applyLogoChoice (LogoChosen "new"), from = withLogo (Just "old"), gives = withLogo (Just "new") }
            , { name = "a logo taken off", apply = ThemeTab.applyLogoChoice LogoRemoved, from = withLogo (Just "old"), gives = withLogo Nothing }
            , { name = "a logo left alone", apply = ThemeTab.applyLogoChoice LogoUnchanged, from = withLogo (Just "old"), gives = withLogo (Just "old") }
            , { name = "the primary color", apply = ThemeTab.applyColorFor PrimaryColor 7, from = withColors (Just 1) (Just 2), gives = withColors (Just 7) (Just 2) }
            , { name = "the navigation color", apply = ThemeTab.applyColorFor NavigationColor 7, from = withColors (Just 1) Nothing, gives = withColors (Just 1) (Just 7) }
            , { name = "the tabs' style keeps the tabs"
              , apply = CustomTabs.applyTabStyle NAVIGATIONTABICONONLY
              , from = stored
              , gives = { stored | customTabs = Just { tabs | tabStyle = NAVIGATIONTABICONONLY } }
              }
            , { name = "the tabs keep their style"
              , apply = CustomTabs.applyCustomTabs tabsEdit
              , from = stored
              , gives =
                    { stored
                        | customTabs =
                            Just
                                { tabs
                                    | tabs =
                                        [ { target = Just (Target.PostId "p1"), icon = Just (Icon.EmojiIcon "🎸"), title = Just "Gigs", path = "gigs" }
                                        , { target = Just (Target.PostId "p2"), icon = Just (Icon.IconMediaId "m1"), title = Nothing, path = "rules" }
                                        ]
                                    , home =
                                        Just
                                            { target = Just (HomeTarget.PostId "p3")
                                            , pinnedPostIds = [ "a", "b" ]
                                            , showEventsStrip = True
                                            , defaultEventsStripToRow = False
                                            , defaultEventsStripCalendarDisplayMode = CALENDARDISPLAYWEEK
                                            }
                                }
                    }
              }
            ]
        , cases "Cluster and CDN"
            [ { name = "the cluster keeps its limits"
              , apply = ClusterTab.applyClusterConfig { enabled = True, namespaceId = "two", conductorHost = "new.test", sharedSecret = "hush", status = idle }
              , from = stored
              , gives = { stored | clusterResources = Just { cluster | namespaceId = "two", conductorHost = "new.test", clusterSharedSecret = "hush" } }
              }
            , { name = "a cluster switched off is gone"
              , apply = ClusterTab.applyClusterConfig { enabled = False, namespaceId = "two", conductorHost = "", sharedSecret = "", status = idle }
              , from = stored
              , gives = { stored | clusterResources = Nothing }
              }
            , { name = "the limits keep the cluster"
              , apply = ClusterTab.applyLimitsConfig { browser = 1, ffmpeg = 2, imagemagick = 3, status = idle }
              , from = stored
              , gives =
                    { stored
                        | clusterResources =
                            Just
                                { cluster
                                    | conductorState =
                                        Just
                                            { defaultClusterConductorState
                                                | limits =
                                                    [ { resource = [ CLUSTERRESOURCEBROWSER ], limit = [ 1 ] }
                                                    , { resource = [ CLUSTERRESOURCEFFMPEG ], limit = [ 2 ] }
                                                    , { resource = [ CLUSTERRESOURCEIMAGEMAGICK ], limit = [ 3 ] }
                                                    ]
                                            }
                                }
                    }
              }
            , { name = "the CDN's hosts keep who may fetch media"
              , apply = CdnTab.applyCdnConfig { enabled = True, frontendHost = "new.test", backendHost = "back.test", status = idle }
              , from = stored
              , gives = { stored | externalCdnConfig = Just { cdn | frontendHost = "new.test", backendHost = "back.test" } }
              }
            , { name = "a CDN switched off is gone"
              , apply = CdnTab.applyCdnConfig { enabled = False, frontendHost = "new.test", backendHost = "", status = idle }
              , from = stored
              , gives = { stored | externalCdnConfig = Nothing }
              }
            ]
        , cases "Market"
            [ { name = "closed, with the rest as it was"
              , apply = MarketTab.applyMarketSettings { enabled = False, status = idle }
              , from = stored
              , gives = { stored | marketSettings = Just { market | enabled = False } }
              }
            , { name = "Stripe's keys"
              , apply = MarketTab.applyStripeConfig { enabled = True, publishableKey = "pk", secretKey = "sk", webhookSigningSecret = "wh", status = idle }
              , from = bare
              , gives = { bare | stripeConfig = Just { stripeEnabled = True, stripePublishableKey = "pk", stripeSecretKey = "sk", stripeWebhookSigningSecret = "wh" } }
              }
            , { name = "an App Store form nobody touched changes nothing, however old it is"
              , apply = MarketTab.applyAppleConfig appleEdit
              , from = stored
              , gives = stored
              }
            , { name = "only what was touched in it is saved"
              , apply = MarketTab.applyAppleConfig { appleEdit | bundleId = " test.new " }
              , from = stored
              , gives = { stored | marketSettings = Just { market | appleConfig = Just { apple | appleBundleId = "test.new" } } }
              }
            , { name = "a new App Store key goes with the IDs shown"
              , apply = MarketTab.applyAppleConfig { appleEdit | connectPrivateKey = " pem " }
              , from = stored
              , gives = { stored | appStoreConnectConfig = Just { defaultAppStoreConnectConfig | connectIssuerId = "stale", connectKeyId = "stale", connectPrivateKey = "pem" } }
              }
            ]
        , cases "Sign-in and contact"
            [ { name = "Telnyx"
              , apply = SignInAndContactTab.applyTelnyxConfig { enabled = True, apiKey = "a", fromNumber = "b", messagingProfileId = "c", webhookSigningKey = "d", useWebhookSigningKey = True, status = idle }
              , from = bare
              , gives = { bare | telnyxConfig = Just { telnyxEnabled = True, telnyxApiKey = "a", telnyxFromNumber = "b", telnyxMessagingProfileId = "c", telnyxWebhookSigningKey = "d", useTelnyxWebhookSigningKey = True } }
              }
            , { name = "Twilio"
              , apply = SignInAndContactTab.applyTwilioConfig { enabled = True, accountSid = "a", apiKeySid = "b", apiKeySecret = "c", fromNumber = "d", webhookSigningKey = "e", useWebhookSigningKey = False, status = idle }
              , from = bare
              , gives = { bare | twilioConfig = Just { twilioEnabled = True, twilioAccountSid = "a", twilioApiKeySid = "b", twilioApiKeySecret = "c", twilioFromNumber = "d", twilioWebhookSigningKey = "e", useTwilioWebhookSigningKey = False } }
              }
            , { name = "Bird"
              , apply = SignInAndContactTab.applyBirdConfig { enabled = False, accessKey = "a", from = "b", region = "c", webhookSigningKey = "d", useWebhookSigningKey = True, status = idle }
              , from = bare
              , gives = { bare | birdConfig = Just { birdEnabled = False, birdAccessKey = "a", birdFrom = "b", birdRegion = "c", birdWebhookSigningKey = "d", useBirdWebhookSigningKey = True } }
              }
            , { name = "a Web Push public key, with no private one (the server keeps it)"
              , apply = SignInAndContactTab.applyWebPushPublicKey "new"
              , from = stored
              , gives = { stored | webPushConfig = Just { publicVapidKey = "new", privateVapidKey = "" } }
              }
            , { name = "a private key keeps the public one"
              , apply = SignInAndContactTab.applyWebPushPrivateKey "hush"
              , from = stored
              , gives = { stored | webPushConfig = Just { publicVapidKey = "public", privateVapidKey = "hush" } }
              }
            ]
        , cases "Permissions and features"
            [ { name = "what a visitor may do", apply = SettingsTab.applyPermissionsFor AnonymousPermissions [ VIEWPOSTS ], from = stored, gives = { stored | anonymousUserPermissions = [ VIEWPOSTS ] } }
            , { name = "what a new account may do", apply = SettingsTab.applyPermissionsFor DefaultPermissions [ VIEWPOSTS ], from = stored, gives = { stored | defaultUserPermissions = [ VIEWPOSTS ] } }
            , { name = "what an account may be given", apply = SettingsTab.applyPermissionsFor BasicPermissions [ VIEWPOSTS ], from = stored, gives = { stored | basicUserPermissions = [ VIEWPOSTS ] } }
            , { name = "People", apply = SettingsTab.applyFeatureSettingsFor PeopleFeatureSettings feature, from = stored, gives = { stored | peopleSettings = Just featured } }
            , { name = "Groups", apply = SettingsTab.applyFeatureSettingsFor GroupFeatureSettings feature, from = stored, gives = { stored | groupSettings = Just featured } }
            , { name = "Posts"
              , apply = SettingsTab.applyFeatureSettingsFor PostFeatureSettings feature
              , from = stored
              , gives =
                    { stored
                        | postSettings =
                            Just
                                { visible = True
                                , defaultModeration = PENDING
                                , defaultVisibility = LIMITED
                                , aliasSingular = Just "Thing"
                                , aliasPlural = Nothing
                                , enableReplies = Just True
                                , defaultSort = DEFAULTPOSTSSORTPOPULAR
                                , unauthenticatedStarCountsEnabled = Just False
                                }
                    }
              }
            , { name = "Events"
              , apply = SettingsTab.applyFeatureSettingsFor EventFeatureSettings feature
              , from = stored
              , gives =
                    { stored
                        | eventSettings =
                            Just
                                { visible = True
                                , defaultModeration = PENDING
                                , defaultVisibility = LIMITED
                                , aliasSingular = Just "Thing"
                                , aliasPlural = Nothing
                                , enableReplies = Just True
                                , calendarLookbackDays = Just 30
                                , defaultCalendarDisplayMode = CALENDARDISPLAYWEEK
                                , showStartedOrLongEventsByDefault = True
                                }
                    }
              }
            , { name = "Media, whose server-wide limit this admin may not change"
              , apply = SettingsTab.applyFeatureSettingsFor MediaFeatureSettings feature
              , from = stored
              , gives = { stored | mediaSettings = Just mediaSaved }
              }
            , { name = "Media, whose server-wide limit this admin may change"
              , apply = SettingsTab.applyFeatureSettingsFor MediaFeatureSettings { feature | canEditServerMediaAllocation = True }
              , from = stored
              , gives = { stored | mediaSettings = Just { mediaSaved | serverMediaAllocationBytes = Int64.fromInts 0 (3 * 1024) } }
              }
            , { name = "Media, with limits that are no numbers"
              , apply = SettingsTab.applyFeatureSettingsFor MediaFeatureSettings { feature | canEditServerMediaAllocation = True, mediaAllocationText = "lots", serverMediaAllocationText = "more" }
              , from = stored
              , gives = { stored | mediaSettings = Just { mediaSaved | defaultUserMediaAllocationBytes = media.defaultUserMediaAllocationBytes } }
              }
            ]
        ]


idle : AccountsPanel.FormStatus
idle =
    AccountsPanel.Idle


withLogo : Maybe String -> ServerConfiguration
withLogo square =
    withInfo (\info -> { info | logo = Just { defaultServerLogo | squareMediaId = square, wideMediaId = Just "wide" } })


withColors : Maybe Int -> Maybe Int -> ServerConfiguration
withColors primary navigation =
    withInfo (\info -> { info | colors = Just { defaultServerColors | primary = primary, navigation = navigation, author = Just 3 } })


withInfo : (ServerInfo -> ServerInfo) -> ServerConfiguration
withInfo change =
    { stored | serverInfo = Maybe.map change stored.serverInfo }


{-| A form opened when the server's App Store settings were different.
-}
appleEdit : { enabled : Bool, bundleId : String, allowSandbox : Bool, connectIssuerId : String, connectKeyId : String, connectPrivateKey : String, opened : { enabled : Bool, bundleId : String, allowSandbox : Bool, connectIssuerId : String, connectKeyId : String }, status : AccountsPanel.FormStatus }
appleEdit =
    { enabled = False
    , bundleId = "test.stale"
    , allowSandbox = False
    , connectIssuerId = "stale"
    , connectKeyId = "stale"
    , connectPrivateKey = ""
    , opened = { enabled = False, bundleId = "test.stale", allowSandbox = False, connectIssuerId = "stale", connectKeyId = "stale" }
    , status = idle
    }


tabsEdit : CustomTabs.CustomTabsEdit
tabsEdit =
    { pending =
        [ { entryId = "tab-0", target = CustomNav.TargetPost "p1", icon = CustomNav.EmojiIcon "🎸", title = " Gigs ", path = "gigs" }
        , { entryId = "tab-1", target = CustomNav.TargetPost "p2", icon = CustomNav.MediaIcon "m1", title = "  ", path = "rules" }
        ]
    , home =
        { target = CustomNav.TargetPost "p3"
        , pinnedPostIds = []
        , showEventsStrip = True
        , defaultEventsStripToRow = False
        , defaultEventsStripCalendarDisplayMode = CALENDARDISPLAYWEEK
        }
    , pinnedPostIdsText = "a, b"
    , nextEntryId = 2
    , editingIconFor = Nothing
    , status = idle
    , itemAnimations = Dict.empty
    , moveAnimations = Dict.empty
    , targetKinds = []
    , drag = UI.Drag.init
    }


feature : SettingsTab.FeatureSettingsEdit
feature =
    { visible = True
    , moderation = PENDING
    , visibility = LIMITED
    , aliasSingular = " Thing "
    , aliasPlural = ""
    , enableReplies = True
    , calendarLookbackDays = "30"
    , calendarDisplayMode = CALENDARDISPLAYWEEK
    , showStartedOrLongEventsByDefault = True
    , defaultSort = DEFAULTPOSTSSORTPOPULAR
    , anonymousStars = False
    , licensedMediaVisibleGlobally = True
    , blockCorsAnonymousMediaAccess = True
    , hlsStreamingEnabled = True
    , generateLinkPreviewImages = False
    , preferMetadataForLinkPreviewImages = True
    , mediaAllocationText = "2"
    , mediaAllocationUnit = KB
    , serverMediaAllocationText = "3"
    , serverMediaAllocationUnit = KB
    , canEditServerMediaAllocation = False
    , serverMediaAllocationBytes = Nothing
    , serverMediaUsageBytes = Nothing
    , serverMediaUsageCalculatedAt = Nothing
    , serverObjectStorageUsageBytes = Nothing
    , serverObjectStorageUsageCalculatedAt = Nothing
    , status = idle
    }


featured : FeatureSettings
featured =
    { visible = True, defaultModeration = PENDING, defaultVisibility = LIMITED, aliasSingular = Just "Thing", aliasPlural = Nothing }


mediaSaved : MediaSettings
mediaSaved =
    { media
        | visible = True
        , defaultModeration = PENDING
        , defaultVisibility = LIMITED
        , defaultUserMediaAllocationBytes = Int64.fromInts 0 (2 * 1024)
        , blockCorsAnonymousMediaAccess = True
        , licensedMediaVisibleGlobally = True
        , hlsStreamingEnabled = True
        , disableLinkPreviewImages = True
        , preferMetadataForLinkPreviewImages = True
    }
