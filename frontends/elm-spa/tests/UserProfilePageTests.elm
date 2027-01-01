module UserProfilePageTests exposing (suite)

import Components.Pages.UserProfilePage as Page
import Components.SignOut as SignOut
import Components.Users.Resolver as Resolver
import Expect
import Gen.Msg
import Grpc
import Html exposing (Attribute)
import Html.Attributes
import Http
import Json.Encode as Encode
import Pages.UsernameOrCustomTab_
import Proto.Rellm exposing (AIProvider, AIProviderGrant, BlueskyAccount, ContactMethod, FacebookPage, InstagramAccount, MarketSubscription, MastodonAccount, RefreshTokenMetadata, SubdomainSettings, SyncDestination, SyncSource, ThreadsAccount, User, XTwitterAccount, defaultAIModel, defaultAIProvider, defaultAIProviderGrant, defaultAuthor, defaultContactMethod, defaultFacebookAuthConfig, defaultFederationInfo, defaultGeminiCredentials, defaultGetAIProvidersResponse, defaultMakeMarketPurchaseResponse, defaultMarketProduct, defaultMarketSubscription, defaultOpenAICredentials, defaultRefreshTokenMetadata, defaultSubdomainSettings, defaultSyncDestination, defaultSyncSource, defaultXTwitterAuthConfig)
import Proto.Rellm.AIProvider.Provider as Provider
import Proto.Rellm.ContactConsentState exposing (ContactConsentState(..))
import Proto.Rellm.MarketSubscriptionState exposing (MarketSubscriptionState(..))
import Proto.Rellm.Moderation exposing (Moderation(..))
import Proto.Rellm.PaymentProvider exposing (PaymentProvider(..))
import Proto.Rellm.Permission exposing (Permission(..))
import Proto.Rellm.PurchasePeriod exposing (PurchasePeriod(..))
import Proto.Rellm.PurchaseType exposing (PurchaseType(..))
import Proto.Rellm.SyncDestination.Configuration as Destination
import Proto.Rellm.SyncSource.Configuration as Source
import Proto.Rellm.Visibility exposing (Visibility(..))
import Protobuf.Types.Int64 as Int64
import Shared
import Shared.AccountsPanel as AccountsPanel
import Support.App as App exposing (App)
import Support.World as World exposing (Viewer(..))
import Test exposing (Test, describe, test)
import Test.Html.Selector exposing (attribute, checked, class, text)
import Time


{-| Ada's own profile, as the server tells it to her.
-}
own : User -> App
own user =
    profileAs Ada user


profileAs : Viewer -> User -> App
profileAs viewer user =
    App.open viewer "/ada" |> loaded viewer user


loaded : Viewer -> User -> App -> App
loaded viewer user =
    send
        (Page.ResolverMsg
            (Resolver.GotUser (World.account viewer World.mainHost |> Maybe.map .userId)
                (Ok ( Nothing, { users = [ user ], hasNextPage = Nothing } ))
            )
        )


send : Page.Msg -> App -> App
send msg =
    App.page (Gen.Msg.UsernameOrCustomTab_ (Pages.UsernameOrCustomTab_.ProfileMsg msg))


sendAll : List Page.Msg -> App -> App
sendAll messages app =
    List.foldl send app messages


answer : value -> Result Grpc.Error ( Maybe AccountsPanel.Msg, value )
answer value =
    Ok ( Nothing, value )


ada : User
ada =
    World.ada


refusal : Grpc.Error
refusal =
    World.refused "not today"


contact : String -> ContactMethod
contact value =
    { defaultContactMethod | value = Just value, supportedByServer = True, consentState = CONTACTCONSENTREVOKED }


consenting : ContactMethod -> ContactMethod
consenting method =
    { method | consentState = CONTACTCONSENTGRANTED }


suite : Test
suite =
    describe "A user's profile"
        [ loading
        , simpleEdits
        , contactMethods
        , storage
        , subscriptions
        , subdomain
        , permissions
        , federatedProfiles
        , syncSources
        , syncDestinations
        , aiProviders
        , password
        , sessions
        ]


loading : Test
loading =
    describe "what each reader gets"
        [ test "a guest reads the profile but is offered no edits" <|
            \_ ->
                profileAs Guest ada
                    |> Expect.all
                        [ App.shows [ "ada", "Ada Example", "Followers", "Following" ]
                        , App.hides [ "Edit Name", "Contact Methods", "Reset Password", "Signed-In Devices" ]
                        ]
        , test "the owner may edit everything about themself" <|
            \_ ->
                own ada
                    |> App.shows [ "Edit Name", "Edit Username", "Edit Avatar", "Edit Bio", "Edit Visibility", "Contact Methods", "Reset Password", "Signed-In Devices" ]
        , test "an admin may follow, moderate and grant permissions, but sees no devices" <|
            \_ ->
                profileAs Admin ada
                    |> Expect.all
                        [ App.shows [ "Follow", "Edit Name", "Edit Permissions", "Reset Password" ]
                        , App.hides [ "Signed-In Devices" ]
                        ]
        , test "says so when there is no such user" <|
            \_ ->
                App.open Guest "/ada"
                    |> send (Page.ResolverMsg (Resolver.GotUser Nothing (Err refusal)))
                    |> App.hides [ "Ada Example", "Followers" ]
        , test "an answer meant for another account is dropped" <|
            \_ ->
                App.open Ada "/ada"
                    |> send (Page.ResolverMsg (Resolver.GotUser (Just "someone else") (Ok ( Nothing, { users = [ ada ], hasNextPage = Nothing } ))))
                    |> App.hides [ "Ada Example" ]
        , test "a reply to a request of the account used before is dropped" <|
            \_ ->
                own ada
                    |> send (Page.InActingEpoch -1 Nothing (Page.GotRealNameSaveResult (answer { ada | realName = "Old News" })))
                    |> App.hides [ "Old News" ]
        ]


{-| Name, username, avatar, visibility and moderation are edited alike: a button opens a field, the server's answer closes it
or leaves it open with what was wrong.
-}
simpleEdits : Test
simpleEdits =
    let
        edits : List { what : String, open : Page.Msg, change : List Page.Msg, save : Page.Msg, cancel : Page.Msg, result : Result Grpc.Error ( Maybe AccountsPanel.Msg, User ) -> Page.Msg, saved : User, shown : String }
        edits =
            [ { what = "name"
              , open = Page.RealNameEditClicked
              , change = [ Page.RealNameInputChanged "Countess Ada" ]
              , save = Page.RealNameSaveClicked
              , cancel = Page.RealNameCancelClicked
              , result = Page.GotRealNameSaveResult
              , saved = { ada | realName = "Countess Ada" }
              , shown = "Countess Ada"
              }
            , { what = "username"
              , open = Page.UsernameEditClicked
              , change = [ Page.UsernameInputChanged "countess" ]
              , save = Page.UsernameSaveClicked
              , cancel = Page.UsernameCancelClicked
              , result = Page.GotUsernameSaveResult
              , saved = { ada | username = "countess" }
              , shown = "countess"
              }
            , { what = "visibility"
              , open = Page.VisibilityEditClicked
              , change = [ Page.VisibilityChanged "Limited" ]
              , save = Page.VisibilitySaveClicked
              , cancel = Page.VisibilityCancelClicked
              , result = Page.GotVisibilitySaveResult
              , saved = { ada | visibility = LIMITED }
              , shown = "Limited"
              }
            , { what = "moderation"
              , open = Page.ModerationEditClicked
              , change = [ Page.ModerationChanged "Rejected" ]
              , save = Page.ModerationSaveClicked
              , cancel = Page.ModerationCancelClicked
              , result = Page.GotModerationSaveResult
              , saved = { ada | moderation = REJECTED }
              , shown = "Rejected"
              }
            , { what = "phone"
              , open = Page.PhoneEditClicked
              , change = [ Page.PhoneInputChanged "+15555550123", Page.PhoneVisibilityChanged "Global Public" ]
              , save = Page.PhoneSaveClicked
              , cancel = Page.PhoneCancelClicked
              , result = Page.GotPhoneSaveResult
              , saved = { ada | phone = Just (contact "tel:+15555550123") }
              , shown = "+15555550123"
              }
            , { what = "email"
              , open = Page.EmailEditClicked
              , change = [ Page.EmailInputChanged "ada@example.com", Page.EmailVisibilityChanged "Server Public" ]
              , save = Page.EmailSaveClicked
              , cancel = Page.EmailCancelClicked
              , result = Page.GotEmailSaveResult
              , saved = { ada | email = Just (contact "mailto:ada@example.com") }
              , shown = "ada@example.com"
              }
            ]
    in
    describe "one-field edits"
        (List.concatMap
            (\edit ->
                [ test ("a saved " ++ edit.what ++ " is shown, and its field is gone") <|
                    \_ ->
                        profileAs Admin ada
                            |> sendAll (edit.open :: edit.change ++ [ edit.save, edit.result (answer edit.saved) ])
                            |> Expect.all [ App.shows [ edit.shown ], App.lacks [ class "profile-edit-error" ], App.hides [ "Save" ] ]
                , test ("a refused " ++ edit.what ++ " stays open and says why") <|
                    \_ ->
                        profileAs Admin ada
                            |> sendAll (edit.open :: edit.change ++ [ edit.save, edit.result (Err refusal) ])
                            |> App.shows [ "not today", "Save" ]
                , test ("canceling the " ++ edit.what ++ " edit changes nothing") <|
                    \_ ->
                        profileAs Admin ada
                            |> sendAll (edit.open :: edit.change ++ [ edit.cancel ])
                            |> Expect.all [ App.hides [ "Save" ], App.shows [ "ada", "Ada Example" ] ]
                ]
            )
            edits
            ++ [ test "a username that can't be one is refused before asking the server" <|
                    \_ ->
                        own ada
                            |> sendAll [ Page.UsernameEditClicked, Page.UsernameInputChanged "a b", Page.UsernameSaveClicked ]
                            |> App.sees [ class "profile-edit-error" ]
               , test "saving the username unchanged just closes the field" <|
                    \_ ->
                        own ada
                            |> sendAll [ Page.UsernameEditClicked, Page.UsernameSaveClicked ]
                            |> App.hides [ "Save" ]
               , test "a refused avatar stays in its editor and says why" <|
                    \_ ->
                        own ada
                            |> sendAll [ Page.AvatarEditClicked, Page.AvatarRemoveClicked, Page.AvatarSaveClicked, Page.GotAvatarSaveResult (Err refusal) ]
                            |> App.shows [ "not today" ]
               , test "a saved avatar closes its editor" <|
                    \_ ->
                        own ada
                            |> sendAll [ Page.AvatarEditClicked, Page.AvatarSaveClicked, Page.GotAvatarSaveResult (answer { ada | avatar = Just (World.mediaReference (World.media "face" ada "image/png")) }) ]
                            |> Expect.all [ App.shows [ "Edit Avatar" ], App.hides [ "Save" ] ]
               , test "follow requests can be required, and a refusal says why" <|
                    \_ ->
                        own ada
                            |> sendAll [ Page.FollowModerationToggled, Page.GotFollowModerationSaveResult (Err refusal) ]
                            |> App.shows [ "not today" ]
               , test "requiring follow requests ticks the box" <|
                    \_ ->
                        own ada
                            |> sendAll [ Page.FollowModerationToggled, Page.GotFollowModerationSaveResult (answer { ada | defaultFollowModeration = PENDING }) ]
                            |> App.sees [ class "profile-follow-moderation-toggle", Test.Html.Selector.containing [ checked True ] ]
               ]
        )


contactMethods : Test
contactMethods =
    let
        withPhone : ContactMethod -> App
        withPhone phone =
            own { ada | phone = Just phone }

        phoneNumber : ContactMethod
        phoneNumber =
            contact "tel:+15555550123"
    in
    describe "contact methods"
        [ test "verifying a number needs consent to text it first" <|
            \_ ->
                withPhone phoneNumber
                    |> Expect.all [ App.shows [ "Grant SMS consent above" ], App.hides [ "Start Verification" ] ]
        , test "a texted code is asked for, and a wrong one says so" <|
            \_ ->
                withPhone (consenting phoneNumber)
                    |> sendAll
                        [ Page.StartPhoneVerificationClicked
                        , Page.GotStartPhoneVerificationResult (answer (consenting phoneNumber))
                        , Page.PhoneVerificationCodeChanged "123"
                        , Page.VerifyPhoneCodeClicked
                        , Page.GotVerifyPhoneCodeResult (Err (World.refused "incorrect_code"))
                        ]
                    |> App.shows [ "Verify", "Resend", "That code isn't right, or it has expired." ]
        , test "waiting for the code to be sent, and then checked, is said" <|
            \_ ->
                withPhone (consenting phoneNumber)
                    |> send Page.StartPhoneVerificationClicked
                    |> Expect.all
                        [ App.shows [ "Sending code…" ]
                        , sendAll
                            [ Page.GotStartPhoneVerificationResult (answer (consenting phoneNumber))
                            , Page.PhoneVerificationCodeChanged "123"
                            , Page.VerifyPhoneCodeClicked
                            ]
                            >> App.shows [ "Verifying…" ]
                        ]
        , test "a code that couldn't be sent can be asked for again" <|
            \_ ->
                withPhone (consenting phoneNumber)
                    |> sendAll [ Page.StartPhoneVerificationClicked, Page.GotStartPhoneVerificationResult (Err refusal), Page.PhoneVerificationCooldownElapsed ]
                    |> App.shows [ "not today", "Resend" ]
        , test "a verified number asks for no code" <|
            \_ ->
                withPhone (consenting phoneNumber)
                    |> sendAll
                        [ Page.StartPhoneVerificationClicked
                        , Page.GotStartPhoneVerificationResult (answer (consenting phoneNumber))
                        , Page.VerifyPhoneCodeClicked
                        , Page.GotVerifyPhoneCodeResult (answer (consenting { phoneNumber | verifiedAt = Just (World.timestamp 0) }))
                        ]
                    |> App.hides [ "Verify", "Resend", "Start Verification" ]
        , test "consent is kept with its history" <|
            \_ ->
                withPhone phoneNumber
                    |> sendAll
                        [ Page.PhoneConsentToggled
                        , Page.GotPhoneConsentSaveResult
                            (answer
                                { ada
                                    | phone =
                                        Just
                                            { phoneNumber
                                                | consentState = CONTACTCONSENTGRANTED
                                                , consentHistory =
                                                    [ { state = CONTACTCONSENTREVOKED, changedAt = Just (World.timestamp (World.days -2)) }
                                                    , { state = CONTACTCONSENTGRANTED, changedAt = Just (World.timestamp 0) }
                                                    ]
                                            }
                                }
                            )
                        , Page.PhoneHistoryToggled
                        ]
                    |> App.shows [ "I consent to be contacted via SMS", "History", "Granted", "Revoked" ]
        , test "a refused change of consent or signing in says why" <|
            \_ ->
                own { ada | phone = Just phoneNumber, email = Just (contact "mailto:ada@example.com") }
                    |> Expect.all
                        [ sendAll [ Page.PhoneSignInToggled, Page.GotPhoneConsentSaveResult (Err refusal) ] >> App.shows [ "not today" ]
                        , sendAll [ Page.EmailConsentToggled, Page.GotEmailConsentSaveResult (Err refusal) ] >> App.shows [ "not today" ]
                        , sendAll [ Page.EmailSignInToggled, Page.GotEmailConsentSaveResult (Err refusal) ] >> App.shows [ "not today" ]
                        ]
        , test "the history of an email's consent unfolds" <|
            \_ ->
                own { ada | email = Just { defaultContactMethod | value = Just "mailto:ada@example.com", consentHistory = [ { state = CONTACTCONSENTGRANTED, changedAt = Just (World.timestamp 0) } ] } }
                    |> send Page.EmailHistoryToggled
                    |> App.shows [ "ada@example.com", "contacted via email", "Granted" ]
        , test "deleting a number asks first" <|
            \_ ->
                withPhone phoneNumber
                    |> App.clickText "Delete Phone"
                    |> App.sees [ text "Cancel" ]
        , test "a deleted number or email is read again" <|
            \_ ->
                withPhone phoneNumber
                    |> send Page.PhoneEditClicked
                    |> App.shared (Shared.GotPhoneDeleteResult World.mainHost (answer { ada | phone = Nothing }))
                    |> App.hides [ "Save" ]
        ]


storage : Test
storage =
    let
        megabyte : Int
        megabyte =
            1024 * 1024

        limited : User
        limited =
            { ada | mediaStorageLimitBytes = Just (Int64.fromInts 0 (10 * megabyte)), mediaStorageBytesUsed = Int64.fromInts 0 (5 * megabyte) }
    in
    describe "media storage"
        [ test "says how much of the quota is used" <|
            \_ -> own limited |> App.shows [ "5 MB", "10 MB" ]
        , test "an admin can change the quota" <|
            \_ ->
                profileAs Admin limited
                    |> sendAll
                        [ Page.StorageQuotaExpandedToggled
                        , Page.StorageQuotaEditClicked
                        , Page.StorageQuotaPendingChanged "2"
                        , Page.StorageQuotaUnitChanged "GB"
                        , Page.StorageQuotaSaveClicked
                        , Page.GotStorageQuotaSaveResult (answer { ada | mediaStorageLimitBytes = Just (Int64.fromInts 0 (2048 * megabyte)) })
                        ]
                    |> Expect.all [ App.shows [ "Quota: 2 GB" ], App.hides [ "Unlimited" ] ]
        , test "a quota that isn't a number is refused before asking the server" <|
            \_ ->
                profileAs Admin limited
                    |> sendAll [ Page.StorageQuotaEditClicked, Page.StorageQuotaPendingChanged "lots", Page.StorageQuotaSaveClicked ]
                    |> App.shows [ "Enter a valid number." ]
        , test "the server's refusal is shown, and canceling takes it away" <|
            \_ ->
                profileAs Admin limited
                    |> sendAll [ Page.StorageQuotaEditClicked, Page.StorageQuotaUnlimitedToggled, Page.StorageQuotaSaveClicked, Page.GotStorageQuotaSaveResult (Err refusal) ]
                    |> Expect.all [ App.shows [ "not today" ], send Page.StorageQuotaCancelClicked >> App.hides [ "not today" ] ]
        , test "\"Show My Media\" opens the media panel" <|
            \_ ->
                own ada
                    |> App.clickText "Show My Media"
                    |> App.sees [ class "my-media-panel", class "is-open" ]
        ]


subscriptions : Test
subscriptions =
    let
        active : MarketSubscription
        active =
            { defaultMarketSubscription
                | id = "sub1"
                , type_ = PURCHASETYPEMEDIASTORAGE
                , period = PURCHASEPERIODMONTHLY
                , amount = 500
                , currency = 840
                , state = SUBSCRIPTIONACTIVE
                , marketProduct = Just { defaultMarketProduct | id = "product1" }
                , createdAt = Just (World.timestamp (World.days -20))
                , renewsAt = Just (World.timestamp (World.days 10))
            }

        canceled : MarketSubscription
        canceled =
            { active | state = SUBSCRIPTIONACTIVEBUTCANCELED, canceledAt = Just (World.timestamp 0) }

        with : MarketSubscription -> User
        with subscription =
            { ada | marketSubscriptions = [ subscription ] }
    in
    describe "subscriptions"
        [ test "an active one says what it costs and when it renews, and can be canceled" <|
            \_ -> own (with active) |> App.shows [ "$5", "Renews", "Cancel Subscription" ]
        , test "a canceled one can be resumed" <|
            \_ ->
                own (with active)
                    |> sendAll [ Page.CancelSubscriptionClicked active, Page.GotCancelSubscriptionResult "sub1" (answer canceled) ]
                    |> Expect.all [ App.shows [ "Canceled", "Resume Subscription" ], App.hides [ "Cancel Subscription" ] ]
        , test "waiting for the server is said" <|
            \_ ->
                own (with active)
                    |> Expect.all
                        [ send (Page.CancelSubscriptionClicked active) >> App.shows [ "Canceling…" ]
                        , sendAll [ Page.GotCancelSubscriptionResult "sub1" (answer canceled), Page.ResumeSubscriptionClicked canceled ] >> App.shows [ "Resuming…" ]
                        ]
        , test "a refusal to cancel is shown" <|
            \_ -> own (with active) |> send (Page.GotCancelSubscriptionResult "sub1" (Err refusal)) |> App.shows [ "not today" ]
        , test "a resumed one is active again" <|
            \_ ->
                own (with canceled)
                    |> send (Page.GotResumeSubscriptionResult "sub1" (answer (resumed (Just active))))
                    |> App.shows [ "Cancel Subscription" ]
        , test "one that ended meanwhile has to be bought again" <|
            \_ ->
                own (with canceled)
                    |> Expect.all
                        [ send (Page.GotResumeSubscriptionResult "sub1" (answer (resumed Nothing))) >> App.shows [ "already ended -- buy it again" ]
                        , send (Page.GotResumeSubscriptionResult "sub1" (Err refusal)) >> App.shows [ "not today" ]
                        ]
        , test "one billed by Apple is managed in the App Store" <|
            \_ ->
                own (with { active | billedBy = PAYMENTPROVIDERAPPLE })
                    |> Expect.all [ App.hides [ "Cancel Subscription" ], App.sees [ text "App Store" ] ]
        , test "an admin can cancel someone's subscription but never resume it" <|
            \_ ->
                Expect.all
                    [ \_ -> profileAs Admin (with active) |> App.shows [ "Cancel Subscription" ]
                    , \_ -> profileAs Admin (with canceled) |> App.hides [ "Resume Subscription", "Fulfillment messages" ]
                    ]
                    ()
        ]


resumed : Maybe MarketSubscription -> Proto.Rellm.MakeMarketPurchaseResponse
resumed subscription =
    { defaultMakeMarketPurchaseResponse | resumedSubscription = subscription }


subdomain : Test
subdomain =
    let
        with : SubdomainSettings -> User
        with settings =
            { ada | subdomain = Just { settings = Just settings, enabled = True, subscribed = True, grantedByAdmin = False } }

        labeled : SubdomainSettings
        labeled =
            { defaultSubdomainSettings | subdomain = "ada" }

        pending : SubdomainSettings
        pending =
            { labeled | customFrontendHost = Just "ada.example", customFrontendHostVerified = Just False, customFrontendHostChallenge = Just "proof-123" }
    in
    describe "the subdomain"
        [ test "its address and why there is one are shown" <|
            \_ -> own (with labeled) |> App.shows [ "Address: ada.rellm.test", "Enabled by a subscription", "Share Content From Friends" ]
        , test "an unproven domain shows the DNS record that proves it" <|
            \_ -> own (with pending) |> App.shows [ "_rellm-challenge.ada.example", "proof-123", "Check Again" ]
        , test "a proven one says it serves the site" <|
            \_ ->
                own (with labeled)
                    |> sendAll
                        [ Page.SubdomainExpandedToggled
                        , Page.SubdomainHostChanged "ada.example"
                        , Page.SaveSubdomainHostClicked "ada.example"
                        , Page.GotSubdomainResult
                            (answer { settings = Just { pending | customFrontendHostVerified = Just True }, enabled = True, subscribed = True, grantedByAdmin = True })
                        ]
                    |> App.shows [ "ada.example is verified and serving your site.", "Enabled by a subscription and by an admin" ]
        , test "a refusal is shown" <|
            \_ ->
                own (with labeled)
                    |> sendAll [ Page.SaveSubdomainSettingsClicked labeled, Page.GotSubdomainResult (Err refusal) ]
                    |> App.shows [ "not today" ]
        , test "only an admin is offered to give or take it" <|
            \_ ->
                Expect.all
                    [ \_ -> own (with pending) |> App.hides [ "Enable Subdomain (No Subscription Needed)" ]
                    , \_ -> profileAs Admin (with pending) |> App.shows [ "Enable Subdomain (No Subscription Needed)", "ada.example (not verified yet)" ]
                    , \_ ->
                        profileAs Admin { ada | subdomain = Just { settings = Nothing, enabled = False, subscribed = False, grantedByAdmin = False } }
                            |> sendAll [ Page.SetUserSubdomainClicked True, Page.GotSubdomainResult (answer { settings = Just labeled, enabled = True, subscribed = False, grantedByAdmin = True }) ]
                            |> App.shows [ "Enabled by an admin", "Withdraw Admin-Enabled Subdomain", "Custom frontend host: None" ]
                    ]
                    ()
        , test "nobody else sees it" <|
            \_ -> profileAs Guest (with labeled) |> App.hides [ "Address: ada.rellm.test" ]
        ]


permissions : Test
permissions =
    let
        poster : User
        poster =
            { ada | permissions = [ CREATEPOSTS ] }
    in
    describe "permissions"
        [ test "an admin can add and take permissions" <|
            \_ ->
                profileAs Admin poster
                    |> sendAll
                        [ Page.PermissionsExpandedToggled
                        , Page.PermissionsEditClicked
                        , Page.PermissionRemoveClicked CREATEPOSTS
                        , Page.PermissionAddSelectionChanged "Create Events"
                        , Page.PermissionAddClicked
                        ]
                    |> Expect.all
                        [ App.sees [ attribute (titled "Remove Create Events") ]
                        , App.lacks [ attribute (titled "Remove Create Posts") ]
                        ]
        , test "what was saved is listed, a refusal is shown" <|
            \_ ->
                profileAs Admin poster
                    |> sendAll [ Page.PermissionsEditClicked, Page.PermissionsSaveClicked ]
                    |> Expect.all
                        [ send (Page.GotPermissionsSaveResult (answer { poster | permissions = [ CREATEEVENTS ] })) >> App.shows [ "Create Events" ]
                        , send (Page.GotPermissionsSaveResult (Err refusal)) >> App.shows [ "not today" ]
                        , send Page.PermissionsCancelClicked >> Expect.all [ App.shows [ "Create Posts" ], App.hides [ "Add Permission" ] ]
                        ]
        , test "one's own are only listed" <|
            \_ -> own poster |> Expect.all [ App.shows [ "Create Posts" ], App.hides [ "Edit Permissions" ] ]
        ]


titled : String -> Attribute msg
titled =
    Html.Attributes.title


federatedProfiles : Test
federatedProfiles =
    let
        elsewhere : Proto.Rellm.FederatedAccount
        elsewhere =
            { host = World.otherHost, userId = "ada2" }

        linked : User
        linked =
            { ada | federatedProfiles = [ elsewhere ] }

        other : User
        other =
            World.user "ada2" "ada-oak"

        found : User -> Page.Msg
        found user =
            Page.GotFederatedUser "ada2@oak.test" (answer { users = [ user ], hasNextPage = Nothing })
    in
    describe "profiles on other servers"
        [ test "one that links back is trusted" <|
            \_ ->
                profileAs Guest linked
                    |> send (found { other | federatedProfiles = [ { host = World.mainHost, userId = ada.id } ] })
                    |> Expect.all [ App.shows [ "ada-oak@oak.test" ], App.sees [ attribute (titled "Both profiles link to each other") ] ]
        , test "one that doesn't is marked" <|
            \_ ->
                profileAs Guest linked
                    |> send (found other)
                    |> Expect.all [ App.shows [ "ada-oak@oak.test" ], App.sees [ attribute (titled "This profile doesn't link back") ] ]
        , test "one that can't be read is named by its ID" <|
            \_ ->
                profileAs Guest linked
                    |> send (Page.GotFederatedUser "ada2@oak.test" (Err refusal))
                    |> App.shows [ "ada2@oak.test" ]
        , test "the owner can link their other account" <|
            \_ ->
                own ada
                    |> sendAll [ Page.FederatedProfilesEditClicked ]
                    |> Expect.all
                        [ App.shows [ "Done" ]
                        , sendAll [ Page.FederatedProfileAddClicked, Page.GotFederatedProfileAddResult (Err refusal) ] >> App.shows [ "not today" ]
                        , sendAll [ Page.FederatedProfileAddClicked, Page.GotFederatedProfileAddResult (answer elsewhere) ] >> App.hides [ "not today" ]
                        , send Page.FederatedProfilesDoneClicked >> App.shows [ "Edit Federated Profiles" ]
                        ]
        , test "the owner can unlink one" <|
            \_ ->
                own linked
                    |> sendAll [ Page.FederatedProfilesEditClicked, Page.FederatedProfileRemoveClicked elsewhere ]
                    |> Expect.all
                        [ send (Page.GotFederatedProfileRemoveResult (Err refusal)) >> App.shows [ "not today" ]
                        , sendAll [ Page.GotFederatedProfileRemoveResult (answer {}), loadedMessage ada ] >> App.hides [ "ada2@oak.test" ]
                        ]
        , test "their events and posts can be left out" <|
            \_ ->
                profileAs Guest linked
                    |> sendAll [ found other, Page.FederatedFeedsToggled ]
                    |> App.shows [ "Include events and posts from federated profiles" ]
        , test "a server that isn't known yet is asked for first" <|
            \_ ->
                profileAs Guest { ada | federatedProfiles = [ { host = "elm.test", userId = "x" } ] }
                    |> send (Page.GotFederatedServer { host = "elm.test", userId = "x" } (Err refusal))
                    |> App.shows [ "x@elm.test" ]
        ]


loadedMessage : User -> Page.Msg
loadedMessage user =
    Page.ResolverMsg (Resolver.GotUser (Just ada.id) (Ok ( Nothing, { users = [ user ], hasNextPage = Nothing } )))


syncSources : Test
syncSources =
    let
        calendar : SyncSource
        calendar =
            { defaultSyncSource
                | id = "source1"
                , configuration = Just (Source.IcsSubscriptionUrl "https://club.example/events/?ical=1")
                , syncIntervalSeconds = Int64.fromInts 0 3600
                , eventCount = Int64.fromInts 0 2
                , occasionCount = Int64.fromInts 0 5
            }

        feed : SyncSource
        feed =
            { defaultSyncSource | id = "source2", configuration = Just (Source.RssSubscriptionUrl "https://club.example/rss"), lastSyncedAt = Just (World.timestamp 0) }

        mine : () -> App
        mine () =
            own { ada | syncSources = [ calendar, feed ] }
    in
    describe "sync sources"
        [ test "each says what it is and when it was last read" <|
            \_ -> mine () |> App.shows [ "iCal", "RSS", "Last synced: Never", "Refresh", "Delete" ]
        , test "a changed one is saved, not refreshed" <|
            \_ ->
                mine ()
                    |> sendAll [ Page.SyncSourceRowUrlChanged feed "https://club.example/new", Page.SyncSourceRowIntervalChanged feed 60 ]
                    |> App.clickText "Save"
                    |> Expect.all
                        [ App.shows [ "Saving…" ]
                        , send (Page.GotSyncSourceRowSaveResult "source2" (Err refusal)) >> App.shows [ "not today" ]
                        , send (Page.GotSyncSourceRowSaveResult "source2" (answer feed)) >> App.hides [ "Saving…" ]
                        ]
        , test "refreshing one is said" <|
            \_ -> mine () |> send (Page.SyncSourceRowRefreshClicked calendar) |> App.shows [ "Refreshing…" ]
        , test "deleting one asks first" <|
            \_ -> mine () |> send (Page.SyncSourceDeleteClicked calendar True) |> App.sees [ text "Cancel" ]
        , test "one taken over as StellarWP is saved" <|
            \_ -> mine () |> send (Page.SyncSourceRowUseStellarWpClicked calendar) |> App.shows [ "Refreshing…" ]
        , test "a new one is made from its address" <|
            \_ ->
                own ada
                    |> sendAll [ Page.SyncSourcesExpandedToggled, Page.SyncSourceAddUrlChanged "https://club.example/rss", Page.SyncSourceAddIntervalChanged 300 ]
                    |> App.type_ "rss" [ class "sync-source-kind" ]
                    |> App.clickText "Create New Source"
                    |> Expect.all
                        [ send (Page.GotSyncSourceAddResult (Err refusal)) >> App.shows [ "not today" ]
                        , sendAll [ Page.GotSyncSourceAddResult (answer feed), loadedMessage { ada | syncSources = [ feed ] } ] >> App.shows [ "Last synced: " ]
                        ]
        , test "the list can be read again" <|
            \_ ->
                mine ()
                    |> send Page.SyncSourcesRefreshClicked
                    |> Expect.all
                        [ send (Page.GotSyncSourcesRefreshResult (answer { sources = [] })) >> App.shows [ "No sync sources yet." ]
                        , send (Page.GotSyncSourcesRefreshResult (Err refusal)) >> App.shows [ "not today" ]
                        ]
        , test "nobody else can change them" <|
            \_ -> profileAs Guest { ada | syncSources = [ feed ] } |> App.hides [ "Last synced" ]
        ]


syncDestinations : Test
syncDestinations =
    let
        login : String -> List ( String, Encode.Value ) -> Encode.Value
        login provider fields =
            Encode.object (( "provider", Encode.string provider ) :: fields)

        granted : String -> Encode.Value
        granted provider =
            login provider [ ( "ok", Encode.bool True ), ( "value", Encode.string "code" ), ( "codeVerifier", Encode.string "verifier" ) ]

        denied : String -> String -> Encode.Value
        denied provider reason =
            login provider [ ( "ok", Encode.bool False ), ( "value", Encode.string reason ) ]

        linked : SyncDestination
        linked =
            { defaultSyncDestination | id = "destination1", syncedOccasionCount = Just (Int64.fromInts 0 1), configuration = Just (Destination.MastodonAccount { instanceHost = "masto.test", username = "ada", accessToken = Nothing }) }

        page : { id : String, name : String }
        page =
            { id = "page1", name = "The Club" }

        -- Ada, allowed to sync to every network, on a server set up with Facebook's and X's apps.
        everywhere : () -> App
        everywhere () =
            let
                setup : App.Setup
                setup =
                    App.setup Ada
            in
            App.openWith
                { setup
                    | me = \user -> { user | permissions = [ SYNCEVENTSTOFACEBOOK, SYNCEVENTSTOINSTAGRAM, SYNCPOSTSTOMASTODON, SYNCPOSTSTOBLUESKY, SYNCEVENTSTOTHREADS, SYNCEVENTSTOXTWITTER ] }
                    , configure =
                        \configuration ->
                            { configuration
                                | federationInfo =
                                    Just
                                        { defaultFederationInfo
                                            | facebookAuthConfig = Just { defaultFacebookAuthConfig | appId = "app1" }
                                            , xTwitterAuthConfig = Just { defaultXTwitterAuthConfig | clientId = "client1" }
                                        }
                            }
                }
                "/ada"
                |> loaded Ada { ada | syncDestinations = [ linked ] }
                |> send Page.SyncDestinationsExpandedToggled
    in
    describe "sync destinations"
        [ test "linked ones are listed with what they got, and can be unlinked" <|
            \_ ->
                everywhere ()
                    |> Expect.all
                        [ App.shows [ "ada@masto.test", "1 event synced", "Unlink Mastodon" ]
                        , App.clickText "Unlink Mastodon"
                            >> Expect.all
                                [ App.shows [ "Unlinking…" ]
                                , send (Page.GotSyncDestinationDeleteResult "destination1" (Err refusal)) >> App.shows [ "not today" ]
                                , sendAll [ Page.GotSyncDestinationDeleteResult "destination1" (answer ()), loadedMessage ada ] >> App.shows [ "No sync destinations linked yet." ]
                                ]
                        ]
        , test "each network's destination is named its own way" <|
            \_ ->
                let
                    of_ : Int -> Destination.Configuration FacebookPage InstagramAccount MastodonAccount BlueskyAccount XTwitterAccount ThreadsAccount -> SyncDestination
                    of_ id configuration =
                        { defaultSyncDestination | id = String.fromInt id, configuration = Just configuration }
                in
                own
                    { ada
                        | syncDestinations =
                            List.indexedMap of_
                                [ Destination.FacebookPage { pageId = "1", pageName = "The Club", shortLivedUserAccessToken = Nothing }
                                , Destination.InstagramAccount { instagramBusinessAccountId = "1", username = "ada-insta", pageId = "1", shortLivedUserAccessToken = Nothing }
                                , Destination.BlueskyAccount { handle = "ada.bsky.test", did = "", appPassword = Nothing }
                                , Destination.XTwitterAccount { username = "ada-x", xUserId = "", authorizationCode = Nothing, codeVerifier = Nothing }
                                , Destination.ThreadsAccount { threadsUserId = "", username = "ada-threads", authorizationCode = Nothing }
                                ]
                                ++ [ defaultSyncDestination ]
                    }
                    |> App.shows [ "The Club", "Unlink Facebook Page", "@ada-insta", "Unlink Instagram", "ada.bsky.test", "Unlink Bluesky", "@ada-x", "Unlink X (Twitter)", "@ada-threads", "Unlink Threads", "Unlink Sync Destination" ]
        , test "a Facebook Page is chosen after signing in there" <|
            \_ ->
                everywhere ()
                    |> App.clickText "Sign in to Facebook Page"
                    |> Expect.all
                        [ App.shows [ "Waiting for Facebook" ]
                        , send (Page.GotFacebookLoginResult (granted "threads")) >> App.shows [ "Waiting for Facebook" ]
                        , send (Page.GotFacebookLoginResult (denied "facebook" "cancelled")) >> App.hides [ "Waiting for Facebook" ]
                        , send (Page.GotFacebookLoginResult (denied "facebook" "popup blocked")) >> App.shows [ "popup blocked" ]
                        , send (Page.GotFacebookLoginResult (granted "facebook"))
                            >> Expect.all
                                [ App.shows [ "Loading your Facebook Pages" ]
                                , send (Page.GotFacebookPagesResult (Ok [])) >> App.shows [ "doesn't manage any Pages" ]
                                , send (Page.GotFacebookPagesResult (Err Http.NetworkError)) >> App.shows [ "Couldn't load your Facebook Pages." ]
                                , send (Page.GotFacebookPagesResult (Ok [ page ]))
                                    >> App.clickText "The Club"
                                    >> Expect.all
                                        [ App.shows [ "Linking The Club for Facebook" ]
                                        , send (Page.GotFacebookLinkResult (Err refusal)) >> App.shows [ "not today" ]
                                        , send (Page.GotFacebookLinkResult (answer linked)) >> App.hides [ "Linking The Club" ]
                                        ]
                                ]
                        ]
        , test "an Instagram account is linked through its Page" <|
            \_ ->
                everywhere ()
                    |> App.clickText "Sign in to Instagram"
                    |> sendAll [ Page.GotFacebookLoginResult (granted "facebook"), Page.GotFacebookPagesResult (Ok [ page ]), Page.FacebookPageChosen page ]
                    |> App.shows [ "Linking The Club for Instagram" ]
        , test "Mastodon is linked with an access token" <|
            \_ ->
                everywhere ()
                    |> App.clickText "Connect Mastodon"
                    |> sendAll [ Page.MastodonInstanceHostChanged "masto.test", Page.MastodonAccessTokenChanged "token" ]
                    |> Expect.all
                        [ App.sees [ attribute (Html.Attributes.value "masto.test") ]
                        , send Page.MastodonConnectCancelled >> App.shows [ "Connect Mastodon" ]
                        , sendAll [ Page.MastodonConnectSubmitted, Page.GotMastodonLinkResult (Err refusal) ] >> App.shows [ "not today" ]
                        , sendAll [ Page.MastodonConnectSubmitted, Page.GotMastodonLinkResult (answer linked) ] >> App.shows [ "Connect Mastodon" ]
                        ]
        , test "Bluesky is linked with an app password" <|
            \_ ->
                everywhere ()
                    |> App.clickText "Connect Bluesky"
                    |> sendAll [ Page.BlueskyHandleChanged "ada.bsky.test", Page.BlueskyAppPasswordChanged "app-password" ]
                    |> Expect.all
                        [ App.sees [ attribute (Html.Attributes.value "ada.bsky.test") ]
                        , send Page.BlueskyConnectCancelled >> App.shows [ "Connect Bluesky" ]
                        , sendAll [ Page.BlueskyConnectSubmitted, Page.GotBlueskyLinkResult (Err refusal) ] >> App.shows [ "not today" ]
                        , sendAll [ Page.BlueskyConnectSubmitted, Page.GotBlueskyLinkResult (answer linked) ] >> App.shows [ "Connect Bluesky" ]
                        ]
        , test "Threads and X are linked by signing in there" <|
            \_ ->
                everywhere ()
                    |> Expect.all
                        [ App.clickText "Connect Threads"
                            >> Expect.all
                                [ send (Page.GotThreadsLoginResult (denied "threads" "no luck")) >> App.shows [ "no luck" ]
                                , send (Page.GotThreadsLoginResult (denied "threads" "cancelled")) >> App.shows [ "Connect Threads" ]
                                , sendAll [ Page.GotThreadsLoginResult (granted "threads"), Page.GotThreadsLinkResult (Err refusal) ] >> App.shows [ "not today" ]
                                , sendAll [ Page.GotThreadsLoginResult (granted "threads"), Page.GotThreadsLinkResult (answer linked) ] >> App.shows [ "Connect Threads" ]
                                ]
                        , App.clickText "Connect X (Twitter)"
                            >> Expect.all
                                [ send (Page.GotXTwitterLoginResult (denied "x_twitter" "no luck")) >> App.shows [ "no luck" ]
                                , send (Page.GotXTwitterLoginResult (denied "x_twitter" "cancelled")) >> App.shows [ "Connect X (Twitter)" ]
                                , send (Page.GotXTwitterLoginResult (login "x_twitter" [ ( "ok", Encode.bool True ), ( "value", Encode.string "code" ) ])) >> App.shows [ "didn't return a PKCE code verifier" ]
                                , sendAll [ Page.GotXTwitterLoginResult (granted "x_twitter"), Page.GotXTwitterLinkResult (Err refusal) ] >> App.shows [ "not today" ]
                                , sendAll [ Page.GotXTwitterLoginResult (granted "x_twitter"), Page.GotXTwitterLinkResult (answer linked) ] >> App.shows [ "Connect X (Twitter)" ]
                                ]
                        ]
        ]


aiProviders : Test
aiProviders =
    let
        grant : AIProviderGrant
        grant =
            { defaultAIProviderGrant | aiProviderId = "ai1", aiModelGrantee = Just { defaultAuthor | userId = "mona1", username = Just "mona" }, modelNames = [ "nano" ], tokensRemaining = Int64.fromInts 0 100, overage = Int64.fromInts 0 5 }

        provider : AIProvider
        provider =
            { defaultAIProvider | id = "ai1", name = "My Gemini", owner = Just { defaultAuthor | userId = ada.id, username = Just "ada" }, grants = [ grant ], provider = Just (Provider.GeminiCredentials defaultGeminiCredentials) }

        open : AIProvider
        open =
            { provider | id = "ai2", name = "My OpenAI", grants = [], provider = Just (Provider.OpenaiCredentials defaultOpenAICredentials) }

        models : List Proto.Rellm.AIModel
        models =
            [ { defaultAIModel | modelName = "nano", provider = Just provider }
            , { defaultAIModel | modelName = "gpt", provider = Just open }
            ]

        mine : () -> App
        mine () =
            own { ada | aiModels = models }
    in
    describe "AI providers"
        [ test "one's own are listed, without their keys" <|
            \_ -> mine () |> App.shows [ "My Gemini", "1 grant", "My OpenAI", "0 grants", "API Key: Never shown" ]
        , test "one can be renamed" <|
            \_ ->
                mine ()
                    |> sendAll [ Page.AIProviderRowNameChanged provider "Better", Page.AIProviderRowApiKeyChanged provider "key" ]
                    |> Expect.all
                        [ App.sees [ attribute (Html.Attributes.value "Better") ]
                        , send (Page.AIProviderRowCancelClicked provider) >> App.shows [ "My Gemini" ]
                        , send (Page.AIProviderRowSaveClicked provider) >> App.shows [ "Saving…" ]
                        , sendAll [ Page.AIProviderRowSaveClicked provider, Page.GotAIProviderRowSaveResult "ai1" (Err refusal) ] >> App.shows [ "not today" ]
                        , sendAll [ Page.AIProviderRowSaveClicked provider, Page.GotAIProviderRowSaveResult "ai1" (answer provider) ] >> App.shows [ "My Gemini" ]
                        ]
        , test "a new key of any kind may be saved" <|
            \_ ->
                mine ()
                    |> sendAll [ Page.AIProviderRowApiKeyChanged open "key", Page.AIProviderRowSaveClicked open ]
                    |> App.shows [ "Saving…" ]
        , test "one can be deleted" <|
            \_ ->
                mine ()
                    |> send (Page.AIProviderDeleteClicked open)
                    |> Expect.all
                        [ App.shows [ "Deleting…" ]
                        , send (Page.GotAIProviderDeleteResult "ai2" (Err refusal)) >> App.shows [ "not today" ]
                        , send (Page.GotAIProviderDeleteResult "ai2" (answer ())) >> App.hides [ "Deleting…" ]
                        ]
        , test "access to one's own can be granted, changed and taken back" <|
            \_ ->
                mine ()
                    |> send (Page.AIProviderGrantsToggled "ai1")
                    |> Expect.all
                        [ App.shows [ "mona", "Models: nano", "100 tokens remaining (5 over budget)", "Grant Access" ]
                        , send (Page.AIProviderGrantsToggled "ai1") >> App.hides [ "Grant Access" ]
                        , send (Page.AIProviderGrantEditClicked provider grant) >> App.sees [ class "ai-model-provider-grant-tokens", attribute (Html.Attributes.value "100") ]
                        , sendAll [ Page.AIProviderGrantUserIdChanged "ai1" "bob1", Page.AIProviderGrantTokensChanged "ai1" "50", Page.AIProviderGrantModelNamesChanged "ai1" "a, b", Page.AIProviderGrantClicked provider ]
                            >> Expect.all
                                [ App.shows [ "Granting…" ]
                                , send (Page.GotAIProviderGrantResult "ai1" (Err refusal)) >> App.shows [ "not today" ]
                                , send (Page.GotAIProviderGrantResult "ai1" (answer grant)) >> App.hides [ "Granting…" ]
                                ]
                        , send (Page.AIProviderRevokeClicked provider grant)
                            >> Expect.all
                                [ App.shows [ "Revoking…" ]
                                , send (Page.GotAIProviderRevokeResult "ai1:mona1" (answer ())) >> App.shows [ "Edit Grant" ]
                                ]
                        ]
        , test "the button to add one names the kind chosen" <|
            \_ ->
                own ada
                    |> sendAll [ Page.AIProvidersExpandedToggled, Page.AIProviderAddNameChanged "New", Page.AIProviderAddApiKeyChanged "key" ]
                    |> Expect.all
                        [ App.shows [ "Add Gemini Provider" ]
                        , send (Page.AIProviderAddProviderTypeChanged "openai") >> App.clickText "Add OpenAI Provider" >> send (Page.GotAIProviderAddResult (Err refusal)) >> App.shows [ "not today" ]
                        , sendAll [ Page.AIProviderAddProviderTypeChanged "digitalocean", Page.AIProviderAddClicked, Page.GotAIProviderAddResult (answer provider) ] >> App.shows [ "Add Gemini Provider" ]
                        ]
        , test "the list can be read again" <|
            \_ ->
                mine ()
                    |> sendAll [ Page.AIProviderGrantsSectionToggled, Page.AIProvidersRefreshClicked ]
                    |> Expect.all
                        [ send (Page.GotAIProvidersRefreshResult (answer { defaultGetAIProvidersResponse | aiModels = [] })) >> App.shows [ "No AI model providers yet." ]
                        , send (Page.GotAIProvidersRefreshResult (Err refusal)) >> App.shows [ "not today" ]
                        ]
        , test "models someone else shares are listed as access" <|
            \_ ->
                own { ada | aiModels = [ { defaultAIModel | modelName = "nano", grant = Just { grant | aiModelGrantee = Just { defaultAuthor | userId = ada.id, username = Just "ada" } }, provider = Just { provider | owner = Just { defaultAuthor | userId = "mona1" }, name = "Mona's" } } ] }
                    |> App.shows [ "Mona's", "100 tokens remaining" ]
        ]


password : Test
password =
    describe "changing the password"
        [ test "takes the current one where there is one" <|
            \_ ->
                own { ada | hasPassword = True }
                    |> sendAll [ Page.PasswordResetEditClicked, Page.PasswordResetInputChanged "new secret", Page.PasswordResetCurrentInputChanged "old secret", Page.PasswordResetSaveClicked ]
                    |> Expect.all
                        [ App.shows [ "Setting…" ]
                        , send (Page.GotPasswordResetSaveResult (Err (World.refused "incorrect_current_password"))) >> App.shows [ "That isn't your current password." ]
                        , send (Page.GotPasswordResetSaveResult (answer {})) >> App.lacks [ attribute (Html.Attributes.value "new secret") ]
                        ]
        , test "a first password is confirmed with a code" <|
            \_ ->
                own { ada | hasPassword = False }
                    |> sendAll
                        [ Page.PasswordResetEditClicked
                        , Page.PasswordResetInputChanged "secret"
                        , Page.PasswordResetSaveClicked
                        , Page.GotPasswordResetSaveResult (Err (World.refused "verification_required"))
                        , Page.PasswordResetCodeInputChanged "123456"
                        ]
                    |> Expect.all
                        [ App.shows [ "we sent a code to this account's verified phone number or email" ]
                        , App.sees [ attribute (Html.Attributes.placeholder "Code We Sent You"), attribute (Html.Attributes.value "123456") ]
                        , send Page.PasswordResetCancelClicked >> App.hides [ "we sent a code" ]
                        ]
        , test "deleting the account asks first" <|
            \_ -> own ada |> App.clickText "Delete User" |> App.sees [ text "Cancel" ]
        ]


sessions : Test
sessions =
    let
        session : Int -> String -> Int -> RefreshTokenMetadata
        session id name activeAgo =
            { defaultRefreshTokenMetadata | id = Int64.fromInts 0 id, deviceName = Just name, isThisDevice = id == 1, createdAt = Just (World.timestamp (World.days -90)), lastActiveAt = Just (World.timestamp -activeAgo) }

        listed : () -> App
        listed () =
            own ada
                |> sendAll
                    [ Page.SessionsExpandedToggled
                    , Page.GotSessions (answer { tokens = [ session 1 "Firefox" 0, session 2 "Safari" (World.hours 1), session 3 "Old Phone" (World.days 60) ], now = Time.millisToPosix World.now })
                    ]
    in
    describe "signed-in devices"
        [ test "lists this device and the others" <|
            \_ -> listed () |> App.shows [ "Firefox", "This device", "Safari", "Old Phone", SignOut.everywhereElseLabel, SignOut.inactiveLabel ]
        , test "signing one out asks first, and only then does it" <|
            \_ ->
                listed ()
                    |> App.clickText SignOut.everywhereElseLabel
                    |> Expect.all
                        [ App.sees [ text "ada@rellm.test" ]
                        , App.shared (Shared.SessionSignOutConfirmed { cardKey = "rellm.test/ada1", account = "ada@rellm.test", sessions = SignOut.EverywhereElse })
                            >> App.sees [ class "profile-sessions-sign-out", Test.Html.Selector.disabled True ]
                        ]
        , test "sessions that can't be read can be asked for again" <|
            \_ ->
                own ada
                    |> sendAll [ Page.SessionsExpandedToggled, Page.GotSessions (Err refusal) ]
                    |> Expect.all
                        [ App.shows [ "not today" ]
                        , send Page.SessionsRetryClicked >> App.hides [ "not today" ]
                        ]
        , test "a sign-out that was refused says why" <|
            \_ -> listed () |> send (Page.GotSessionSignedOut (Err refusal)) |> App.shows [ "not today" ]
        ]
