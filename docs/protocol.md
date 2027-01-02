# Protocol Documentation
<a name="top"></a>

## Table of Contents

- [rellm.proto](#rellm-proto)
    - [Rellm](#rellm-Rellm)
  
- [authentication.proto](#authentication-proto)
    - [AcceptPoliciesRequest](#rellm-AcceptPoliciesRequest)
    - [AccessTokenRequest](#rellm-AccessTokenRequest)
    - [AccessTokenResponse](#rellm-AccessTokenResponse)
    - [AccountSessions](#rellm-AccountSessions)
    - [CreateAccountRequest](#rellm-CreateAccountRequest)
    - [CreateThirdPartyRefreshTokenRequest](#rellm-CreateThirdPartyRefreshTokenRequest)
    - [DeleteRefreshTokensRequest](#rellm-DeleteRefreshTokensRequest)
    - [EmailLoginRequest](#rellm-EmailLoginRequest)
    - [ExpirableToken](#rellm-ExpirableToken)
    - [GetAccountSessionsRequest](#rellm-GetAccountSessionsRequest)
    - [GetAccountSessionsResponse](#rellm-GetAccountSessionsResponse)
    - [LoginRequest](#rellm-LoginRequest)
    - [RedeemSignInCodeRequest](#rellm-RedeemSignInCodeRequest)
    - [RefreshTokenMetadata](#rellm-RefreshTokenMetadata)
    - [RefreshTokenResponse](#rellm-RefreshTokenResponse)
    - [ResetPasswordRequest](#rellm-ResetPasswordRequest)
    - [SMSLoginRequest](#rellm-SMSLoginRequest)
    - [SessionPushRegistration](#rellm-SessionPushRegistration)
    - [SignInCode](#rellm-SignInCode)
    - [UpdateRefreshTokenRequest](#rellm-UpdateRefreshTokenRequest)
    - [UserRefreshTokensResponse](#rellm-UserRefreshTokensResponse)
    - [UsernamePasswordLoginRequest](#rellm-UsernamePasswordLoginRequest)
    - [VerificationChallenge](#rellm-VerificationChallenge)
  
    - [SessionPushRegistration.Channel](#rellm-SessionPushRegistration-Channel)
  
- [visibility_moderation.proto](#visibility_moderation-proto)
    - [Moderation](#rellm-Moderation)
    - [Visibility](#rellm-Visibility)
  
- [permissions.proto](#permissions-proto)
    - [Permission](#rellm-Permission)
  
- [users.proto](#users-proto)
    - [ContactConsentChange](#rellm-ContactConsentChange)
    - [ContactMethod](#rellm-ContactMethod)
    - [ContactMethodVerification](#rellm-ContactMethodVerification)
    - [Follow](#rellm-Follow)
    - [GetUsersRequest](#rellm-GetUsersRequest)
    - [GetUsersResponse](#rellm-GetUsersResponse)
    - [Membership](#rellm-Membership)
    - [PendingPolicies](#rellm-PendingPolicies)
    - [SaveSubdomainSettingsRequest](#rellm-SaveSubdomainSettingsRequest)
    - [SetUserSubdomainRequest](#rellm-SetUserSubdomainRequest)
    - [User](#rellm-User)
    - [UserSubdomain](#rellm-UserSubdomain)
    - [VerifyContactMethodRequest](#rellm-VerifyContactMethodRequest)
  
    - [ContactConsentState](#rellm-ContactConsentState)
    - [UserListingType](#rellm-UserListingType)
  
- [media.proto](#media-proto)
    - [Author](#rellm-Author)
    - [GetMediaRequest](#rellm-GetMediaRequest)
    - [GetMediaResponse](#rellm-GetMediaResponse)
    - [GetMediaStarsRequest](#rellm-GetMediaStarsRequest)
    - [GetMediaStarsResponse](#rellm-GetMediaStarsResponse)
    - [GetSavedMediaRequest](#rellm-GetSavedMediaRequest)
    - [GetSavedMediaResponse](#rellm-GetSavedMediaResponse)
    - [GetStarredMediaRequest](#rellm-GetStarredMediaRequest)
    - [GetStarredMediaResponse](#rellm-GetStarredMediaResponse)
    - [License](#rellm-License)
    - [MarkedMedia](#rellm-MarkedMedia)
    - [Media](#rellm-Media)
    - [MediaMetadata](#rellm-MediaMetadata)
    - [MediaReference](#rellm-MediaReference)
    - [MediaSize](#rellm-MediaSize)
    - [MediaStar](#rellm-MediaStar)
    - [MediaStarRequest](#rellm-MediaStarRequest)
    - [MediaStars](#rellm-MediaStars)
  
    - [MediaConversion](#rellm-MediaConversion)
  
- [messages.proto](#messages-proto)
    - [GetMessagesRequest](#rellm-GetMessagesRequest)
    - [GetMessagesResponse](#rellm-GetMessagesResponse)
    - [GetPushSubscriptionStatusRequest](#rellm-GetPushSubscriptionStatusRequest)
    - [GetPushSubscriptionStatusResponse](#rellm-GetPushSubscriptionStatusResponse)
    - [MarkMessagesReadRequest](#rellm-MarkMessagesReadRequest)
    - [MarkMessagesReadResponse](#rellm-MarkMessagesReadResponse)
    - [Message](#rellm-Message)
    - [MessageRead](#rellm-MessageRead)
    - [MessagingGroup](#rellm-MessagingGroup)
    - [PushSubscription](#rellm-PushSubscription)
    - [RegisterApnsDeviceRequest](#rellm-RegisterApnsDeviceRequest)
    - [RegisterFcmDeviceRequest](#rellm-RegisterFcmDeviceRequest)
    - [RegisterPushSubscriptionRequest](#rellm-RegisterPushSubscriptionRequest)
    - [SendMessageRequest](#rellm-SendMessageRequest)
    - [UnregisterApnsDeviceRequest](#rellm-UnregisterApnsDeviceRequest)
    - [UnregisterFcmDeviceRequest](#rellm-UnregisterFcmDeviceRequest)
    - [UnregisterPushSubscriptionRequest](#rellm-UnregisterPushSubscriptionRequest)
  
    - [ApnsEnvironment](#rellm-ApnsEnvironment)
    - [MessageListingType](#rellm-MessageListingType)
  
- [posts.proto](#posts-proto)
    - [DeletePostSyncDestinationRequest](#rellm-DeletePostSyncDestinationRequest)
    - [FederatedPostRequest](#rellm-FederatedPostRequest)
    - [FederatedPostStars](#rellm-FederatedPostStars)
    - [GetFederatedStarsRequest](#rellm-GetFederatedStarsRequest)
    - [GetFederatedStarsResponse](#rellm-GetFederatedStarsResponse)
    - [GetGroupPostsRequest](#rellm-GetGroupPostsRequest)
    - [GetGroupPostsResponse](#rellm-GetGroupPostsResponse)
    - [GetPostsRequest](#rellm-GetPostsRequest)
    - [GetPostsResponse](#rellm-GetPostsResponse)
    - [GetSavedPostsRequest](#rellm-GetSavedPostsRequest)
    - [GetSavedPostsResponse](#rellm-GetSavedPostsResponse)
    - [GetStarredPostsRequest](#rellm-GetStarredPostsRequest)
    - [GetStarredPostsResponse](#rellm-GetStarredPostsResponse)
    - [GetTagsRequest](#rellm-GetTagsRequest)
    - [GetTagsResponse](#rellm-GetTagsResponse)
    - [GroupPost](#rellm-GroupPost)
    - [MarkedPost](#rellm-MarkedPost)
    - [Post](#rellm-Post)
    - [PostStar](#rellm-PostStar)
    - [SetPostTagsRequest](#rellm-SetPostTagsRequest)
    - [SyncPostRequest](#rellm-SyncPostRequest)
    - [Tag](#rellm-Tag)
    - [UserPost](#rellm-UserPost)
  
    - [PostContext](#rellm-PostContext)
    - [PostListingType](#rellm-PostListingType)
    - [PostMediaLayout](#rellm-PostMediaLayout)
  
- [events.proto](#events-proto)
    - [AnonymousAttendee](#rellm-AnonymousAttendee)
    - [DeleteOccasionSyncDestinationRequest](#rellm-DeleteOccasionSyncDestinationRequest)
    - [Event](#rellm-Event)
    - [EventInfo](#rellm-EventInfo)
    - [GetEventsRequest](#rellm-GetEventsRequest)
    - [GetEventsResponse](#rellm-GetEventsResponse)
    - [GetRsvpsRequest](#rellm-GetRsvpsRequest)
    - [Occasion](#rellm-Occasion)
    - [OccasionInfo](#rellm-OccasionInfo)
    - [OccasionRsvpInfo](#rellm-OccasionRsvpInfo)
    - [Rsvp](#rellm-Rsvp)
    - [Rsvps](#rellm-Rsvps)
    - [SyncOccasionRequest](#rellm-SyncOccasionRequest)
    - [TimeFilter](#rellm-TimeFilter)
    - [UserAttendee](#rellm-UserAttendee)
  
    - [EventListingType](#rellm-EventListingType)
    - [RsvpStatus](#rellm-RsvpStatus)
  
- [groups.proto](#groups-proto)
    - [GetGroupsRequest](#rellm-GetGroupsRequest)
    - [GetGroupsResponse](#rellm-GetGroupsResponse)
    - [GetMembersRequest](#rellm-GetMembersRequest)
    - [GetMembersResponse](#rellm-GetMembersResponse)
    - [Group](#rellm-Group)
    - [Member](#rellm-Member)
  
    - [GroupListingType](#rellm-GroupListingType)
  
- [server_configuration.proto](#server_configuration-proto)
    - [ApnsConfig](#rellm-ApnsConfig)
    - [ApnsKey](#rellm-ApnsKey)
    - [AppStoreConnectConfig](#rellm-AppStoreConnectConfig)
    - [AppleConfig](#rellm-AppleConfig)
    - [BirdConfig](#rellm-BirdConfig)
    - [ClusterConductorState](#rellm-ClusterConductorState)
    - [ClusterResourceLimit](#rellm-ClusterResourceLimit)
    - [ClusterResourceLock](#rellm-ClusterResourceLock)
    - [ClusterResources](#rellm-ClusterResources)
    - [CustomCSSConfiguration](#rellm-CustomCSSConfiguration)
    - [CustomHomePage](#rellm-CustomHomePage)
    - [CustomNavigationTab](#rellm-CustomNavigationTab)
    - [CustomNavigationTabSet](#rellm-CustomNavigationTabSet)
    - [EmbeddingModel](#rellm-EmbeddingModel)
    - [EventSettings](#rellm-EventSettings)
    - [ExternalCDNConfig](#rellm-ExternalCDNConfig)
    - [FcmConfig](#rellm-FcmConfig)
    - [FeatureSettings](#rellm-FeatureSettings)
    - [FreeClusterResourcesRequest](#rellm-FreeClusterResourcesRequest)
    - [GetServerFailuresRequest](#rellm-GetServerFailuresRequest)
    - [GetServerFailuresResponse](#rellm-GetServerFailuresResponse)
    - [LockClusterResourcesRequest](#rellm-LockClusterResourcesRequest)
    - [LockClusterResourcesResponse](#rellm-LockClusterResourcesResponse)
    - [MailgunConfig](#rellm-MailgunConfig)
    - [MarketSettings](#rellm-MarketSettings)
    - [MediaSettings](#rellm-MediaSettings)
    - [PostSettings](#rellm-PostSettings)
    - [PostmarkConfig](#rellm-PostmarkConfig)
    - [SearchSettings](#rellm-SearchSettings)
    - [SendgridConfig](#rellm-SendgridConfig)
    - [ServerColors](#rellm-ServerColors)
    - [ServerConfiguration](#rellm-ServerConfiguration)
    - [ServerFailure](#rellm-ServerFailure)
    - [ServerInfo](#rellm-ServerInfo)
    - [ServerLogo](#rellm-ServerLogo)
    - [StalwartConfig](#rellm-StalwartConfig)
    - [StripeConfig](#rellm-StripeConfig)
    - [SubdomainSettings](#rellm-SubdomainSettings)
    - [TelnyxConfig](#rellm-TelnyxConfig)
    - [TwilioConfig](#rellm-TwilioConfig)
    - [WebPushConfig](#rellm-WebPushConfig)
  
    - [AuthenticationFeature](#rellm-AuthenticationFeature)
    - [CalendarDisplayMode](#rellm-CalendarDisplayMode)
    - [ClusterResource](#rellm-ClusterResource)
    - [ContactProtocol](#rellm-ContactProtocol)
    - [ContactVerificationAPI](#rellm-ContactVerificationAPI)
    - [DefaultPostsSort](#rellm-DefaultPostsSort)
    - [EmailVerificationAPI](#rellm-EmailVerificationAPI)
    - [NavigationTab](#rellm-NavigationTab)
    - [NavigationTabStyle](#rellm-NavigationTabStyle)
    - [PrivateUserStrategy](#rellm-PrivateUserStrategy)
    - [ServerFailureKind](#rellm-ServerFailureKind)
    - [ServerFailureSource](#rellm-ServerFailureSource)
    - [WebUserInterface](#rellm-WebUserInterface)
  
- [federation.proto](#federation-proto)
    - [BlueskyServer](#rellm-BlueskyServer)
    - [ExchangeMastodonCodeRequest](#rellm-ExchangeMastodonCodeRequest)
    - [ExchangeMastodonCodeResponse](#rellm-ExchangeMastodonCodeResponse)
    - [FacebookAuthConfig](#rellm-FacebookAuthConfig)
    - [FederatedAccount](#rellm-FederatedAccount)
    - [FederatedServer](#rellm-FederatedServer)
    - [FederationInfo](#rellm-FederationInfo)
    - [GetServiceVersionResponse](#rellm-GetServiceVersionResponse)
    - [MastodonServer](#rellm-MastodonServer)
    - [XTwitterAuthConfig](#rellm-XTwitterAuthConfig)
  
- [sync.proto](#sync-proto)
    - [BlueskyAccount](#rellm-BlueskyAccount)
    - [DeleteSyncDestinationRequest](#rellm-DeleteSyncDestinationRequest)
    - [DeleteSyncSourceRequest](#rellm-DeleteSyncSourceRequest)
    - [FacebookPage](#rellm-FacebookPage)
    - [GetSyncDestinationsResponse](#rellm-GetSyncDestinationsResponse)
    - [GetSyncSourcesResponse](#rellm-GetSyncSourcesResponse)
    - [InstagramAccount](#rellm-InstagramAccount)
    - [MastodonAccount](#rellm-MastodonAccount)
    - [SyncDestination](#rellm-SyncDestination)
    - [SyncDestinationStatus](#rellm-SyncDestinationStatus)
    - [SyncSource](#rellm-SyncSource)
    - [ThreadsAccount](#rellm-ThreadsAccount)
    - [XTwitterAccount](#rellm-XTwitterAccount)
  
    - [SyncSourceUserAgent](#rellm-SyncSourceUserAgent)
  
- [ai_providers.proto](#ai_providers-proto)
    - [AIModel](#rellm-AIModel)
    - [AIProvider](#rellm-AIProvider)
    - [AIProviderGrant](#rellm-AIProviderGrant)
    - [AnthropicCredentials](#rellm-AnthropicCredentials)
    - [DeleteAIProviderRequest](#rellm-DeleteAIProviderRequest)
    - [DigitalOceanCredentials](#rellm-DigitalOceanCredentials)
    - [GeminiCredentials](#rellm-GeminiCredentials)
    - [GenerateMediaRequest](#rellm-GenerateMediaRequest)
    - [GetAIProvidersResponse](#rellm-GetAIProvidersResponse)
    - [GrantAIProviderRequest](#rellm-GrantAIProviderRequest)
    - [OpenAICredentials](#rellm-OpenAICredentials)
    - [RevokeAIProviderRequest](#rellm-RevokeAIProviderRequest)
  
    - [AIModelCapability](#rellm-AIModelCapability)
  
- [market.proto](#market-proto)
    - [AIGrantPurchaseDetails](#rellm-AIGrantPurchaseDetails)
    - [AIGrantSubscriptionDetails](#rellm-AIGrantSubscriptionDetails)
    - [AppStoreApp](#rellm-AppStoreApp)
    - [AppleProductStatus](#rellm-AppleProductStatus)
    - [ApplePurchase](#rellm-ApplePurchase)
    - [CreateAppleProductRequest](#rellm-CreateAppleProductRequest)
    - [CreateAppleProductResponse](#rellm-CreateAppleProductResponse)
    - [FulfillmentNote](#rellm-FulfillmentNote)
    - [GetAppleProductStatusesRequest](#rellm-GetAppleProductStatusesRequest)
    - [GetAppleProductStatusesResponse](#rellm-GetAppleProductStatusesResponse)
    - [GetMarketProductsRequest](#rellm-GetMarketProductsRequest)
    - [GetMarketProductsResponse](#rellm-GetMarketProductsResponse)
    - [GetMarketSubscriptionsRequest](#rellm-GetMarketSubscriptionsRequest)
    - [GetMarketSubscriptionsResponse](#rellm-GetMarketSubscriptionsResponse)
    - [MakeMarketPurchaseRequest](#rellm-MakeMarketPurchaseRequest)
    - [MakeMarketPurchaseResponse](#rellm-MakeMarketPurchaseResponse)
    - [MarkFulfillmentNotesReadRequest](#rellm-MarkFulfillmentNotesReadRequest)
    - [MarketPayment](#rellm-MarketPayment)
    - [MarketPaymentMethod](#rellm-MarketPaymentMethod)
    - [MarketProduct](#rellm-MarketProduct)
    - [MarketPurchase](#rellm-MarketPurchase)
    - [MarketRefund](#rellm-MarketRefund)
    - [MarketRefundMethod](#rellm-MarketRefundMethod)
    - [MarketSubscription](#rellm-MarketSubscription)
    - [MediaStoragePurchaseDetails](#rellm-MediaStoragePurchaseDetails)
    - [MediaStorageSubscriptionDetails](#rellm-MediaStorageSubscriptionDetails)
    - [PermissionsAccessPurchaseDetails](#rellm-PermissionsAccessPurchaseDetails)
    - [PermissionsAccessSubscriptionDetails](#rellm-PermissionsAccessSubscriptionDetails)
    - [RedeemAppleTransactionRequest](#rellm-RedeemAppleTransactionRequest)
    - [RellmHostingPurchaseDetails](#rellm-RellmHostingPurchaseDetails)
    - [RellmHostingSubscriptionDetails](#rellm-RellmHostingSubscriptionDetails)
    - [SetUpAppStoreRequest](#rellm-SetUpAppStoreRequest)
    - [SetUpAppStoreResponse](#rellm-SetUpAppStoreResponse)
    - [SubdomainPurchaseDetails](#rellm-SubdomainPurchaseDetails)
    - [SubdomainSubscriptionDetails](#rellm-SubdomainSubscriptionDetails)
    - [SyncApplePriceRequest](#rellm-SyncApplePriceRequest)
    - [SyncApplePriceResponse](#rellm-SyncApplePriceResponse)
  
    - [FulfillmentStatus](#rellm-FulfillmentStatus)
    - [GetMarketSubscriptionsRequestType](#rellm-GetMarketSubscriptionsRequestType)
    - [MarketSubscriptionState](#rellm-MarketSubscriptionState)
    - [PaymentProvider](#rellm-PaymentProvider)
    - [PurchasePeriod](#rellm-PurchasePeriod)
    - [PurchaseType](#rellm-PurchaseType)
  
- [inbox.proto](#inbox-proto)
    - [GetInboxRequest](#rellm-GetInboxRequest)
    - [Inbox](#rellm-Inbox)
    - [InboxEvent](#rellm-InboxEvent)
    - [InboxFrame](#rellm-InboxFrame)
    - [StreamInboxRequest](#rellm-StreamInboxRequest)
  
    - [InboxEventKind](#rellm-InboxEventKind)
  
- [contact_integrations.proto](#contact_integrations-proto)
    - [ContactIntegrationsStatus](#rellm-ContactIntegrationsStatus)
    - [DmarcStatus](#rellm-DmarcStatus)
    - [EmailDomainStatus](#rellm-EmailDomainStatus)
    - [ProviderStatus](#rellm-ProviderStatus)
    - [StatusCheck](#rellm-StatusCheck)
    - [StatusMetric](#rellm-StatusMetric)
  
    - [StatusLevel](#rellm-StatusLevel)
  
- [Scalar Value Types](#scalar-value-types)



<a name="rellm-proto"></a>
<p align="right"><a href="#top">Top</a></p>

## rellm.proto


 

 

 


<a name="rellm-Rellm"></a>

### Rellm
[Jump to the gRPC API?](#grpc-api)

[Rellm](https://github.com/JonLatane/rellm) is a social media protocol with support for Users (and Follows), Media, Posts, Events, Groups, and Messages. It is designed to be federated, 
but does not require federation to be a useful next-gen forum type solution.
It is designed to be used with a variety of frontends, including web, mobile, and desktop applications. It interoperates across numerous ports, protocols, and formats, including
gRPC, HTTP, HTTPS, and ICS/iCal, and is designed to link with SMTP via Stalwart (and other SMTP servers/providers), Facebook Page APIs for post ing Events, and more.
Essentially, your server is your own customizable, self-contained social network.

Rellm is designed to be easy to run and deploy yourself with a [2 minute setup with Homebrew](#2-minute-startup-with-homebrew) and [3 minute setup on Linux](#3-minute-startup-on-linux),
[images](https://hub.docker.com/r/jonlatane/rellm/tags) on [DockerHub](https://hub.docker.com/r/jonlatane/rellm_preview_generator/tags) and deployment to your K8s clusters available via
a simple but powerful `Makefile`-based design language.

### Ports &amp; Protocols
Rellm servers interact across several ports:
* gRPC (443, or 80 on a server without TLS) - The main [Rellm gRPC API](#grpc-api), as native gRPC (e.g. `grpcurl my-site.example.com:443 list`) and gRPC-Web. It shares its ports with the website: the server tells the two apart per request.
     * Clients are expected to negotiate the gRPC host via the [`backend_host` HTTP endpoint (see below)](#http-based-client-host-negotiation-for-external-cdns) on port 80/443.
* HTTP (80, 8000, 27705), HTTPS (443) - The main Rellm HTTP API. This is used for some endpoints, including media upload/download, and for negotiating the gRPC host.
     * [Public HTTP Endpoints](#external-http-servers-80-8000-443) and the Elm [Web UI](#web-ui-paths) are served up on multiple ports:
         * Port 443 will serve up a secure HTTPS (and gRPC) server, once the server has a TLS certificate.
         * Port 80 will serve up either an unsecured set of Rellm&#39;s HTTP endpoints, or a redirect to the HTTPS/443 server if TLS is configured (`303` for pages, `308` for gRPC-Web calls).
         * Port 8000 *always* serves up an unsecured Rellm UI, in case something goes horribly wrong with 80 and 443. It should not be exposed in your load balancer/to the web (the default Traefik ingress doesn&#39;t), and the server&#39;s `--no-port-8000` flag turns it off.
     * Port 27705 is a [private, unsecured HTTP server](#internal-http-server-27705) meant for communication with other non-web facing services on your computer or in your cluster. It should not be exposed to the web.
         * Currently this just has an `/email` endpoint. It is designed for [email/SMTP support via an integration with Stalwart](https://github.com/JonLatane/rellm/tree/main/deploys/email).

#### Cross-Protocol Federation
Rellm clients can translate content from other federated protocols into the same
[`Post`](#rellm-Post)/[`Author`](#rellm-Author) shapes used everywhere else in the app --
entirely client-side, with no RPCs of their own. The server&#39;s only role is admin configuration:
[`FederationInfo`](#rellm-FederationInfo) tells clients which instances/apps are safe or
expected to pull from. There is no server-to-server proxying or bridging involved - this follows
the same &#34;the client does the merging&#34; pattern as [`FederatedServer`](#rellm-FederatedServer),
just reaching across a protocol boundary instead of a Rellm-to-Rellm one. It&#39;s also
one-directional (reading in, not posting out) - publishing a Rellm [`Post`](#rellm-Post) *to*
Mastodon or Bluesky is a separate feature, [`SyncDestination`](#rellm-SyncDestination).

##### Mastodon/ActivityPub
A client can browse any Mastodon instance&#39;s local public timeline
(`GET /api/v1/timelines/public?local=true`) with zero configuration, since it&#39;s already a public,
unauthenticated REST endpoint - no [`MastodonServer`](#rellm-MastodonServer) entry is needed
just to *read* public posts.

Connecting an actual Mastodon *account* is a heavier flow, since Mastodon has no single central
OAuth authority the way Facebook/X do - every instance is its own separate OAuth provider. A
server admin registers an app on a given instance ahead of time
(`FederationInfo.mastodon_servers`, a [`MastodonServer`](#rellm-MastodonServer) carrying that
instance&#39;s `app_id`/`app_secret`), and only then can a user on that instance complete the OAuth
popup &#43; PKCE flow to connect their own account. `MastodonServer.configured_by_default`/
`pinned_by_default` let an admin recommend a given instance be auto-browsed the first time a
client visits this server - see those fields&#39; own docs for the current relationship between the
two.

##### BlueSky/AT Protocol
AT Protocol splits &#34;a server&#34; into roles: a Personal Data Server (PDS) hosts an account&#39;s data and
handles its login, while an AppView serves the read side (feeds, threads, profiles) for the whole
network. Like Mastodon&#39;s public timelines, a client can browse public Bluesky data with no account
at all by reading from an AppView such as `public.api.bsky.app` (unauthenticated, CORS-enabled) - an
admin can recommend one via [`BlueskyServer`](#rellm-BlueskyServer) (`FederationInfo.bluesky_servers`).
What an anonymous reader can&#39;t get is anything personalized, like a home timeline.

Connecting a Bluesky *account* additionally unlocks that: a handle and an
[App Password](https://bsky.app/settings/app-passwords) (not OAuth -- AT Protocol has no per-client
app-registration step the way Mastodon/Facebook/X require), used to call
`com.atproto.server.createSession` on the account&#39;s *own* PDS (found by resolving the handle to a DID
and reading the DID document&#39;s `#atproto_pds` service - it isn&#39;t necessarily `bsky.social`) and then
the account&#39;s own `app.bsky.feed.getTimeline`. Because there&#39;s no server-side app to register,
nothing about connecting an account is admin-configurable the way a Mastodon OAuth app is. Clients
show at most one Bluesky source at a time (an AppView *or* an account), since both read the same
global network.

### API Design Notes
#### Moderation and Visibility
Rellm APIs are designed to support [`Moderation`](#rellm-Moderation) and [`Visibility`](#rellm-Visibility) controls at the level of individual entities. However, to keep things
DRY, moderation and visibility controls are only implemented for [`User`](#rellm-User)s, [`Media`](#rellm-Media), [`Group`](#rellm-Group)s, and [`Post`](#rellm-Post)s.

[`Event`](#rellm-Event)s and future [`Post`](#rellm-Post)-like types simply use the same implementation as their contained [`Post`](#rellm-Post)s. The intent here is to maximize
both shared code and implementation robustness.

#### Composition Over Inheritance
Rellm&#39;s APIs are designed using composition over inheritance. For instance, an [`Event`](#rellm-Event) contains
a [`Post`](#rellm-Post) rather than extending it. This pattern fits well all the way from the data model (very boring, safe, and normalized), 
through Rust code implementing APIs, to functional (Elm) and more-OOP client code equally well.

#### Predictable Atomicity
The use of composition over inheritance also means that Rellm APIs can be *predictably* non-atomic based on their compositional structure.
For instance, [`UpdatePost`](#grpc-api-UpdatePost) is fully atomic.

[`UpdateEvent`](#grpc-api-UpdateEvent), however, is non-atomic. Given that an [`Event`](#rellm-Event) has a [`Post`](#rellm-Post) and many [`Occasion`](#rellm-Occasion)s,
[`UpdateEvent`](#grpc-api-UpdateEvent) is implemented as a composition of four other RPCs - each independently callable and individually atomic --
run in a fixed order: [`UpdateEventDetails`](#grpc-api-UpdateEventDetails) (which itself first updates the [`Event`](#rellm-Event)&#39;s own [`Post`](#rellm-Post)
atomically, literally calling the [`UpdatePost`](#grpc-api-UpdatePost) RPC), then [`CreateNewOccasions`](#grpc-api-CreateNewOccasions),
[`UpdateOccasions`](#grpc-api-UpdateOccasions), and finally [`DeleteRemovedOccasions`](#grpc-api-DeleteRemovedOccasions).
Create must run before Delete so that a request which both drops an old [`Occasion`](#rellm-Occasion) and adds a new one never transiently
leaves the [`Event`](#rellm-Event) with zero Occasions.

Because moderation/visibility lives at the [`Post`](#rellm-Post) level, and [`UpdateEventDetails`](#grpc-api-UpdateEventDetails) runs first, this means that a developer error in the
later [`Occasion`](#rellm-Occasion)-processing steps cannot prevent visibility and moderation changes from being made in Events, even if there are errors elsewhere.
This should prove a robust pattern for any future entities intended to be shareable at a Group level with visibility and
moderation controls (for instance, `Sheet`, `SharedExpenseReport`, `SharedCalendar`, etc.). The entire architecture should promote this
approach to predictable atomicity.

### Core Types
Rellm&#39;s data model centers around a handful of top-level types, most of which carry their own
[`Visibility`](#rellm-Visibility) and [`Moderation`](#rellm-Moderation) state and can be organized into
[`Group`](#rellm-Group)s.

#### ServerConfiguration
Rellm incorporates server configuration, including fairly deep customization of the end-user UI/UX, as perhaps its *most* primitive type.
[`ServerConfiguration`](#rellm-ServerConfiguration) is unlike most of the highly-normalized, minimalist types in the Rellm protocol,
and is more like a document than a row in a database. (That said, every [`ServerConfiguration`](#rellm-ServerConfiguration) change *is* a row in a database, meaning
reverting broken configurations is easy.)

Any client using the Rellm protocol is basically expected to follow a flow of &#34;get service version, then [`ServerConfiguration`](#rellm-ServerConfiguration),
then worry about auth, then finally about retrieving anything else.&#34;

##### Server Info and Theme
[`ServerInfo`](#rellm-ServerInfo) (`server_info`) carries the server&#39;s public-facing identity: `name`,
`short_name`, `description`, `privacy_policy` and `media_policy` text shown during account creation and on the
`/about` page, a multi-size [`ServerLogo`](#rellm-ServerLogo) (separate light/dark, square/wide media IDs), a
[`ServerColors`](#rellm-ServerColors) scheme (primary/navigation accents plus author/admin/moderator name
colors), and `web_user_interface`, which is deprecated and ignored (the Elm SPA is the only web UI).

##### Custom Tabs
[`CustomNavigationTabSet`](#rellm-CustomNavigationTabSet) (`custom_tabs`) lets a server admin override the Elm
UI&#39;s default navigation. `home` (a [`CustomHomePage`](#rellm-CustomHomePage)) replaces `/` itself - a
predefined tab or a specific Post, optionally with Posts pinned above its content and/or an Events strip shown
above it; `tabs` (repeated [`CustomNavigationTab`](#rellm-CustomNavigationTab)) replaces the
`EVENTS_TAB`/`POSTS_TAB`/`PEOPLE_TAB`/`ABOUT_TAB` set entirely, each pinned to its own custom URL (`path`). Each
`CustomNavigationTab` targets either a predefined [`NavigationTab`](#rellm-NavigationTab), a Post ID, or
(path-only) a user profile, with its own emoji- or Media-backed icon and optional title override. `path` is
fully live - the Elm SPA actually routes it (`Pages.UsernameOrCustomTab_`), not just previews it - except for
the built-in `/events`, `/posts`, `/people`, and `/about` paths themselves, which stay reserved for their own
matching predefined tab and can&#39;t be remapped elsewhere.

##### Anonymous, Default, and Basic User Permission Sets
Three [`Permission`](#rellm-Permission) lists set the server&#39;s baseline access, each enforced independently of
any per-User/per-Group grants: `anonymous_user_permissions` (what a logged-out visitor may do - only the
`VIEW_*` permissions are valid here), `default_user_permissions` (what every new account starts with), and
`basic_user_permissions` (the superset a user holding `GRANT_BASIC_PERMISSIONS` may hand out to others). Granting
`GLOBAL_PUBLIC` as a feature&#39;s `default_visibility` (see `people_settings`/`group_settings`/`post_settings`/
`event_settings` below) requires the matching `PUBLISH_*_GLOBALLY` permission to actually be present in
`default_user_permissions`.

##### Federation Settings
[`FederationInfo`](#rellm-FederationInfo) (`federation_info`) is where all federation and social-sync
credentials live.

###### Other Rellm servers
`servers` (repeated [`FederatedServer`](#rellm-FederatedServer)) recommends other Rellm hosts to clients,
each optionally `configured_by_default` (client should enable/configure it automatically) and/or
`pinned_by_default` (client should pin its Events/Posts alongside the &#34;main&#34; server&#39;s).

###### Mastodon/ActivityPub servers
`mastodon_servers` (repeated [`MastodonServer`](#rellm-MastodonServer)) plays a similar role to
`servers` above, but for Mastodon instances instead of other Rellm servers - see
[Cross-Protocol Federation](#cross-protocol-federation) for the client-side feature this backs.
Unlike a real `FederatedServer`, though, an entry here is *not* required just to browse an
instance&#39;s public timeline read-only - that&#39;s already a public, unauthenticated Mastodon REST
endpoint any client can call directly. It&#39;s only needed to let a user *connect their own*
Mastodon account (OAuth &#43; PKCE), since Mastodon has no single central OAuth authority the way
Facebook/X do: every instance is its own separate OAuth provider, so an admin has to register an
app (`app_id`/`app_secret`, the latter *never* serialized to the client) on each instance
individually before its users can connect. `configured_by_default`/`pinned_by_default` mirror
`FederatedServer`&#39;s own fields, but govern that anonymous browsing instead: whether clients should
auto-add the instance to their browsed list the first time they visit this server, not whether an
account gets auto-connected (that always requires the user&#39;s own explicit OAuth consent).

A Mastodon instance functions like a much thinner version of a federated Rellm server in the
UI: its public posts appear in the same multi-server feed, translated into Rellm&#39;s own
[`Post`](#rellm-Post) shape, but it has no equivalent of Rellm&#39;s Events, Groups, Media
library, or People/Follows - just posts and their authors.

###### Facebook API Keys
`facebook_auth_config` (a [`FacebookAuthConfig`](#rellm-FacebookAuthConfig), `app_id`/`app_secret`) registers
this server&#39;s Facebook App, enabling users to connect Facebook Page and Instagram Business
[`SyncDestination`](#rellm-SyncDestination)s. `app_secret` is write-only/never serialized back to clients;
admins set/rotate it via [`ConfigureServer`](#grpc-api-ConfigureServer) (i.e. the same admin UI form that
manages the rest of [`ServerConfiguration`](#rellm-ServerConfiguration)) - the secret is simply never echoed
back in subsequent [`GetServerConfiguration`](#grpc-api-GetServerConfiguration) responses.

###### X (Twitter) API Keys
`x_twitter_auth_config` (an [`XTwitterAuthConfig`](#rellm-XTwitterAuthConfig), `client_id`/`client_secret`)
registers this server&#39;s X Developer App, enabling users to connect X [`SyncDestination`](#rellm-SyncDestination)s
- until set, X SyncDestinations fail with `x_twitter_app_not_configured`. `client_secret` is write-only/never
serialized back to clients, set/rotated the same way as the Facebook API keys above.

##### Web Push Configuration
[`WebPushConfig`](#rellm-WebPushConfig) (`web_push_config`) holds the server&#39;s VAPID keypair for Web Push
notifications: `public_vapid_key` is served to clients so they can subscribe, while `private_vapid_key` signs
outgoing pushes and is *never* serialized to clients - like the federation secrets above, admins set/rotate it
via [`ConfigureServer`](#grpc-api-ConfigureServer), not by editing the database directly.

##### CDN Configuration
[`ExternalCDNConfig`](#rellm-ExternalCDNConfig) (`external_cdn_config`) enables running Rellm behind a CDN
(e.g. Cloudflare&#39;s &#34;CNAME HTTPS Proxy&#34;): when set, the unsecured HTTP server (port 80) stops redirecting to
HTTPS and instead serves the web client directly, with `frontend_host`/`backend_host` telling the web
client which domains to use instead of `window.location.hostname`. `secure_media`
plus its `media_ipv4_allowlist`/`media_ipv6_allowlist` are a (TODO, not yet enforced) way to restrict media
downloads on the unsecured server to the CDN&#39;s own IP ranges; `cdn_grpc` sends clients&#39; gRPC calls through the CDN too
(it is always served on port 443, beside the website), for CDNs that support that, like Cloudflare.

#### User
A [`User`](#rellm-User) is a Rellm account: username, real name, bio, avatar, contact methods, and
[`Permission`](#rellm-Permission)s, plus counts (followers, posts, events, etc.) and federation info (see
[Federated Profiles](#federated-profiles) above). A lighter-weight [`Author`](#rellm-Author) (just ID, username,
avatar, real name, permissions) is embedded on [`Post`](#rellm-Post)s, [`Message`](#rellm-Message)s, and similar
content types instead of a full [`User`](#rellm-User), to keep those payloads small.

##### Follows
A [`Follow`](#rellm-Follow) is one [`User`](#rellm-User) following another, optionally subject to the target&#39;s moderation
(i.e. approval). Mutual follows make two users &#34;friends.&#34; Follows also drive the `FOLLOWING_POSTS`/`FOLLOWING_EVENTS`
listing types and `LIMITED`-visibility content.

##### Memberships
A [`Membership`](#rellm-Membership) is a [`User`](#rellm-User)&#39;s membership (or pending join request/invitation)
in a [`Group`](#rellm-Group), tracking the user&#39;s [`Permission`](#rellm-Permission)s within the group plus separate group-side and user-side [`Moderation`](#rellm-Moderation)
(for join-approval flows). Returned as part of [`User`](#rellm-User)/[`Group`](#rellm-Group) payloads, and via [`Member`](#rellm-Member) when listing a Group&#39;s members.

##### SyncSources
While Federation is a first-class feature of Rellm, a [`User`](#rellm-User) can also own many
[`SyncSource`](#rellm-SyncSource)s - server-owned external origins to sync [`Post`](#rellm-Post)s in from other
fediverse and less-open platforms, via a `oneof configuration` naming which source type it is: an iCal
subscription URL (`configuration.ics_subscription_url`, syncing in [`Event`](#rellm-Event)s/
[`Occasion`](#rellm-Occasion)s), or an RSS/Atom subscription URL (`configuration.rss_subscription_url`/
`configuration.atom_subscription_url`, syncing in plain [`Post`](#rellm-Post)s). Every kind of synced content is
tagged via its own `Post.sync_source` - an [`Event`](#rellm-Event)&#39;s own Post, each of its
[`Occasion`](#rellm-Occasion)s&#39; own Post, or a plain synced Post - since a single source can back many
synced Posts but each Post has at most one source it came from; see the Event and Post sections below for how
these attach. A background job re-pulls each source on its own `sync_interval_seconds` cadence, recomputing
`event_count`/`occasion_count` (iCal) or `post_count` (RSS/Atom) on every sync.

Sources are managed via [`GetSyncSources`](#grpc-api-GetSyncSources), [`CreateSyncSource`](#grpc-api-CreateSyncSource)
(requires `SYNC_EVENTS_FROM_ICS`/`SYNC_POSTS_FROM_RSS`/`SYNC_POSTS_FROM_ATOM` - whichever matches
the source&#39;s own configuration - or Admin), [`UpdateSyncSource`](#grpc-api-UpdateSyncSource), and
[`DeleteSyncSource`](#grpc-api-DeleteSyncSource).

See also: [`SyncDestination`](#rellm-SyncDestination)

###### iCal
`configuration.ics_subscription_url` is a plain iCal (`.ics`) subscription URL. The background job fetches and
parses it on each sync, creating/updating one [`Event`](#rellm-Event) (and one [`Occasion`](#rellm-Occasion)
per occurrence) per iCal `VEVENT` - each occurrence&#39;s own Post is keyed by `(sync_source_id, sync_source_uid,
sync_source_recurrence_anchor)`, the iCal UID plus that occurrence&#39;s stable identity within its series (its own
start time, or its original scheduled time if since rescheduled) - and recomputing `event_count`/
`occasion_count`. An `Occasion`&#39;s `sync_missing_since` is set the first time it stops appearing in
the feed, letting the owner decide whether that means it should be deleted. No auth/credentials are supported
yet - only public iCal URLs.

###### RSS
`configuration.rss_subscription_url` is a plain RSS 2.0 subscription URL. The background job fetches and parses
it on each sync, creating/updating one plain [`Post`](#rellm-Post) per RSS `&lt;item&gt;` - each Post is keyed by
`(sync_source_id, sync_source_uid)`, `sync_source_uid` being the item&#39;s own `&lt;guid&gt;` (or a hash of its `&lt;link&gt;`
if it has none) - and recomputing `post_count`. Unlike iCal, a `&lt;item&gt;` that stops appearing in the feed is left
alone rather than pruned: RSS feeds are commonly truncated to their most recent N items by the publisher, so
&#34;no longer in the feed&#34; doesn&#39;t mean &#34;was retracted&#34;. No auth/credentials are supported yet - only public RSS
URLs.

###### Atom
`configuration.atom_subscription_url` is a plain Atom subscription URL, behaving identically to RSS (above) --
one plain [`Post`](#rellm-Post) per `&lt;entry&gt;`, keyed by `(sync_source_id, sync_source_uid)` with `sync_source_uid`
being the entry&#39;s own `&lt;id&gt;`, recomputing `post_count`, missing entries left alone rather than pruned. RSS and
Atom feeds are parsed via the same underlying library into one unified shape, so both formats share this exact
behavior - pick whichever a given source actually publishes.

##### SyncDestinations
A [`User`](#rellm-User) can also own many [`SyncDestination`](#rellm-SyncDestination)s - user-owned external
targets to push [`Occasion`](#rellm-Occasion)s and [`Post`](#rellm-Post)s out to (see the Event and
Post sections below for how these attach), via a `oneof configuration` naming which platform it is. This is a
many-to-many relationship: it&#39;s each [`Occasion`](#rellm-Occasion) or [`Post`](#rellm-Post) (not,
say, the parent [`Event`](#rellm-Event)) that syncs out, and each may push to several destinations at once,
tracked per-destination via the repeated `Occasion.sync_destinations`/`Post.sync_destinations` (each a
[`SyncDestinationStatus`](#rellm-SyncDestinationStatus), carrying the destination&#39;s resulting post ID/URL and
last-synced time). Destinations are pushed to on demand rather than synced in bulk on an interval, so
`synced_occasion_count`/`synced_post_count` are computed with a `COUNT` at request time instead of being
recomputed-and-stored. All API keys for these external platforms are stored in
[`ServerConfiguration`](#rellm-ServerConfiguration)&#39;s `federation_info`.

Destinations are managed via [`GetSyncDestinations`](#grpc-api-GetSyncDestinations),
[`CreateSyncDestination`](#grpc-api-CreateSyncDestination), [`UpdateSyncDestination`](#grpc-api-UpdateSyncDestination),
and [`DeleteSyncDestination`](#grpc-api-DeleteSyncDestination) - each gated on the `SYNC_EVENTS_TO_*`/
`SYNC_POSTS_TO_*` permission pair matching the destination&#39;s own platform (or Admin; see each platform&#39;s own
section below). Actually syncing (or un-syncing) a given [`Occasion`](#rellm-Occasion) or [`Post`](#rellm-Post) to a destination is a separate
step, via [`SyncOccasion`](#grpc-api-SyncOccasion)/
[`DeleteOccasionSyncDestination`](#grpc-api-DeleteOccasionSyncDestination) and
[`SyncPost`](#grpc-api-SyncPost)/[`DeletePostSyncDestination`](#grpc-api-DeletePostSyncDestination), gated the same
way (the `_EVENTS_`/`_POSTS_` half matching which RPC).

See also: [`SyncSource`](#rellm-SyncSource)

###### Facebook
`configuration.facebook_page` (a [`FacebookPage`](#rellm-FacebookPage)) is a connected Facebook Page.
Connecting one requires a short-lived user access token from client-side Facebook Login
(`FacebookPage.short_lived_user_access_token`), which the server exchanges for a long-lived Page access token; the
short-lived token is write-only and never populated back in responses. Gated on `SYNC_EVENTS_TO_FACEBOOK`/
`SYNC_POSTS_TO_FACEBOOK`.

###### Instagram
`configuration.instagram_account` (an [`InstagramAccount`](#rellm-InstagramAccount)) is a connected Instagram
Business/Creator account. Instagram posting is only possible for an account linked to a Facebook Page, so
connecting one reuses the exact same Facebook Login flow/app credentials as Facebook above - the server exchanges
the token for the chosen Page&#39;s access token, then looks up that Page&#39;s linked Instagram Business account
(`instagram_business_account_id`). Unlike Facebook, Instagram&#39;s Graph API has no text-only post type; syncing a
[`Post`](#rellm-Post)/[`Occasion`](#rellm-Occasion) with no attached media fails with `instagram_requires_media`. Gated on
`SYNC_EVENTS_TO_INSTAGRAM`/`SYNC_POSTS_TO_INSTAGRAM`.

###### Mastodon
`configuration.mastodon_account` (a [`MastodonAccount`](#rellm-MastodonAccount)) is a connected Mastodon
account, on any instance the user names (`instance_host`) - there&#39;s no single app to register the way
Facebook/Instagram have one, so connecting one is a user-pasted Personal Access Token
(`MastodonAccount.access_token`, generated on the user&#39;s own instance under Preferences &gt; Development) rather than
an OAuth popup. Gated on `SYNC_EVENTS_TO_MASTODON`/`SYNC_POSTS_TO_MASTODON`.

###### Bluesky
`configuration.bluesky_account` (a [`BlueskyAccount`](#rellm-BlueskyAccount)) is a connected Bluesky (AT
Protocol) account. Connecting one is a user-supplied &#34;App Password&#34; (`BlueskyAccount.app_password`, generated at
Settings &gt; App Passwords - not the account&#39;s main password) rather than an OAuth popup. Gated on
`SYNC_EVENTS_TO_BLUESKY`/`SYNC_POSTS_TO_BLUESKY`.

###### X (Twitter)
`configuration.x_twitter_account` (an [`XTwitterAccount`](#rellm-XTwitterAccount)) is a connected X account. Requires this
server to have a registered X Developer App configured (`FederationInfo.x_twitter_auth_config`) - until an admin
sets one, every RPC touching an [`XTwitterAccount`](#rellm-XTwitterAccount) destination fails with `x_twitter_app_not_configured`. Once
configured, connecting is an OAuth 2.0 Authorization Code &#43; PKCE flow at x.com (`response_type=code`, like
Threads, but with a `code_challenge`/`code_verifier` pair X requires and Threads doesn&#39;t) - the server exchanges
the code for a short-lived access token (2 hour expiry) plus a refresh token, transparently refreshing before
each post. Only image media is uploaded today; video is not yet supported (see `XTwitterAccount`&#39;s own doc).
Gated on `SYNC_EVENTS_TO_X_TWITTER`/`SYNC_POSTS_TO_X_TWITTER`.

###### Threads
`configuration.threads_account` (a [`ThreadsAccount`](#rellm-ThreadsAccount)) is a connected Threads account.
Threads API is a product added to this server&#39;s *existing* Facebook App (see [`FacebookAuthConfig`](#rellm-FacebookAuthConfig)) rather than a
separately-registered app, but its OAuth flow is otherwise its own: authorization happens at threads.net (not
facebook.com) using `response_type=code` rather than Facebook&#39;s implicit `response_type=token`, with no &#34;choose a
Page&#34; step - it directly authorizes the user&#39;s own Threads account. The server exchanges the code for a
short-lived token, then a long-lived one (~60 day expiry, refreshable via `grant_type=th_refresh_token` - not yet
implemented, so a connected destination needs reconnecting after ~60 days). Unlike Instagram, Threads supports
text-only posts. Gated on `SYNC_EVENTS_TO_THREADS`/`SYNC_POSTS_TO_THREADS`.

##### AIProviders
A [`User`](#rellm-User) can also own many [`AIProvider`](#rellm-AIProvider)s -
connections to external AI model APIs (e.g. a Gemini or OpenAI API key) - and grant other users metered access to
them via [`AIProviderGrant`](#rellm-AIProviderGrant)s. See `ai_providers.proto` and the
AIProvider section below. Which models are actually available, and what each can do
([`AIModelCapability`](#rellm-AIModelCapability)), is a hand-maintained catalog (no provider exposes a stable
&#34;list models&#34; API to build this from at request time) - see
[`backend/src/logic/ai_model_catalog.rs`](https://github.com/JonLatane/rellm/blob/main/backend/src/logic/ai_model_catalog.rs)
on GitHub for the actual source of truth.

#### AIProvider
An [`AIProvider`](#rellm-AIProvider) is a user-owned connection to an external AI model API (e.g. a
Gemini API key), via a `oneof provider` naming which service it is - structurally similar to
[`SyncDestination`](#rellm-SyncDestination)/[`SyncSource`](#rellm-SyncSource), but rather than pushing/pulling
content, it&#39;s metered *access* an owner can share out to other users of this server. As with
[`SyncDestination`](#rellm-SyncDestination)&#39;s platform credentials, the actual API key is write-only - accepted
on [`CreateAIProvider`](#grpc-api-CreateAIProvider)/[`UpdateAIProvider`](#grpc-api-UpdateAIProvider)
but never populated back in a response.

Providers are managed via [`GetAIProviders`](#grpc-api-GetAIProviders),
[`CreateAIProvider`](#grpc-api-CreateAIProvider) (requires `CREATE_AI_PROVIDERS`, or Admin),
[`UpdateAIProvider`](#grpc-api-UpdateAIProvider), and [`DeleteAIProvider`](#grpc-api-DeleteAIProvider)
- each gated self-or-Admin, the same shape as [`SyncDestination`](#rellm-SyncDestination)&#39;s RPCs.

##### Gemini
`provider.gemini_credentials` (a [`GeminiCredentials`](#rellm-GeminiCredentials)) is a Google Gemini API
connection (`ai.google.dev/gemini-api`), used for image generation/editing (e.g. generating Event posters) via
its Interactions API.

##### OpenAI
`provider.openai_credentials` (an [`OpenAICredentials`](#rellm-OpenAICredentials)) is an OpenAI API connection
(`platform.openai.com/docs/guides/image-generation`), used for image generation/editing via its Images API (GPT
Image models).

##### Anthropic
`provider.anthropic_credentials` (an [`AnthropicCredentials`](#rellm-AnthropicCredentials)) is reserved for a
connected Anthropic API, but **not yet creatable** - Anthropic doesn&#39;t offer an image generation API, so it&#39;s
defined only for forward compatibility.

##### DigitalOcean
`provider.digitalocean_credentials` (a [`DigitalOceanCredentials`](#rellm-DigitalOceanCredentials)) is a
DigitalOcean Gradient AI Platform / Serverless Inference connection (`docs.digitalocean.com/products/inference`),
used for image *generation only* (no editing - DigitalOcean&#39;s Serverless Inference API has no
`/v1/images/edits`-equivalent endpoint) via its OpenAI-Images-API-shaped `/v1/images/generations` endpoint (GPT
Image and Stable Diffusion models, re-hosted under DigitalOcean&#39;s own billing).

##### AIProviderGrants
A provider&#39;s owner may share metered access to it with other users via
[`AIProviderGrant`](#rellm-AIProviderGrant)s, each carrying a `tokens_remaining` budget for that grantee.
Granted/reset via [`GrantAIProvider`](#grpc-api-GrantAIProvider) (upserted on the unique
`(ai_provider_id, grantee)` pair - granting again *resets*, rather than adds to, `tokens_remaining`) and
removed via [`RevokeAIProvider`](#grpc-api-RevokeAIProvider). Unlike every other RPC pair in this section,
these two are **owner-only, with no Admin override** - an Admin may manage the provider record itself, but only
its owner may hand out access to it.

#### Rellm&#39;s Market
Rellm&#39;s Market (`market.proto`) is this server&#39;s storefront - a small, Stripe-backed marketplace an admin
stocks with up to twelve [`MarketProduct`](#rellm-MarketProduct)s (one offering type times one billing period
each) that any user can buy. Four offering types exist today ([`PurchaseType`](#rellm-PurchaseType)):
`PURCHASE_TYPE_MEDIA_STORAGE` (raises the buyer&#39;s `User.media_storage_limit_bytes`),
`PURCHASE_TYPE_AI_GRANTS` (grants/resets an [`AIProviderGrant`](#rellm-AIProviderGrant) against one of the
server operator&#39;s [`AIProvider`](#rellm-AIProvider)s), `PURCHASE_TYPE_RELLM_HOSTING` (bills the buyer for
the server operator to stand up a new Rellm instance on a domain of their choosing - provisioned by hand, not
automated; the admin&#39;s own `/market/fulfillment` page, backed by
`GET_MARKET_SUBSCRIPTIONS_REQUEST_FOR_FULFILLMENT_ADMIN` and
[`UpdateMarketSubscription`](#grpc-api-UpdateMarketSubscription), tracks these orders -
[`RellmHostingSubscriptionDetails`](#rellm-RellmHostingSubscriptionDetails)&#39;s own `fulfillment_status`/
`fulfillment_notes` fields), and `PURCHASE_TYPE_PERMISSIONS_ACCESS` (grants the buyer a fixed set of `Permission`s, e.g.
pay-gating `SYNC_EVENTS_TO_FACEBOOK`). Every purchase gets a [`MarketSubscription`](#rellm-MarketSubscription) --
even a one-time ([`PurchasePeriod`](#rellm-PurchasePeriod) `PURCHASE_PERIOD_INDEFINITE`) purchase, so it&#39;s still
cancelable and still carries the same per-type fulfillment tracking (e.g. `fulfillment_status`/`fulfillment_notes` above)
a recurring one does; it just never gets a `renews_at`, so it never actually bills again. A recurring
`PURCHASE_PERIOD_ANNUAL`/`PURCHASE_PERIOD_MONTHLY` subscription&#39;s `billing_history` accumulates one
[`MarketPurchase`](#rellm-MarketPurchase) per renewal; an indefinite one&#39;s stays at exactly one.

Products are listed via [`GetMarketProducts`](#grpc-api-GetMarketProducts) (unauthenticated; admins
additionally see delisted ones) and managed via
[`CreateMarketProduct`](#grpc-api-CreateMarketProduct)/[`UpdateMarketProduct`](#grpc-api-UpdateMarketProduct)
(both Admin-only; a [`MarketProduct`](#rellm-MarketProduct)&#39;s `type`/`period` are immutable once created).
Buying one is a two-step, webhook-settled flow: [`MakeMarketPurchase`](#grpc-api-MakeMarketPurchase) starts a
Stripe Checkout Session and returns its URL to redirect the buyer to - no
[`MarketPurchase`](#rellm-MarketPurchase)/[`MarketSubscription`](#rellm-MarketSubscription) is created yet, so
an abandoned checkout leaves nothing behind. Only once Stripe confirms payment (a
`checkout.session.completed` webhook delivery) does the server create the
[`MarketPurchase`](#rellm-MarketPurchase)/[`MarketSubscription`](#rellm-MarketSubscription) and apply its
entitlement. A recurring [`MarketSubscription`](#rellm-MarketSubscription) renews itself thereafter via
off-session charges against the payment method saved on that first checkout - no further action from the
buyer - until either a renewal charge fails or the buyer/admin calls
[`CancelMarketSubscription`](#grpc-api-CancelMarketSubscription), either of which sets `canceled_at`. The
entitlement itself stays in effect until whichever is later of `renews_at`/`canceled_at` - once both have
passed, the `renew_market_subscriptions` background job revokes it (reverts `media_storage_limit_bytes` to
`ServerConfiguration.media_settings.default_user_media_allocation_bytes`, or removes the granted `Permission`s,
depending on `type`) and sets `service_terminated_at`. Until then the subscription is
`SUBSCRIPTION_ACTIVE_BUT_CANCELED` (see [`MarketSubscriptionState`](#rellm-MarketSubscriptionState)): the buyer has
paid for that time, so buying the same product again just *resumes* it (no new charge) rather than starting a
second subscription. A user&#39;s own MarketSubscriptions (never anyone
else&#39;s) are listed via [`GetMarketSubscriptions`](#grpc-api-GetMarketSubscriptions), and also travel along
on [`User`](#rellm-User) itself (`User.market_subscriptions`) the same way `ai_models`/`sync_sources` do.
Stripe credentials for all of this live in `ServerConfiguration.stripe_config` (a
[`StripeConfig`](#rellm-StripeConfig)), Admin-only like `twilio_config`/`bird_config`.

##### Subscription states
[`MarketSubscription.state`](#rellm-MarketSubscription) ([`MarketSubscriptionState`](#rellm-MarketSubscriptionState))
is derived on every read, never stored: `SUBSCRIPTION_ACTIVE` (not canceled), `SUBSCRIPTION_ACTIVE_BUT_CANCELED`
(canceled, but the paid-for period - the later of `canceled_at`/`renews_at` - hasn&#39;t ended, so the entitlement
still applies) and `SUBSCRIPTION_CANCELED` (terminated, or the paid-for period is over). Only the middle state can be
resumed: [`MakeMarketPurchase`](#grpc-api-MakeMarketPurchase) for the same product returns `resumed_subscription`
instead of a checkout. Clients should branch on `state`, not on `canceled_at`.

##### Fulfillment chats, read tracking, and the admin perspective
*Every* subscription, whatever its `PurchaseType`, has a chat: its `fulfillment_notes` (an append-only conversation
between the buyer and the host admins, see [`UpdateMarketSubscription`](#grpc-api-UpdateMarketSubscription)). The
same notes are seen from two sides:

- **The buyer** reads them on their own subscription (`GetMarketSubscriptions`, or `User.market_subscriptions`). Their
  read marker is `RellmHostingSubscriptionDetails.notes_last_read`, moved only by
  [`MarkFulfillmentNotesRead`](#grpc-api-MarkFulfillmentNotesRead) (buyer-only, server-stamped; `UpdateMarketSubscription`
  always preserves it). A note is *unread* if someone other than the buyer wrote it and it is newer than the marker (or
  the marker is unset). A buyer&#39;s unread count is the sum over their subscriptions.
- **A host admin** (a server `Admin`) sees every subscription, of every type
  (`GET_MARKET_SUBSCRIPTIONS_REQUEST_FOR_ALL_ADMIN`) and `UpdateMarketSubscription` (Admin-only) appends notes to
  any of their chats. What an admin can *change* depends on the type:
  - **Rellm hosting** is set up by hand (see [Fulfilling a Rellm hosting order](#fulfilling-a-rellm-hosting-order)
    below for the runbook), so its `fulfillment_status` is a real work queue that admin-written notes move:
    `FULFILLMENT_STATUS_AWAITING_HOST_ADMIN` -&gt; `IN_PROGRESS` (opening an awaiting order appends a bare status note) -&gt;
    `FULFILLED` (&#34;Add and Mark as Fulfilled&#34;).
  - **Every other type** (media storage, AI grants, permissions access) is fulfilled *automatically* - the system
    applies the storage, grants or permissions itself when the purchase is fulfilled and on every renewal. Its
    `fulfillment_status` is therefore always `FULFILLMENT_STATUS_FULFILLED` (derived on read, whatever an older row
    stored), and `UpdateMarketSubscription` rejects a note that tries to change it
    (`fulfillment_status_is_automatic_for_this_type`). Its chat is text only.

  `notes_last_read` is the buyer&#39;s marker, and several admins share the same subscriptions, so each admin has a marker of
  their own (`MarketSubscription.admin_notes_last_read`, moved by `MarkFulfillmentNotesRead` with `as_host_admin`). From an
  admin&#39;s side a note is *unread* if someone other than that admin wrote it and it is newer than their marker (or they
  have none), and the admin&#39;s unread count is the sum over every subscription. Orders still waiting for a host admin
  (`fulfillment_status` `FULFILLMENT_STATUS_AWAITING_HOST_ADMIN`, always hosting orders) are marked as such on their rows.

So four independent counts exist side by side, and clients can show them together: unread messages, Tags awaiting
the user&#39;s approval, the buyer&#39;s unread fulfillment notes, and (Admins only) unread fulfillment notes as a host admin. The Elm
client shows them in the corners of its Messages button (messages top-right, pending tags bottom-right, subscription notes
bottom-left, fulfillment notes top-left), and as the Messages, Tags, Subscriptions and Fulfillment tabs.

##### Fulfilling a Rellm hosting order
Fulfillment is deliberately manual: nothing in the API provisions a site. A Rellm hosting admin does it with the
deploy system in `deploys/` (the `rellm deploy ...` command that ships with the Homebrew/Linux packages; its own
reference is `rellm help deploys`, i.e. `deploys/README.md` - this section mirrors the &#34;Maximally-Efficient
Configuration&#34; part of it, which is how Rellm&#39;s own cluster runs). Every command below takes `-n &lt;namespace&gt;` for the
per-site steps, and none of it needs anything beyond `kubectl` pointed at the right cluster
(`kubectl config current-context`) plus the tools `rellm deploy` itself lists.

**What an order gives you** (`RellmHostingSubscriptionDetails`, on the order from
`GET_MARKET_SUBSCRIPTIONS_REQUEST_FOR_FULFILLMENT_ADMIN`):

| Order field | Use it as |
|---|---|
| `domain` | The site&#39;s domain, e.g. `my-site.example.com` - the `--domain` of the commands below and what its DNS points at. |
| `contact_email` | Who to reach about DNS records/questions; carry that conversation in `fulfillment_notes`, not by email. |
| `additional_information` | The buyer&#39;s own notes (immutable); read before starting. |
| `db_size_bytes` / `object_storage_size_bytes` | Intended database/bucket sizes. **Currently always `0` on an order** - read the sizes off the order&#39;s `market_product` instead. |
| `fulfillment_status` / `fulfillment_notes` | Where it stands, and the buyer-visible log of how it got there (see &#34;Admin counts&#34; above). |

The namespace is yours to choose (it becomes the site&#39;s database, bucket and credentials&#39; name): lowercase letters,
digits and `-`, at least 3 characters - the domain&#39;s first label (`my-site`) is a good default. Below: namespace
`my-site`, domain `my-site.example.com`.

**Once per cluster** (skip if the cluster already hosts sites): `rellm deploy create_central_storage` then
`rellm deploy wait_central_postgres_ready wait_central_object_storage_ready`; `rellm deploy create_ingress` (one shared
LoadBalancer - `rellm deploy get_ingress_external_ip` is the one IP every domain points at); `rellm deploy deploy_certmanager`;
and, for sites with email, Stalwart (`rellm deploy create_email_admin_secret ADMIN_PASSWORD=&#39;...&#39;` *before*
`rellm deploy create_email`, then finish its setup wizard via `rellm deploy deploy_email_admin_port_forward`).

**Per order**, in this order:

1. *Open the order.* Opening it on `/market/fulfillment` (or the Messages page&#39;s Fulfillment tab) moves it to
   `FULFILLMENT_STATUS_IN_PROGRESS`, which tells the buyer you&#39;ve started. Ask for anything missing as a note.
2. *DNS first.* An `A` record for `my-site.example.com` at the ingress IP. Certificates use DNS-01 through
   DigitalOcean (apex and `*.my-site.example.com`), so the domain must be a DigitalOcean DNS zone: if the buyer
   owns the domain elsewhere, post the `NS` records they must delegate to as a note. Don&#39;t continue until it resolves.
3. *Provision the site&#39;s slice of central storage* - its own database &#43; role, bucket &#43; user and a
   `rellm-central-data` Secret of fresh random credentials, restricted to just this site (also creates the namespace):
   `rellm deploy create_backend_central_data -n my-site`
4. *Deploy the backend:* `rellm deploy create_internal_central_data_backend -n my-site`
5. *TLS:* `rellm deploy deploy_certmanager_credential -n my-site` (prompts for the provider, DigitalOcean API token, the
   domain and an admin email), wait for `kubectl get certificate -n my-site -w` to show `READY=True`, then
   `rellm deploy restart_backend -n my-site` (the pods read the certificate at startup).
6. *Route the domain:* `rellm deploy add_ingress_domain -n my-site --domain my-site.example.com`. Verify with
   `curl -I https://my-site.example.com` and `grpcurl my-site.example.com:443 list`. If it 404s or hangs, bounce Traefik
   (`rellm deploy deploy_ingress_restart`) - that briefly interrupts every domain, so only if needed.
7. *Email (optional):* `rellm deploy add_email_domain -n my-site --domain my-site.example.com`, then
   `rellm deploy list_email_domains`; post the `MX` (`@` -&gt; `my-site.example.com.`, priority 10), `TXT @`
   (`v=spf1 mx ~all`) and `TXT _dmarc` (`v=DMARC1; p=none; rua=mailto:...`) records as a note for the buyer to add.
8. *Save the credentials:* `rellm deploy get_all_storage_credentials` (those Secrets are the only copy), and add the
   namespace to the deploy jobs in `.github/workflows/server_ci_cd.yml` so CI keeps its image current.
9. *Hand over.* Add a note with the site&#39;s URL and how to sign in/create the first account, using &#34;Add and Mark as
   Fulfilled&#34; (`FULFILLMENT_STATUS_FULFILLED`). The buyer is sent a push notification (see below).

Capacity is shared across sites: `rellm deploy get_central_postgres_pvc_size get_central_object_storage_pvc_size`, and
grow with `rellm deploy resize_central_postgres_pvc SIZE=...` / `resize_central_object_storage_pvc SIZE=...` (grow-only).

**Cancellation.** Nothing in the API tears a site down. While a subscription is `SUBSCRIPTION_ACTIVE_BUT_CANCELED` the
buyer has paid for the time - leave the site running (and don&#39;t remove it if they resume). Once it is
`SUBSCRIPTION_CANCELED`, retire it: `rellm deploy remove_ingress_domain -n my-site --domain my-site.example.com`,
`rellm deploy remove_email_domain -n my-site --domain my-site.example.com`, delete the namespace, then
`rellm deploy delete_backend_central_data -n my-site --confirm my-site` (permanently removes its database, bucket and
credentials - export what the buyer needs first), and leave a note recording that it was done.

Notifications follow the same two sides and use the push subscriptions people already have - the ones
[`RegisterPushSubscription`](#grpc-api-RegisterPushSubscription) creates when someone enables push notifications (in the
web app&#39;s Accounts panel) - so there is nothing to opt in to per subscription. When a note is added to a
subscription, every Web Push subscription of its buyer is notified, and so is every one of every user who can handle
fulfillment (an Admin, see above) - except those of the note&#39;s own author. Tapping the notification opens the chat
(the buyer&#39;s profile for the buyer, the Fulfillment tab for an admin). Recipients are worked out at send time, so
someone who stops being an admin stops getting the admin notifications.

#### Media
[`Media`](#rellm-Media) represents an uploaded (or server-generated) photo or video. Unlike other types, Media
content itself is *not* served over gRPC - it&#39;s uploaded/downloaded via plain HTTP (`POST`/`GET /media`) - while
its metadata (content type, name, visibility, moderation) is managed like any other Rellm type. Other messages
(like `User.avatar`, `Group.avatar`, and `Post.media`) reference Media via the lightweight [`MediaReference`](#rellm-MediaReference) type.

#### Post
[`Post`](#rellm-Post) is Rellm&#39;s fundamental content/building-block type: it&#39;s what actually carries a
title/link/content body, visibility, and moderation, and is reused (via [`PostContext`](#rellm-PostContext)) as the backing data for
replies, [`Event`](#rellm-Event)s, and [`Occasion`](#rellm-Occasion)s alike. Posts can be replied to (threaded via
`reply_to_post_id`), cross-posted to [`Group`](#rellm-Group)s ([`GroupPost`](#rellm-GroupPost)), and shared directly with users ([`UserPost`](#rellm-UserPost)).

##### GroupPosts
A [`GroupPost`](#rellm-GroupPost) is the cross-posting of a [`Post`](#rellm-Post) into a [`Group`](#rellm-Group), carrying the group-specific
moderation status and who shared it, separately from the Post&#39;s own (author-set) visibility/moderation.

##### UserPosts
A [`UserPost`](#rellm-UserPost) is a &#34;direct share&#34; of a [`Post`](#rellm-Post) to a [`User`](#rellm-User) (see also `DIRECT`
[`Visibility`](#rellm-Visibility)). Currently unused/unimplemented.

##### SyncDestinations
A [`Post`](#rellm-Post) may also be synced (cross-posted) out to a user-owned
[`SyncDestination`](#rellm-SyncDestination) (e.g. a connected Facebook Page), the same mechanism
[`Occasion`](#rellm-Occasion)s use (see below) - each Post may push to several destinations at once, tracked via the
repeated `Post.sync_destinations` (each a [`SyncDestinationStatus`](#rellm-SyncDestinationStatus)).

#### Event
An [`Event`](#rellm-Event) is a wrapper for *at least two* [`Post`](#rellm-Post)s. It always has its own top-level [`Post`](#rellm-Post)
(`PostContext.EVENT`, holding the event&#39;s overall title/description) *and* it must have at least one
[`Occasion`](#rellm-Occasion) (see below), each of which in turn must have its own [`Post`](#rellm-Post)
(`PostContext.OCCASION`, carrying that Occasion&#39;s start/end time, [`Location`](#rellm-Location), and optional per-Occasion
title/link/content override). So the smallest possible Event already backs 2 Posts, and events with recurring/multiple
Occasions back one Post per Occasion beyond that.

##### Occasions
An [`Occasion`](#rellm-Occasion) is the actual time-boxed occurrence of an [`Event`](#rellm-Event) -
it carries the `starts_at`/`ends_at` timestamps and optional [`Location`](#rellm-Location) that the parent [`Event`](#rellm-Event) itself does not have.
An [`Event`](#rellm-Event) with zero Occasions is meaningless (no time or place to attach to), so every [`Event`](#rellm-Event) must have at least one.

    - **Rsvps**: An [`Rsvp`](#rellm-Rsvp) tracks one attendee&#39;s status
    (`INTERESTED`, `REQUESTED`, `GOING`, `NOT_GOING`) for a specific [`Occasion`](#rellm-Occasion). Attendees may be logged-in [`User`](#rellm-User)s
    or anonymous (tracked via [`AnonymousAttendee`](#rellm-AnonymousAttendee) plus an `auth_token`), and are subject to their own [`Moderation`](#rellm-Moderation),
    independent of the Event&#39;s/Occasion&#39;s own Post moderation.

    - **SyncSource**: It&#39;s actually the parent [`Event`](#rellm-Event) (not the [`Occasion`](#rellm-Occasion)) that can be synced *in* from a
    user-owned [`SyncSource`](#rellm-SyncSource) (e.g. an iCal subscription). The relationship is
    1:(0 or 1): a single source can back many synced [`Event`](#rellm-Event)s, but each [`Event`](#rellm-Event) has *at most one* source it came from
    (`Event.sync_source` is a single optional field, not repeated).

    - **SyncDestinations**: Conversely, it&#39;s each [`Occasion`](#rellm-Occasion) (not the parent [`Event`](#rellm-Event)) that syncs *out* to
    [`SyncDestination`](#rellm-SyncDestination)s (e.g. connected Facebook Pages) - the same mechanism [`Post`](#rellm-Post)s use
    (see above). Unlike [`SyncSource`](#rellm-SyncSource), this is the outlier&#39;s counterpart - a many-to-many relationship: each
    Occasion may push to several destinations at once, tracked per-destination via the repeated
    `Occasion.sync_destinations` (each a [`SyncDestinationStatus`](#rellm-SyncDestinationStatus)), carrying
    the destination&#39;s resulting post ID/URL and last-synced time.

#### Group
A [`Group`](#rellm-Group) organizes [`User`](#rellm-User)s, [`Post`](#rellm-Post)s, and [`Event`](#rellm-Event)s together under shared visibility, moderation,
and permission defaults.

##### Memberships
A [`Membership`](#rellm-Membership) is a [`User`](#rellm-User)&#39;s membership (or pending join request/invitation)
in a [`Group`](#rellm-Group), tracking the user&#39;s [`Permission`](#rellm-Permission)s within the group plus separate group-side and user-side [`Moderation`](#rellm-Moderation)
(for join-approval flows). Returned as part of [`User`](#rellm-User)/[`Group`](#rellm-Group) payloads, and via [`Member`](#rellm-Member) when listing a Group&#39;s members.

##### GroupPosts
A [`GroupPost`](#rellm-GroupPost) is the cross-posting of a [`Post`](#rellm-Post) into a [`Group`](#rellm-Group), carrying the group-specific
moderation status and who shared it, separately from the Post&#39;s own (author-set) visibility/moderation.

#### Message
[`Message`](#rellm-Message) is Rellm&#39;s &#34;low trust&#34; messaging/email system, meant to let strangers on a server
make first contact (e.g. via email, with no account required) before moving to a more trusted channel. Admins have
open access to all Messages on a server.

Email support in Messages comes from the [Stalwart integration](#post-email-stalwart-email-integration) and requires 
a Stalwart server to be running and configured to forward emails to the Rellm server. Rellm provides tooling
to do this automatically, but it is completely optional.

##### MessagingGroup
A [`MessagingGroup`](#rellm-MessagingGroup) is the set of participants in a Message conversation. Every [`Message`](#rellm-Message)
belongs to one; if a client wasn&#39;t a visible recipient (e.g. they were BCC&#39;ed), the [`Message`](#rellm-Message) they receive omits it.

### Authentication
Rellm uses a standard OAuth2 flow (over gRPC) for authentication, with rotating `access_token`s and `refresh_token`s (both [`ExpirableToken`s](#rellm-ExpirableToken)).
Authenticated calls require an `access_token` in request metadata to be included / directly as the value of the
`authorization` header (no `Bearer ` prefix).
The `ExpirableToken` type allows clients to know ahead of time when their `access_token` and `refresh_token` are about to expire.

First, before *any* authentication is done, you should [resolve your backend host](#http-based-client-host-negotiation-for-external-cdns-get-backend_host),
and check its [`GetServiceVersion`](#grpc-api-GetServiceVersion) and [`GetServerConfiguration`](#grpc-api-GetServerConfiguration) RPCs.
Check whether you have the `CREATE_ACCOUNT` and/or `LOGIN` [`AuthenticationFeature`](#rellm-AuthenticationFeature)s in your [`ServerConfiguration`](#rellm-ServerConfiguration).

Next, use the [`CreateAccount`](#grpc-api-CreateAccount) or [`Login`](#grpc-api-Login) RPCs to fetch (and store) an initial
`refresh_token` and `access_token`. Clients should use the `access_token` until it expires,
then use the `refresh_token` to call the [`AccessToken`](#grpc-api-AccessToken) RPC for a new one. (The [`AccessToken`](#grpc-api-AccessToken) RPC
may, at random, also return a new `refresh_token`. If so, it should immediately replace the old
one in client storage.)

#### Federated Authentication
tl;dr: Lets you sign in to the `jon@bullcity.social` user on `jonline.io`, without ever entering your `bullcity.social`
credentials on `jonline.io`.

Feature of the Elm web app (`frontends/elm-spa`; the native iOS and Android apps use the sending side of it too, see
[Native apps](#native-apps-sign-in-from-the-servers-own-page) below) letting a user sign in to one Rellm server using
an account they already have on a *different* Rellm server, without the first one ever seeing their credentials. It works
like OAuth&#39;s authorization code flow with PKCE: two Elm SPA page routes
([`/auth/to/...`](#authtopublic_keyrequesting_host-sending-side) and
[`/auth/from/...`](#authfrompayload-receiving-side)) hand over a one-time code via a full-page redirect, and the
receiving page trades the code for tokens directly with the server the account is on. No token is ever in a URL.

1. Say a user is on `jonline.io`, adding a new account, and enters `bullcity.social` as the server. Since that
isn&#39;t the current host, the Accounts panel offers a &#34;Sign in from bullcity.social&#34; button instead of (or alongside)
a normal username/password form.
2. Clicking the button makes a random secret (the *verifier*) for this sign-in only, stores it with the name
`bullcity.social` in the browser&#39;s storage for `jonline.io`, and does a full-page navigation there, carrying only the secret&#39;s
SHA-256 hash (the *challenge*) and `jonline.io`&#39;s hostname: `/auth/to/{public_key}@jonline.io?code_challenge={challenge}`.
(`{public_key}` is for servers that predate the code, [below](#servers-and-apps-from-before-the-one-time-code).)
3. `bullcity.social` shows its own sign-in form, plus an &#34;Also sign in here&#34; checkbox, checked by default.
4. The user authenticates via the [`Login`](#grpc-api-Login) RPC, sent with the `code_challenge`. The server answers with a
one-time `sign_in_code`, not tokens: no session exists yet. If &#34;Also sign in here&#34; is checked, a **second**, independent
[`Login`](#grpc-api-Login) call also runs, so `bullcity.social` gets its own local session too, and the two sites never end
up sharing a token pair.
5. The browser is redirected back to `jonline.io` at `/auth/from/{payload}`, the payload being
`{code}.{base64url(server)}`: the code, and the host of the server it is from (with its port, if not 443).
6. `jonline.io` checks that the server named is exactly the one it asked in step 2, port included. It then calls
[`RedeemSignInCode`](#grpc-api-RedeemSignInCode) there, at the address it stored rather than the one in the link (which anyone can
write), with the code and its verifier. That makes the
session (named for the browser and site now using it) and returns its tokens and the user. The account is added to the Accounts
panel and the user navigated onward - no confirmation step. The verifier is then discarded.
It must never be used for another sign-in, even if this one failed or was abandoned: `bullcity.social` may have seen it.

What this rests on: someone who reads the links (browser history, a proxy&#39;s log, another app) has the challenge and a
code, which are useless without the verifier -- and the code is dead once redeemed, or after 5 minutes. Hashing is all the
cryptography there is outside of TLS, so there is nothing in a recorded link to decrypt later, by quantum computer or
otherwise. Checking the server&#39;s name in step 6 stops a hostile server from passing off another server&#39;s code
as its own to be sent the pair of them.

##### Native apps: sign in from the server&#39;s own page
The iOS and Android apps use the same sending side, [`/auth/to`](#authtopublic_keyrequesting_host-sending-side), so
the person types their password into **their own browser**, at the server&#39;s real address -- where a password manager
matches it by host and the page is the server&#39;s own -- and never into the app. The app is the *requesting* side:

1. In the add-account form the person types a Rellm server and taps &#34;Sign in from {server}...&#34;. The app makes a
one-time verifier, keeps it with the server&#39;s name (in the Keychain/Keystore, for 15 minutes at most) and opens
`https://{server}/auth/to/{public_key}@{app_host}?app=1&amp;code_challenge={challenge}` in the system&#39;s **default browser**
-- never an in-app sheet or Custom Tab -- so the page and the person&#39;s saved logins are the browser&#39;s own. `{app_host}` is
the host the app itself is a native client of (`rellm.org`, `bullcity.social`, ...), the one that names the app in its
`apple-app-site-association` / `assetlinks.json` files (below).
2. [`/auth/to`](#authtopublic_keyrequesting_host-sending-side) behaves as in step 3-5 above, except that `app=1`
makes the &#34;also sign in here&#34; box start unchecked and the page, instead of redirecting, shows &#34;You&#39;re signed in&#34;
with an **&#34;Open the {app_host} app&#34;** link to `https://{app_host}/auth/app/{payload}` (the same payload). iOS opens an
app from a link only when the person taps it, which is why the page asks for a tap rather than redirecting.
3. `/auth/app/*` is claimed by the app (a universal link / Android App Link; it is deliberately the only part of this
flow that is, and [`/auth/from`](#authfrompayload-receiving-side) is not, since the browser
holds a web app&#39;s secret). The app refuses the payload unless it names the server it asked, calls
[`RedeemSignInCode`](#grpc-api-RedeemSignInCode) there with its verifier, and adds the account; the verifier is then
forgotten. Where the app is not installed, `/auth/app/{payload}` is an ordinary Elm page saying the sign-in is meant for an
app.

##### Servers and apps from before the one-time code
Servers and apps update on their own schedules, so a requesting side always puts a second offer in its link: `{public_key}`, a
one-time ECDH (P-256) public key. A server that knows `code_challenge` ignores the key. One that doesn&#39;t ignores the
challenge instead, and does what every server used to: its page logs in for a *fresh* `refresh_token`/`access_token`
pair and hands back `{&#34;server&#34;, &#34;refreshToken&#34;, &#34;accessToken&#34;}` encrypted to the key, as
`{ephemeral_public_key}.{iv}.{ciphertext}` (each part base64url; ephemeral ECDH, HKDF-SHA256 with empty salt and info, AES-256-GCM).
A page that is sent no `code_challenge`, by an older site or app, answers that way too. The receiving side tells the two payloads
apart by their number of parts (two, or three); for this one it decrypts with its private key, checks the server the same
way (native apps), reads the user with [`GetCurrentUser`](#grpc-api-GetCurrentUser) and keeps the tokens. Such a payload
does hold tokens, protected by P-256 alone.

##### What each server says about the apps
For a brand&#39;s app to open its own server&#39;s links (and the return link
above, which lives on the app&#39;s own host), that server need only name that brand&#39;s app (`APPLE_APP_IDS` and
`ANDROID_APP_LINKS`; `docs/branding/brands.txt` lists the brands; `rellm deploy native_app_links` sets them).
The apps&#39; saved-password suggestions need more: each app declares every brand&#39;s host as a place its sign-in
form&#39;s saved logins may come from (`webcredentials:` entitlements on iOS, `get_login_creds` asset statements on
Android), so a password manager can offer the `bullcity.social` login in the Rellm app -- but only if that server
names this app too, i.e. every server names every brand&#39;s app. (Which hosts are offered is
fixed when the app is built; the system can&#39;t match a server typed into the form that isn&#39;t on the brand list,
which is what the browser sign-in is for.)

A developer-facing **Debug option** (&#34;Sign in Via Webview&#34;, off by default, kept on the device, admin-only Debug tab)
adds a second button that shows the same page in a small web view in the Accounts panel&#39;s web tab instead. The web
view keeps nothing when it closes, shows only the server&#39;s own https pages and hands the returning
`/auth/app/...` link to the app; it carries the warning &#34;Entering important passwords in WebViews is always a bad
idea, in any app.&#34; in a warning color.

##### Developer option: signing in to an unsecure `localhost`
For local development, a frontend running at plaintext `http://localhost[:port]` can be the *requesting* side of the
flow above (e.g. signing in to your local dev server using an account from a production server). Since the
encrypted tokens are then handed to a non-TLS origin, this is **off by default** and opt-in per *sending* server:
an admin turns on `FederationInfo.unsecure_localhost_federated_auth_enabled` (checkbox on the Elm frontend&#39;s Server
Information &gt; Federation tab, saved on toggle). Without it:
* [`/auth/to`](#authtopublic_keyrequesting_host-sending-side) refuses to log in or redirect when `{requesting_host}`
is `localhost`, disabling its submit button and showing an error;
* [`/auth/from`](#authfrompayload-receiving-side), when loaded over plain `http://`, will not
call [`GetCurrentUser`](#grpc-api-GetCurrentUser) with tokens from a server that hasn&#39;t opted in.

With it enabled, `/auth/to` redirects to `http://localhost/...` (rather than `https://`) and shows a warning that the
sign-in is going to an unsecure localhost; only `localhost` is ever allowed over `http://`. This is purely a
frontend-enforced guard -- the backend can&#39;t stop a modified client from moving its own tokens anywhere -- so only
enable it on servers used for development.

### Federation
Whereas other federated social networks (e.g. ActivityPub) have both client-server and server-server APIs,
Rellm only has client-server APIs. While server-to-server communication is possible, nothing but some
&#34;nice to have&#34; features require it, so it is not used.

#### Federated Servers
Rellm servers can recommend other servers to clients with the `federation_info` field (a [`FederationInfo` message](#rellm-FederationInfo)) in [`ServerConfiguration`](#rellm-ServerConfiguration).
Clients can use this information to discover other servers, or users can add new servers manually.
Note that, at least for web clients, this means everything is subject to CORS. In the future, Rellm will
allow CORS to be configured in a &#34;strict&#34; mode, so someone else&#39;s Rellm server cannot be used to access your server&#39;s data
unless you explicitly allow it.

#### Federated Profiles
Rellm users can federate with users on any other Rellm server. This works by two-way verification:
For example, Jon has the user [`jonline.io/jon`](https://jonline.io/jon), [`oakcity.social/jon`](https://oakcity.social/jon),
and [`bullcity.social/jon`](https://bullcity.social/jon) associated with one another. 
The UI will only show federated profiles if *both use profiles* have federated with one another.

This mechanism also allows users to link multiple profiles on the same server together. For instance, [`bullcity.social/jon`](https://bullcity.social/jon)
and [`bullcity.social/openmic`](https://bullcity.social/openmic) are linked together, but [`bullcity.social/openmic`](https://bullcity.social/openmic)
isn&#39;t linked to [`jonline.io/jon`](https://jonline.io/jon) or [`oakcity.social/jon`](https://oakcity.social/jon).

Federated profiles are managed via the `federated_profiles` field (a `repeated` [`FederatedAccount`](#rellm-FederatedAccount)) in the [`User`](#rellm-User) message.

#### Federated Browsing
Rellm&#39;s protocols and UI are designed to work together to present a seamless UX for content from many types of communities. Users can add/remove servers
in a way that gives them control, transparency and trust. Meanwhile, server owners get extreme customization and useful integrations with social media
platforms.

#### Federated Messaging
Rellm&#39;s Elm Messaging UI is generally a multi-server federated messenger. The main limitation is that it can only receive push notifications
from one server. (This could be changed with VAPID key sharing, but is part of the VAPID protocol.)

#### Federated Markets
The Elm `/market` page can show more than one server&#39;s Market side by side: the browsed server&#39;s own
(always first) plus any other connected, enabled server whose `ServerConfiguration.market_settings.enabled`
is set (in Accounts panel order after that) - the public, non-secret &#34;is this server&#39;s Market open&#34; signal,
unlike `stripe_config` itself, which stays Admin-only. Each section is fully independent: it lists that
server&#39;s own [`MarketProduct`](#rellm-MarketProduct)s and shows product-management controls only if the
current user is actually an Admin *on that server*.

Unlike Federated Browsing/Profiles/Messaging above, buying is never seamless across servers - Market is the
one place a user must always transact with the target site directly. A product tile for the browsed server
links to its own in-app product page as usual, but a tile for any *other* server links straight to that
server&#39;s own `https://{host}/market/product/{id}` (a real page navigation, not client-side routing), since
[`MakeMarketPurchase`](#grpc-api-MakeMarketPurchase) starts a Stripe Checkout Session scoped to whichever
server the buyer is actually authenticated against, and Stripe&#39;s own `success_url`/`cancel_url` redirect
back to that same server when payment completes.

### HTTP Endpoints
#### Internal HTTP server (27705)
##### `POST /email`: Stalwart Email Integration
Delivery endpoint called by the [Stalwart](https://stalw.art) mail server (see
[`deploys/email`](https://github.com/JonLatane/rellm/tree/main/deploys/email)&#39;s
[README](https://github.com/JonLatane/rellm/blob/main/deploys/email/README.md) for setup/architecture) once it
accepts an inbound message addressed to one of this Rellm instance&#39;s onboarded domains, turning it into a
[`Message`](#rellm-Message). It is **internal-only**: mounted solely on the unsecured 27705 server (never on
80/8000/443), has no authentication of its own, and trusts its caller completely - that trust boundary is
expected to be enforced at the network layer (e.g. a `NetworkPolicy` restricting port 27705 to Stalwart&#39;s pod).

* **Request**: the body is Stalwart&#39;s `data`-stage [MTA Hook](https://stalw.art/docs/mta/filter/mtahooks/) JSON
payload (up to 50 MiB), not a raw MIME stream - only the fields below are read, the rest of Stalwart&#39;s payload
(`context`, `envelope.from`, `message.serverHeaders`, `message.size`, ...) is ignored:
```json
{
  &#34;envelope&#34;: { &#34;to&#34;: [{ &#34;address&#34;: &#34;someone@yourdomain.com&#34; }] },
  &#34;message&#34;: {
    &#34;headers&#34;: [[&#34;Subject&#34;, &#34;Hello&#34;], [&#34;From&#34;, &#34;sender@example.com&#34;], [&#34;To&#34;, &#34;someone@yourdomain.com&#34;]],
    &#34;contents&#34;: &#34;Hello, World!\r\n&#34;
  }
}
```
Recipients come from `envelope.to[].address` - deliberately the SMTP envelope, not the message&#39;s `To`/`Cc`
headers, since that&#39;s the only place Bcc&#39;d recipients show up at all. The message itself is reconstructed by
concatenating `message.headers` (each an unfolded `[name, value]` pair) with `message.contents` across a blank
line, which `mail_parser` then parses as the RFC822 message - Stalwart only splits at the top-level header/body
boundary, so this still captures multipart bodies and attachments intact within `contents`. A body that isn&#39;t
valid JSON in this shape, or that doesn&#39;t reconstruct into a parseable MIME message, returns `400 Bad Request`;
an oversized body returns `413 Payload Too Large`.
* **Recipient resolution**: each envelope address&#39;s local part (before the `@`) is looked up as a username on this
server; addresses that don&#39;t match any user are silently skipped, since Stalwart is expected to have already
confirmed deliverability before calling this endpoint. If none match, the whole message is dropped and the
endpoint returns `404 Not Found`.
* **Storage**: matched recipients become a [`Message`](#rellm-Message) addressed to a
[`MessagingGroup`](#rellm-MessagingGroup) keyed on the `To`/`Cc` recipients only - Bcc&#39;d recipients are excluded
from the group (so they stay invisible to everyone else on the thread) and instead recorded individually as `Bcc`
rows on the [`Message`](#rellm-Message). The [`Message`](#rellm-Message) has no `from_user_id`, since inbound email never has a local sender; its
parsed `from`/`to`/`cc` headers are stored alongside it, and the raw `.eml` is uploaded to the same object storage
used for [`Media`](#rellm-Media). Duplicate deliveries of the same `Message-ID` (Stalwart retries on transient failure) reuse the
existing [`Message`](#rellm-Message) row rather than storing/uploading a duplicate.
* **Response**: `200 OK` with a body of `{&#34;action&#34;: &#34;accept&#34;}` on success - Stalwart&#39;s MTA Hook protocol parses
the response *body*, not just the status code, so this has to be the exact shape it expects
(see &lt;https://stalw.art/docs/mta/filter/mtahooks/&gt;) or Stalwart treats the call as a hook failure regardless of
status; combined with the `MtaHook`&#39;s `tempFailOnError: true`, that surfaces to the sending client as a
`451` temp-fail rather than anything indicating the real cause.

#### External HTTP servers (80, 8000, 443)
Note that, if the TLS server on port 443 starts up successfully, the server on port 80
will simply redirect to HTTPS.

The server on port 8000 will always serve up unsecured HTTP. Start the server with `--no-port-8000`
to turn it off, or block the port where the server meets the web.

##### `GET /backend_host`: HTTP-based client host negotiation (for external CDNs)
When first negotiating the gRPC connection to a host, say, `jonline.io`, before attempting
to connect to `jonline.io` via gRPC on 443 (or 80, without TLS), the client
is expected to first attempt to `GET jonline.io/backend_host` over HTTP (port 80) or HTTPS (port 443)
(depending upon whether the gRPC server is expected to have TLS). If the `backend_host` string resource
is a valid domain, say, `jonline.io.itsj.online`, the client is expected to connect
to `jonline.io.itsj.online` on port 443 (or 80) instead. To users, the server should still *generally* appear to 
be `jonline.io`. The client can trust `jonline.io/backend_host` to always point to the correct backend host for
`jonline.io`.

This negotiation enables support for external CDNs as frontends. See https://jonline.io/about?section=cdn for
more information about external CDN setup. Developers may wish to review the
[Elm client&#39;s implementation](https://github.com/JonLatane/rellm/blob/main/frontends/elm-spa/src/Shared/AccountsPanel/RellmServers.elm) of this negotiation.

##### `GET /robots.txt`: Robots
Generated on the fly (not a static file) from the request&#39;s `Host` header, publicly cacheable for 1 hour. Always
allows all crawling (`User-agent: * / Allow: /`) and points crawlers at `https://{host}/sitemap.xml`.

##### `GET /sitemap.xml`: Sitemap
Generated on the fly (not a static file) from the request&#39;s `Host` header, publicly cacheable for 1 hour. Lists a
fixed set of top-level, server-wide pages - `/`, `/posts`, `/events`, `/people`, `/about`, `/about_rellm` -
plus any `CustomNavigationTabSet.tabs` paths configured on the server (excluding
the reserved `posts`/`events`/`people`/`about` paths, which are always included above), each qualified with the
request&#39;s `Host`. It also enumerates individual pages: every [`Post`](#rellm-Post) from an unauthenticated [`GetPosts`](#grpc-api-GetPosts) (the same
&#34;first page&#34; an anonymous visitor sees) as `/post/{id}`, and every [`Occasion`](#rellm-Occasion) from an unauthenticated
[`GetEvents`](#grpc-api-GetEvents) starting `EventSettings.calendar_lookback_days` (or 14, if unset) ago as `/event/{occasion_id}`.
It does not (yet) enumerate individual [`User`](#rellm-User) pages.

##### `GET /favicon.ico`: ICO Favicon
Serves the server&#39;s configured logo (`ServerConfiguration.server_info.logo.square_media_id`, a [`Media`](#rellm-Media)
reference) as an `.ico`, publicly cacheable for 12 hours (`must-revalidate`), converting on the fly if the
stored rendition is a `.png`. If no logo is configured, falls back to the bundled Elm frontend&#39;s default
favicon instead. Whichever converted rendition of the logo is served, it&#39;s picked in size preference order
Medium, then Small, then Large, then the original upload if none of those conversions exist (favicons are small,
so there&#39;s no reason to prefer a bigger one).

##### `GET /favicon.png`: PNG Favicon
As `GET /favicon.ico` above, but serves (and if necessary converts to) `.png` instead.

##### `POST /media`: Upload Media
See the [Media](#rellm-Media) section for the [`Media`](#rellm-Media) type itself; this is how its bytes actually get in
(an `OPTIONS /media` variant also exists, solely to satisfy CORS preflight requests). *Authenticated* (via
`Authorization` header or a `rellm_access_token` cookie). Requires `Content-Type` and `Filename` headers; the
body is streamed directly to the object store, and refused with a `413` if it is over 250 MiB (larger files:
`POST /media/uploads`, below) or over the user&#39;s or the server&#39;s storage limit, at a path
namespaced by uploader and request host (`user/{user_id}@{host}-{username}/{uuid}-{filename}`). A
[`Media`](#rellm-Media) row is created immediately at `GLOBAL_PUBLIC` visibility (video content types also get
a default `video_preview_time_ms`) and its ID returned as plain text - there&#39;s no separate &#34;confirm&#34; step, and
no image/video conversion happens synchronously on this request (see the background media-conversion job).

##### `POST /media/uploads`: Upload Media in Chunks
For a large file: a CDN in front of the server may refuse a request far smaller than 250 MiB (Cloudflare: over 100 MB on most
plans). Rellm&#39;s own clients use it for anything over 32 MiB. Every request is a `POST`, *authenticated* as `POST /media` is (with
an access token that is valid *then*: a large upload outlives one), and a refusal&#39;s body is a message for the user.

1. `POST /media/uploads`, with `Content-Type`, `Filename` and `Upload-Length` (the file&#39;s size in bytes) headers and no body,
   answers `{&#34;upload_id&#34;: &#34;...&#34;, &#34;chunk_bytes&#34;: 16777216, &#34;chunk_count&#34;: 47}`. A file over a storage limit is refused here (`413`),
   before any of it is sent; so is a fourth upload at once (`429`). A `404` is a server from before this existed. An `Upload-Key`
   header (at most 100 characters of the client&#39;s choosing, new for each upload) makes asking again safe when the answer was lost:
   the same key gives the same upload.
2. `POST /media/uploads/{upload_id}/chunks/{number}`, for each `number` from 1 to `chunk_count`, in any order, has the chunk as its
   body: exactly `chunk_bytes` of it, the last one what remains. A chunk that failed is sent again; one that arrived twice counts once.
3. `POST /media/uploads/{upload_id}/finish` creates the [`Media`](#rellm-Media) as `POST /media` does, and returns its ID as plain
   text. Asked again (say, because the connection dropped), it returns the same ID, or `409` while the first request is still at it.
   The storage limits are checked once more: if other uploads took the room meanwhile, this one is refused (`413`) and dropped.

`POST /media/uploads/{upload_id}/cancel` gives an upload up. One that hears nothing for 6 hours is given up by the server.

##### `GET /media/{id}?size={original|small|medium|large}`: Download Media
(An `OPTIONS /media/{id}` variant also exists, solely to satisfy CORS preflight requests.) Publicly downloadable
- **moderation/visibility/permission checks on read are not yet enforced** (a `TODO` in `media_file`&#39;s
implementation), so a [`Media`](#rellm-Media) ID is currently a bearer capability. `size` (default `medium`) selects a converted
rendition, falling back to the original upload if that conversion doesn&#39;t exist. The first request for a given
rendition lazily downloads it from the object store into a local on-disk cache; subsequent requests are served
from that cache. Cacheable for 12 hours (`must-revalidate`).

##### `GET /calendar.ics`: Server Calendar
Rellm events support iCalendar/RFC5545; only public events are included. &#34;Subscribe&#34; to a Rellm server at,
for instance, `https://jonline.io/calendar.ics` to get a calendar of all public events on the server. In the
Elm frontend, links to these endpoints are provided in the Upcoming Events section of the home page,
the Events page, and the user profile pages for all users with events in the last 3 months (or in the future).

##### `GET /calendar.ics?user_id={id}`: User Calendar
&#34;Subscribe&#34; to a user&#39;s calendar at, for instance, `https://jonline.io/calendar.ics?user_id=CruFm` to get a
calendar of all public events for that user.

##### `GET /calendar.ics?post_id={id}`: Event or Occasion Calendar
Serves a calendar for a single [`Event`](#rellm-Event) -- e.g. for an &#34;Add to Calendar&#34; download. If `post_id` is
the Event&#39;s own Post ID, every one of its [`Occasion`](#rellm-Occasion)s is included; if it is an Occasion&#39;s Post ID,
only that Occasion is. `post_id` takes precedence over `user_id`, and the calendar is named after the Event&#39;s title.
Each VEVENT has a stable `UID` of `{occasion_post_id}@{frontend_domain}`, so re-importing updates rather than
duplicates. In the Elm frontend, this powers the event/occasion &#34;Add to Calendar&#34; export.

##### `GET /calendar.ics?anonymous_auth_token={token}`: Anonymous RSVP Calendar
Optional on any of the `/calendar.ics` forms above. Passed straight through to
`GetEventsRequest.anonymous_attendee_auth_token`, so it accepts the same forms: a plain `&lt;token&gt;`, or several as
`&lt;occasionId&gt;-&lt;token&gt;--&lt;occasionId&gt;-&lt;token&gt;...` (as in the web frontends&#39; `?anonymousAuthToken=` parameter). It reveals
the real location of Occasions whose location is hidden until the viewer&#39;s RSVP is approved
(`EventInfo.hide_location_until_rsvp_approved`), and adds a &#34;manage your RSVP&#34; link
(`/event/{occasion_id}?anonymousAuthToken={token}`) to the description of each Occasion the token holds an RSVP for.
Treat such URLs as secrets, since the token alone grants control of that RSVP.

##### `GET /rss.xml` / `GET /atom.xml`: Server Posts Feed
The reverse direction of a `SyncSource`&#39;s own RSS/Atom subscription (see the SyncSources section above): serves
Rellm&#39;s own [`Post`](#rellm-Post)s back out as a feed, only public Posts included. &#34;Subscribe&#34; to a Rellm server
at, for instance, `https://jonline.io/rss.xml` (or `/atom.xml`) to get a feed of all public posts on the server,
in whichever of the two formats a given feed reader prefers - both endpoints serve the same underlying Posts.
In the Elm frontend, links to these endpoints are provided next to the Posts page&#39;s own search controls, and on
the home page and user profile pages&#39; embedded posts lists.

##### `GET /rss.xml?user_id={id}` / `GET /atom.xml?user_id={id}`: User Posts Feed
&#34;Subscribe&#34; to a user&#39;s posts at, for instance, `https://jonline.io/rss.xml?user_id=CruFm` (or `/atom.xml?user_id=CruFm`)
to get a feed of all public posts for that user.

### Web UI paths
Rellm serves one web frontend, the Elm SPA, from the same backend. (The React/Tamagui and Flutter apps that used to
sit alongside it were removed; `ServerInfo.web_user_interface` and its `WebUserInterface` enum, which picked between
them, are deprecated and ignored. Requests to `/tamagui/...` redirect to the same path at `/`, and `/flutter/...` to `/`,
so old links keep working.)

Elm is served at `/` (`/`, `/posts`, `/post/{postId}`, etc.); `/elm/*` redirects to the same path at `/`. It is a genuine
single-page app - every path resolves to the same `index.html`, with in-app (client-side) routing taking over from
there - but the server enriches that file with server-rendered, per-route social-preview (`&lt;title&gt;`/`og:*`) tags for
the pages below before serving it.

The page structure, grouped the way the [Elm app&#39;s `Pages`
directory](https://github.com/JonLatane/rellm/tree/main/frontends/elm-spa/src/Pages) is (`{name}` denotes a
dynamic path segment; `[@{host}]` marks where a [federated](#federated-profiles) `{username}@{host}`-style
suffix is accepted for that segment):

#### `/`: Home
The community&#39;s latest activity.

#### `/posts`: Posts
The Posts listing.

##### `/post/{postId}[@{host}]`: Post
An individual [`Post`](#rellm-Post) - including [`Event`](#rellm-Event)/[`Occasion`](#rellm-Occasion) posts and replies, which are [`Post`](#rellm-Post)s
themselves (see [Post](#post) above).

#### `/events`: Events
The Events listing.

#### `/[-._~:/?[]@!$&amp;&#39;()*&#43;,;%=]{postId}`: Short Post/Event URLs
A [`Post`](#rellm-Post) or [`Event`](#rellm-Event)/[`Occasion`](#rellm-Occasion), reached at its own `post.id` prefixed
with any single character a username/custom tab path could never legally start with (see
[`validate_username`](https://github.com/JonLatane/rellm/blob/main/backend/src/rpcs/validations/validate_fields.rs)&#39;s
own reserved-lead-character check) - e.g. `jonline.io/:4rAfoSKAuJo` or `ato.band/~4rAfoSKAuJo`.
This is purely a shorter, friendlier alias for `/post/{postId}[@{host}]` or
`/event/{postId}[@{host}]` (whichever the id turns out to belong to) - it renders exactly that
same content in place, without redirecting the address bar away from the short URL. `#` is
deliberately excluded from the reserved set: URL fragments never reach the server, so they
can&#39;t be used for this.

##### `/event/{postId}[@{host}]`: Event
An individual [`Event`](#rellm-Event), looked up by its own `post.id` or any of its [`Occasion`](#rellm-Occasion)s&#39; `post.id`s.

##### `/event_ai`: AI Event Importer
An AI-assisted bulk [`Event`](#rellm-Event) importer. Only the retired Tamagui app had this page; the server still
answers the path with the SPA (and a link preview), but the Elm app has no page for it yet.

#### `/people`: People
The People listing.

##### `/people/follow_requests`: Follow Requests
The current user&#39;s pending [`Follow`](#rellm-Follow) requests.

#### `/sessions`: Sessions
The signed-in user&#39;s sessions -- one per device they&#39;re signed in on, as listed by
[`GetCurrentUserRefreshTokens`](#grpc-api-GetCurrentUserRefreshTokens) -- with the current one marked. Each can be renamed
([`UpdateRefreshToken`](#grpc-api-UpdateRefreshToken)) or signed out ([`DeleteRefreshTokens`](#grpc-api-DeleteRefreshTokens)), as
can every other at once; each shows when it was last active. An admin also gets an Admin tab listing every account&#39;s sessions
([`GetAccountSessions`](#grpc-api-GetAccountSessions)), most recently active first. `sessions` is reserved, so it can&#39;t be a
username or custom tab path.

##### `/user/{userId}`: Profile
A [`User`](#rellm-User) profile looked up by (stable) user ID.

#### `/{custom_tab_or_username}`: User pages by username, or a custom tab
The same [`User`](#rellm-User) profile (and its Posts/Friends/Followers/Following sub-pages) as `/user/{userId}` above, but
looked up by the current `username` instead - lighter-weight to link to, but less stable than `/user/{userId}`
since a username can change. This single path segment is also the server&#39;s last-resort catch-all, resolved in
order: first any actual matching build asset or other explicit route above (e.g. `/posts`, `/user/{userId}`)
wins outright; then, if none matched, an admin-configured custom tab path (see
[`CustomNavigationTab`](#rellm-CustomNavigationTab).path) - e.g. a band mounting their Events
listing at `/gigs` - wins over a same-named user; only then, last, is it looked up as a plain username. A small
set of reserved names can never be reached this way, only via `/user/{userId}`.

##### `/{username}/posts`: Posts
##### `/{username}/friends`: Friends
##### `/{username}/followers`: Followers
##### `/{username}/following`: Following

#### `/g/{shortname}`: Groups
A [`Group`](#rellm-Group)&#39;s pages. Only the retired Tamagui app had these; the Elm frontend doesn&#39;t have Group pages yet, though the server still answers these paths with the SPA (and a link preview).

##### `/g/{shortname}`: Home
##### `/g/{shortname}/posts`: Posts
##### `/g/{shortname}/p/{postId}[@{host}]`: Post
An individual [`Post`](#rellm-Post) cross-posted into the group.

##### `/g/{shortname}/events`: Events
##### `/g/{shortname}/e/{occasionId}[@{host}]`: Event
##### `/g/{shortname}/members`: Members
##### `/g/{shortname}/m/{username}`: Member
An individual [`Member`](#rellm-Member)&#39;s details.

#### `/server/{serverIdentifier}`: Server
Information about a (possibly federated) Rellm server.

#### `/about`, `/about_rellm`: About
This server&#39;s own About page, and a general &#34;what is Rellm&#34; page.

#### `/auth/to/{public_key}@{requesting_host}` and `/auth/from/{payload}`: Federated Sign-In
They&#39;re Elm
SPA pages (served like any other SPA route) rather than backend/gRPC handlers, driving the
[Federated Authentication](#federated-authentication) flow via a pair of full-page redirects.

##### `/auth/to/{public_key}@{requesting_host}`: sending side
`Pages.Auth.To.Key_`. Reached only via the cross-origin redirect from step 2 above (built by the *requesting*
origin&#39;s Accounts panel), never linked to directly.
* **Path params**: `{public_key}` is the requesting origin&#39;s ECDH (P-256) public key, raw-exported and
base64url-encoded, used only [without a `code_challenge`](#servers-and-apps-from-before-the-one-time-code);
`{requesting_host}` is that origin&#39;s own hostname. The two are joined with a literal `@`, which is never in base64url.
* **Query params**: `code_challenge` - the unpadded base64url SHA-256 hash of the requesting side&#39;s secret; its presence is what
asks for a one-time code. `start_path` - the app-relative path the user was on when they clicked &#34;Sign in from ...&#34;, so
they can be dropped back there after the round trip. Percent-encoded; passed through unchanged to the eventual
[`/auth/from`](#authfrompayload-receiving-side) redirect. `app=1` marks a request from a native
app (see [Native apps](#native-apps-sign-in-from-the-servers-own-page)): the page then ends with an &#34;Open the
app&#34; link to `https://{requesting_host}/auth/app/{payload}` instead of redirecting.
* **Behavior**: shows a sign-in form for *this* server, plus an &#34;Also sign in here&#34; checkbox (checked by default). Submitting
calls the [`Login`](#grpc-api-Login) RPC with the `code_challenge` (always a fresh login, never reusing stored tokens) for a
one-time code; if the checkbox is checked, a second independent [`Login`](#grpc-api-Login) call also signs the browser
into this server locally. The browser is then redirected to
`https://{requesting_host}/auth/from/{payload}?start_path={start_path}`, with the payload `{code}.{base64url(server)}`.

##### `/auth/from/{payload}`: receiving side
`Pages.Auth.From.EncryptedAccountAuthTokens_`, closing the loop from
[`/auth/to`](#authtopublic_keyrequesting_host-sending-side) above. Reached only via that redirect.
* **Path params**: `{payload}` is `{code}.{base64url(server)}`, or the three-part encrypted payload of
[a server from before the code](#servers-and-apps-from-before-the-one-time-code).
* **Query params**: `start_path`, passed through unchanged from
[`/auth/to`](#authtopublic_keyrequesting_host-sending-side); defaults to `/` if missing.
* **Behavior**: refuses a payload naming a server other than the one this browser was sent to, calls
[`RedeemSignInCode`](#grpc-api-RedeemSignInCode) there with the secret this origin made, adds the account it answers straight to
the local Accounts panel and navigates to `start_path` - no confirmation step (the secret is itself the check: a code asked for
by anyone else was issued for a different challenge). Once the account is added the one-time secret and key are
discarded. If something fails an error is shown instead.

##### `/auth/app/{payload}`: native app return link
`Pages.Auth.App.EncryptedAccountAuthTokens_`. The link [`/auth/to`](#authtopublic_keyrequesting_host-sending-side)
ends an `?app=1` request with. Where the native app is installed the system opens the app instead of the page
(the path is in the app&#39;s `apple-app-site-association` / `assetlinks.json` claims); the page itself only explains
that the sign-in was meant for an app, since a web browser holds no secret for it.

### gRPC API

| Method Name | Request Type | Response Type | Description |
| ----------- | ------------ | ------------- | ------------|
| GetServiceVersion | [.google.protobuf.Empty](#google-protobuf-Empty) | [GetServiceVersionResponse](#rellm-GetServiceVersionResponse) | Get the version (from Cargo) of the Rellm service. *Publicly accessible.* |
| GetServerConfiguration | [.google.protobuf.Empty](#google-protobuf-Empty) | [ServerConfiguration](#rellm-ServerConfiguration) | Gets the Rellm server&#39;s [`ServerConfiguration`](#rellm-ServerConfiguration). *Publicly accessible* -- some fields (e.g. `twilio_config`, `preferred_verification_apis`) are stripped for a non-admin caller, see that message&#39;s own field docs. |
| CreateAccount | [CreateAccountRequest](#rellm-CreateAccountRequest) | [RefreshTokenResponse](#rellm-RefreshTokenResponse) | Creates a user account and provides a `refresh_token` (along with an `access_token`). *Publicly accessible.* |
| Login | [LoginRequest](#rellm-LoginRequest) | [RefreshTokenResponse](#rellm-RefreshTokenResponse) | Logs in a user and provides a `refresh_token` (along with an `access_token`). *Publicly accessible.* Guessing is limited: after a few wrong passwords (or, for SMS/email logins, wrong codes) within a window an account -- or contact method -- answers `too_many_attempts` (even to what would have been right) until it passes. A username that doesn&#39;t exist is limited and answered exactly like one that does. With a `code_challenge` it signs in for another client, and answers a one-time `sign_in_code` in place of the tokens. |
| RedeemSignInCode | [RedeemSignInCodeRequest](#rellm-RedeemSignInCodeRequest) | [RefreshTokenResponse](#rellm-RefreshTokenResponse) | Turns a `sign_in_code` from [`Login`](#grpc-api-Login) into a session: a `refresh_token`, an `access_token` and the user. *Publicly accessible* - the code and the secret behind its challenge are the authorization. A code works once, within 5 minutes, and not after a password reset or signing out other devices. Anything wrong with either is `sign_in_code_invalid`. |
| AccessToken | [AccessTokenRequest](#rellm-AccessTokenRequest) | [AccessTokenResponse](#rellm-AccessTokenResponse) | Gets a new `access_token` (and possibly a new `refresh_token`, which should replace the old one in client storage), given a `refresh_token`. *Publicly accessible.* |
| GetCurrentUser | [.google.protobuf.Empty](#google-protobuf-Empty) | [User](#rellm-User) | Gets the current user. *Authenticated.* |
| AcceptPolicies | [AcceptPoliciesRequest](#rellm-AcceptPoliciesRequest) | [User](#rellm-User) | Records that the current user accepts the server&#39;s privacy and/or media policy, naming the version they were shown. A version that is no longer current is refused (`policy_changed`): read the configuration again and show it. Returns the user, whose `pending_policies` says what is still to accept. *Authenticated.* |
| ResetPassword | [ResetPasswordRequest](#rellm-ResetPasswordRequest) | [.google.protobuf.Empty](#google-protobuf-Empty) | Resets the current user&#39;s - or, for admins, a given user&#39;s - password. *Authenticated.* Setting one&#39;s own password requires the current one (`current_password`) when the account has one, and then signs the user out of every *other* session (see `DeleteRefreshTokens`) -- so changing a password after a leak ends the leaker&#39;s access. Setting a *first* password (no current one to present) needs a code sent to a verified sign-in contact method instead (`verification_code`). An Admin resetting someone else&#39;s signs that user out everywhere. |
| GetCurrentUserRefreshTokens | [.google.protobuf.Empty](#google-protobuf-Empty) | [UserRefreshTokensResponse](#rellm-UserRefreshTokensResponse) | Lists the current user&#39;s sessions -- their refresh tokens, one per signed-in device, without the tokens themselves. *Authenticated.* |
| DeleteRefreshTokens | [DeleteRefreshTokensRequest](#rellm-DeleteRefreshTokensRequest) | [.google.protobuf.Empty](#google-protobuf-Empty) | Signs out of sessions: deletes some of the current user&#39;s refresh tokens by ID (and the access tokens minted from them), the current session&#39;s own by default -- what a client&#39;s &#34;Sign Out&#34; should call before it forgets its tokens, so a copy of them stops working -- or every other session&#39;s. *Authenticated.* |
| UpdateRefreshToken | [UpdateRefreshTokenRequest](#rellm-UpdateRefreshTokenRequest) | [RefreshTokenMetadata](#rellm-RefreshTokenMetadata) | Renames a session&#39;s device (`RefreshTokenMetadata.device_name`): the current session&#39;s by default, or another of the caller&#39;s own by `id`. Returns the updated session. *Authenticated.* |
| GetAccountSessions | [GetAccountSessionsRequest](#rellm-GetAccountSessionsRequest) | [GetAccountSessionsResponse](#rellm-GetAccountSessionsResponse) | Lists every account on the server that has sessions, with those sessions, most recently active account first (see `RefreshTokenMetadata.last_active_at`) -- what an admin sees on the `/sessions` page&#39;s Admin tab. Read-only: it signs no one out and renames nothing. *Authenticated; requires `ADMIN`.* |
| GetMedia | [GetMediaRequest](#rellm-GetMediaRequest) | [GetMediaResponse](#rellm-GetMediaResponse) | Gets Media (Images, Videos, etc) uploaded/owned by the current user. *Authenticated.* To upload/download actual Media blob/binary data, use the [HTTP Media APIs](#media). |
| DeleteMedia | [Media](#rellm-Media) | [.google.protobuf.Empty](#google-protobuf-Empty) | Deletes a media item by ID. *Authenticated.* Note that media may still be accessible for 12 hours after deletes are requested, as separate jobs clean it up from S3/object storage. Deleting other users&#39; media requires `ADMIN` permissions. |
| UpdateMedia | [Media](#rellm-Media) | [Media](#rellm-Media) | Updates a Media item&#39;s `name`/`description`/`metadata.video_preview_time_ms` by ID. *Authenticated.* Every other field (visibility, moderation, `sizes`, etc.) is ignored -- use other RPCs (or, for `sizes`, `DeleteMediaSizes`) to change them. If `metadata` is set and its `video_preview_time_ms` differs from the item&#39;s current value, any existing `VIDEO_PREVIEW_THUMBNAIL_*` sizes are deleted (both from `sizes` and their backing object storage objects) so `convert_media_sizes` regenerates them at the new time -- see `MediaMetadata` and `MediaConversion`&#39;s own docs. Updating other users&#39; media requires `ADMIN` permissions. |
| DeleteMediaSizes | [Media](#rellm-Media) | [Media](#rellm-Media) | Deletes only the given `sizes` (matched by `conversion`) of a Media item by ID, e.g. to reclaim space by dropping `MEDIA_CONVERSION_ORIGINAL` once converted copies exist to serve in its place. *Authenticated.* Deleting other users&#39; media requires `ADMIN` permissions. Errors if this would leave the Media item with no `sizes` at all -- use `DeleteMedia` to remove the whole item instead. |
| StarMedia | [MediaStarRequest](#rellm-MediaStarRequest) | [MediaStars](#rellm-MediaStars) | Stars a media item of this or another Rellm server as the current user of this server. *Authenticated.* The star is public, kept once per user with its time, and kept and counted only here: another server isn&#39;t told. An item of this server must be visible to the user. As with posts, a client should record *one* star per person: with their account on the item&#39;s own server if they have one, else with one on some other Rellm server (see [`StarPost`](#grpc-api-StarPost)). |
| UnstarMedia | [MediaStarRequest](#rellm-MediaStarRequest) | [MediaStars](#rellm-MediaStars) | Takes back a star of [`StarMedia`](#grpc-api-StarMedia) (nothing happens if there is none). *Authenticated.* |
| SaveMedia | [MediaStarRequest](#rellm-MediaStarRequest) | [MediaStars](#rellm-MediaStars) | Saves a media item of this or another Rellm server for later. *Authenticated.* Saves are private: nobody but the user sees them, nobody is told and there is no count. |
| UnsaveMedia | [MediaStarRequest](#rellm-MediaStarRequest) | [MediaStars](#rellm-MediaStars) | Takes a media item out of the user&#39;s saved media (nothing happens if it isn&#39;t there). *Authenticated.* |
| GetMediaStars | [GetMediaStarsRequest](#rellm-GetMediaStarsRequest) | [GetMediaStarsResponse](#rellm-GetMediaStarsResponse) | Gets how many of this server&#39;s accounts starred each of a list of media items, wherever they live, and, when asked about a single one, who they are. *Publicly accessible **or** Authenticated.* This is the only place media&#39;s stars are given, its own server&#39;s included: a client adds up the answers of every Rellm server that is switched on. |
| GetStarredMedia | [GetStarredMediaRequest](#rellm-GetStarredMediaRequest) | [GetStarredMediaResponse](#rellm-GetStarredMediaResponse) | Gets the media the current user starred, on this server and elsewhere, most recently starred first. *Authenticated.* |
| GetSavedMedia | [GetSavedMediaRequest](#rellm-GetSavedMediaRequest) | [GetSavedMediaResponse](#rellm-GetSavedMediaResponse) | Gets the media the current user saved, on this server and elsewhere, most recently saved first. *Authenticated.* |
| GetUsers | [GetUsersRequest](#rellm-GetUsersRequest) | [GetUsersResponse](#rellm-GetUsersResponse) | Gets Users. *Publicly accessible **or** Authenticated.* Unauthenticated calls only return Users of `GLOBAL_PUBLIC` visibility. |
| UpdateUser | [User](#rellm-User) | [User](#rellm-User) | Update a user by ID. *Authenticated.* Updating other users requires `ADMIN` permissions. |
| SaveSubdomainSettings | [SaveSubdomainSettingsRequest](#rellm-SaveSubdomainSettingsRequest) | [UserSubdomain](#rellm-UserSubdomain) | Saves the caller&#39;s own Rellm Subdomain settings ([`SubdomainSettings`](#rellm-SubdomainSettings): custom CSS, the site&#39;s name/short name/description, its custom navigation tabs, logo, colors, privacy/media policy, and Countabilibar, its own domain and the `share_content_from_*` toggles), which live on the user. The CSS is validated like `ConfigureCustomCSS` (at most 64 KiB of CSS, 32 `GLOBAL_PUBLIC` `media_ids`, not both forced themes) and an unset `custom_css` keeps the stored stylesheet; the site&#39;s name, description, navigation, logo, colors and policies have their own limits (see `SubdomainSettings`), and each is kept when unset. Nothing is written if any part is refused. *Authenticated* -- the caller&#39;s own subdomain only (even an Admin edits just their own), and it must be enabled (`FailedPrecondition` `subdomain_not_enabled` otherwise): the caller has a `PURCHASE_TYPE_SUBDOMAIN` subscription in force or an Admin enabled it ([`SetUserSubdomain`](#grpc-api-SetUserSubdomain)). On a subdomain&#39;s own host the owner&#39;s saves are the &#34;admin&#34; of that virtual server -- its Theme and About tabs call this. Returns the updated [`UserSubdomain`](#rellm-UserSubdomain). |
| SetUserSubdomain | [SetUserSubdomainRequest](#rellm-SetUserSubdomainRequest) | [UserSubdomain](#rellm-UserSubdomain) | Enables or disables a user&#39;s Rellm Subdomain without a subscription. *Authenticated*, requires `ADMIN`. Enabling reserves the user&#39;s lower-cased username as their subdomain label (`FailedPrecondition`: `username_not_a_valid_subdomain`, `subdomain_reserved` for a label the CDN setup uses itself, `subdomain_taken` if another user holds it); disabling withdraws only the grant -- a subscription in force keeps the subdomain enabled. Returns the user&#39;s [`UserSubdomain`](#rellm-UserSubdomain). |
| StartContactMethodVerification | [ContactMethod](#rellm-ContactMethod) | [ContactMethod](#rellm-ContactMethod) | Starts SMS verification of the current user&#39;s own phone [`ContactMethod`](#rellm-ContactMethod). *Authenticated, self-only.* Requires the server to have a [`TwilioConfig`](#rellm-TwilioConfig)/[`BirdConfig`](#rellm-BirdConfig)/ [`TelnyxConfig`](#rellm-TelnyxConfig) SMS provider configured and enabled (see [`ContactProtocol`](#rellm-ContactProtocol) for the corresponding server-wide toggle). Also requires the phone `ContactMethod`&#39;s own `consent_state` to already be `CONTACT_CONSENT_GRANTED` -- fails with `contact_consent_not_granted` otherwise, since the verification code is itself an outbound SMS sent through that same provider (see [`ContactMethod.consent_state`](#rellm-ContactMethod)&#39;s own doc; this is checked even though the user is the one requesting the send). Generates a 6-digit code, sends it via SMS, and stores it (with a start time and attempt counter) on the phone `ContactMethod` (`verification_in_progress`). Works for both `tel:` (via SMS) and `mailto:` (via the server&#39;s email providers -- Postmark/SendGrid/Mailgun/Stalwart -- which must be enabled, see [`ContactProtocol`](#rellm-ContactProtocol)) values, verifying the user&#39;s `phone` or `email` respectively. Rate-limited to one send per 60 seconds per user. A contact method that is already verified on a *different* account can&#39;t be verified here (`contact_already_verified`). Verified contact methods are what [`Login`](#grpc-api-Login) via SMS/email and [`CreateAccount`](#grpc-api-CreateAccount) with a verified phone/email are built on. |
| VerifyContactMethod | [VerifyContactMethodRequest](#rellm-VerifyContactMethodRequest) | [ContactMethod](#rellm-ContactMethod) | Verifies a code sent by [`StartContactMethodVerification`](#grpc-api-StartContactMethodVerification). *Authenticated, self-only.* On match, sets [`ContactMethod.verified_at`](#rellm-ContactMethod) and clears `verification_in_progress`. Codes expire after 10 minutes and allow at most 5 attempts before requiring a fresh [`StartContactMethodVerification`](#grpc-api-StartContactMethodVerification) call. |
| DeleteUser | [User](#rellm-User) | [.google.protobuf.Empty](#google-protobuf-Empty) | Deletes a user by ID. *Authenticated.* Deleting other users requires `ADMIN` permissions. Only the user&#39;s `id` is read. An account that has bought or subscribed to anything in the Market can&#39;t be deleted (`FAILED_PRECONDITION`, `account_has_purchases`; nothing of it is deleted then). |
| SendMessage | [SendMessageRequest](#rellm-SendMessageRequest) | [Message](#rellm-Message) | Sends a Message to one or more recipients (creating/reusing their MessagingGroup). *Publicly accessible **or** Authenticated.* Like [`CreatePost`](#grpc-api-CreatePost)/[`CreateEvent`](#grpc-api-CreateEvent), authentication (if any) is via a standard `access_token`; unauthenticated calls are simply sent with no `sender`. |
| GetMessages | [GetMessagesRequest](#rellm-GetMessagesRequest) | [GetMessagesResponse](#rellm-GetMessagesResponse) | Gets Messages. *Authenticated.* `PERSONAL_MESSAGES(_TEXT_SEARCH)` (and looking up a single Message/MessagingGroup) requires the `READ_PERSONAL_MESSAGES` permission and only returns Messages the current user sent or received. `ALL_SYSTEM_MESSAGES(_TEXT_SEARCH)` requires the `READ_ALL_SYSTEM_MESSAGES` permission and returns every Message on the server. |
| MarkMessagesRead | [MarkMessagesReadRequest](#rellm-MarkMessagesReadRequest) | [MarkMessagesReadResponse](#rellm-MarkMessagesReadResponse) | Marks one or more Messages as read (or unread) by the current user, e.g. every message in a thread once it&#39;s been opened. *Authenticated.* Only needs the recipient/sender access [`GetMessages`](#grpc-api-GetMessages) already requires for each Message - no separate permission. Atomic: if the caller lacks access to *any* of `message_ids`, none of them are marked (matching `MarkMessagesReadRequest.message_ids`&#39; own doc), so a client never has to reconcile a partially-applied batch. |
| GetInbox | [GetInboxRequest](#rellm-GetInboxRequest) | [Inbox](#rellm-Inbox) | Gets the caller&#39;s whole Inbox in one call -- Messages, Tags, their own subscriptions&#39; chats and (Admins) every subscription&#39;s chat -- for a client that wants it once; a client that wants to stay current uses [`StreamInbox`](#grpc-api-StreamInbox) instead. *Authenticated.* Parts the caller lacks permission for are simply empty (no error), so any signed-in user can call it. |
| StreamInbox | [StreamInboxRequest](#rellm-StreamInboxRequest) | [InboxFrame](#rellm-InboxFrame) stream | The Inbox kept live: a snapshot of it, then an event whenever something in it changes, until the access token the stream was opened with expires (about 15 minutes) -- see `inbox.proto` for how a client applies frames and resumes. *Authenticated.* Server-streaming over gRPC or gRPC-Web (`fetch` streaming in a browser). Costs the server a task and a small channel per stream and nothing at the database while idle, but clients should still hold one only while the user can see it. |
| RegisterPushSubscription | [RegisterPushSubscriptionRequest](#rellm-RegisterPushSubscriptionRequest) | [PushSubscription](#rellm-PushSubscription) | Registers (or re-registers) a browser&#39;s Web Push subscription for the current user, so new Messages sent/delivered to them (in-app or via email) push a notification to it even while the browser tab is closed. *Authenticated.* Re-registering an already-registered `endpoint` (e.g. because `PushManager.subscribe()` refreshed its keys) updates it in place rather than erroring. The subscription belongs to the *session* that made it (the refresh token behind the request&#39;s access token) and goes when that session does -- sign-out, a password reset, expiry -- so a browser that signed out can&#39;t be sent message previews; the web app registers it again when the reader signs in to an account that had notifications on. (Rows from before this was recorded have no session and stay until the web app next registers them, which it does once per page load.) No-ops (server-side; not surfaced as an error to the caller) if the server has no [`WebPushConfig`](#rellm-WebPushConfig) configured - there&#39;s nothing to push notifications *with*. |
| UnregisterPushSubscription | [UnregisterPushSubscriptionRequest](#rellm-UnregisterPushSubscriptionRequest) | [.google.protobuf.Empty](#google-protobuf-Empty) | Unregisters a browser&#39;s Web Push subscription, e.g. on logout or when `PushManager.subscribe()` reports the subscription as no longer valid. *Authenticated.* Not an error if `endpoint` isn&#39;t currently registered to the calling user. |
| GetPushSubscriptionStatus | [GetPushSubscriptionStatusRequest](#rellm-GetPushSubscriptionStatusRequest) | [GetPushSubscriptionStatusResponse](#rellm-GetPushSubscriptionStatusResponse) | Checks whether the calling user specifically (not just &#34;some account on this browser&#34;) has a [`PushSubscription`](#rellm-PushSubscription) registered for `endpoint`. *Authenticated.* Exists because a browser only ever exposes its own subscription&#39;s `endpoint`/keys, never *who* on the server side is registered against it - multiple local accounts on the same server can share one browser subscription (see [`RegisterPushSubscription`](#grpc-api-RegisterPushSubscription)&#39;s own doc comment), so knowing the endpoint alone isn&#39;t enough to know which of them are actually notified by it. |
| RegisterApnsDevice | [RegisterApnsDeviceRequest](#rellm-RegisterApnsDeviceRequest) | [.google.protobuf.Empty](#google-protobuf-Empty) | Registers (or re-registers) a device running the native Rellm app (an Apple Push Notification service device token), so new Messages and fulfillment notes push a notification to it as [`RegisterPushSubscription`](#grpc-api-RegisterPushSubscription)&#39;s browsers do. *Authenticated.* The same token can be registered for several accounts (one per signed-in account on the device); re-registering updates it in place. The registration belongs to the *session* that made it (the refresh token behind the request&#39;s access token) and goes when that session does -- sign-out, a password reset, expiry -- so a device that signed out can&#39;t be sent message previews, whatever request was still in flight; the app registers again after every sign-in. (Rows from before this was recorded have no session and stay until the app next registers.) Like Web Push registration this isn&#39;t an error when the server has no APNs credentials configured (an admin saves them in the server&#39;s configuration -- see [`ApnsConfig`](#rellm-ApnsConfig) -- or, failing that, `APNS_KEY_ID`, `APNS_TEAM_ID` and `APNS_PRIVATE_KEY` are set in its environment): nothing is sent until it has. |
| UnregisterApnsDevice | [UnregisterApnsDeviceRequest](#rellm-UnregisterApnsDeviceRequest) | [.google.protobuf.Empty](#google-protobuf-Empty) | Unregisters a device token for the calling user, e.g. on sign-out. *Authenticated.* Not an error if it isn&#39;t registered. |
| RegisterFcmDevice | [RegisterFcmDeviceRequest](#rellm-RegisterFcmDeviceRequest) | [.google.protobuf.Empty](#google-protobuf-Empty) | Registers (or re-registers) an Android device running the native Rellm app (a Firebase Cloud Messaging registration token), so new Messages and fulfillment notes push a notification to it, as [`RegisterApnsDevice`](#grpc-api-RegisterApnsDevice) does for iPhones. *Authenticated.* The same token can be registered for several accounts (one per signed-in account on the device); re-registering updates it in place. Like [`RegisterApnsDevice`](#grpc-api-RegisterApnsDevice), the registration belongs to the session that made it and goes when that session does; the app registers again after every sign-in. Like the other push registrations this isn&#39;t an error when the server has no FCM credentials configured (an admin saves a service account in the server&#39;s configuration -- see [`FcmConfig`](#rellm-FcmConfig) -- or, failing that, `FCM_SERVICE_ACCOUNT_JSON` is set in its environment): nothing is sent until it has. |
| UnregisterFcmDevice | [UnregisterFcmDeviceRequest](#rellm-UnregisterFcmDeviceRequest) | [.google.protobuf.Empty](#google-protobuf-Empty) | Unregisters a registration token for the calling user, e.g. on sign-out. *Authenticated.* Not an error if it isn&#39;t registered. |
| CreateFollow | [Follow](#rellm-Follow) | [Follow](#rellm-Follow) | Follow (or request to follow) a user. *Authenticated.* |
| UpdateFollow | [Follow](#rellm-Follow) | [Follow](#rellm-Follow) | Used to approve follow requests. *Authenticated.* |
| DeleteFollow | [Follow](#rellm-Follow) | [.google.protobuf.Empty](#google-protobuf-Empty) | Unfollow (or unrequest) a user. *Authenticated.* |
| GetGroups | [GetGroupsRequest](#rellm-GetGroupsRequest) | [GetGroupsResponse](#rellm-GetGroupsResponse) | Gets Groups. *Publicly accessible **or** Authenticated.* Unauthenticated calls only return Groups of `GLOBAL_PUBLIC` visibility. |
| CreateGroup | [Group](#rellm-Group) | [Group](#rellm-Group) | Creates a group with the current user as its admin. *Authenticated.* Requires the `CREATE_GROUPS` permission. |
| UpdateGroup | [Group](#rellm-Group) | [Group](#rellm-Group) | Update a Groups&#39;s information, default membership permissions or moderation. *Authenticated.* Requires `ADMIN` permissions within the group, or `ADMIN` permissions for the user. |
| DeleteGroup | [Group](#rellm-Group) | [.google.protobuf.Empty](#google-protobuf-Empty) | Delete a Group. *Authenticated.* Requires `ADMIN` permissions within the group, or `ADMIN` permissions for the user. |
| GetMembers | [GetMembersRequest](#rellm-GetMembersRequest) | [GetMembersResponse](#rellm-GetMembersResponse) | Get Members (User&#43;Membership) of a Group. *Publicly accessible **or** Authenticated.* |
| CreateMembership | [Membership](#rellm-Membership) | [Membership](#rellm-Membership) | Requests to join a group (or joins it), or sends an invite to the user. *Authenticated.* Memberships and moderations are set to their defaults. |
| UpdateMembership | [Membership](#rellm-Membership) | [Membership](#rellm-Membership) | Update aspects of a user&#39;s membership. *Authenticated.* Updating permissions requires `ADMIN` permissions within the group, or `ADMIN` permissions for the user. Updating moderation (approving/denying/banning) requires the same, or `MODERATE_USERS` permissions within the group. |
| DeleteMembership | [Membership](#rellm-Membership) | [.google.protobuf.Empty](#google-protobuf-Empty) | Leave a group (or cancel membership request). *Authenticated.* |
| GetPosts | [GetPostsRequest](#rellm-GetPostsRequest) | [GetPostsResponse](#rellm-GetPostsResponse) | Gets Posts. *Publicly accessible **or** Authenticated.* Unauthenticated calls only return Posts of `GLOBAL_PUBLIC` visibility. |
| CreatePost | [Post](#rellm-Post) | [Post](#rellm-Post) | Creates a Post. *Authenticated.* |
| UpdatePost | [Post](#rellm-Post) | [Post](#rellm-Post) | Updates a Post. *Authenticated.* |
| DeletePost | [Post](#rellm-Post) | [Post](#rellm-Post) | (TODO) (Soft) deletes a Post. Returns the deleted version of the Post. *Authenticated.* |
| StarPost | [Post](#rellm-Post) | [Post](#rellm-Post) | Stars a Post of this server (or an event, through its own post). *Publicly accessible **or** Authenticated.* Only the request&#39;s `id` is read; the response is the request with the post&#39;s fresh star counts and `current_user_*` fields. (Both counts are 0 in the response to someone who can&#39;t see the post, here and in [`UnstarPost`](#grpc-api-UnstarPost), [`UnsavePost`](#grpc-api-UnsavePost) and their federated and media counterparts.)<br><br>*Authenticated*, the star is the user&#39;s: it is kept once per user with its time, counted in `Post.authenticated_star_count`, listed by [`GetStarredPosts`](#grpc-api-GetStarredPosts), and starring twice changes nothing. The user must be able to see the post. *Unauthenticated*, it only adds one to `Post.unauthenticated_star_count` (unless the server&#39;s `PostSettings.unauthenticated_star_counts_enabled` is off), and it is up to the client to remember it did. An access token that is no longer valid fails `UNAUTHENTICATED` rather than being counted anonymously.<br><br>A client starring on behalf of someone with several accounts should record *one* star, or that person is counted several times: with their account on the post&#39;s own server or network if they have one there, else with [`StarFederatedPost`](#grpc-api-StarFederatedPost) on one Rellm server they are signed in to, else unauthenticated. |
| UnstarPost | [Post](#rellm-Post) | [Post](#rellm-Post) | Takes back a star of [`StarPost`](#grpc-api-StarPost). *Publicly accessible **or** Authenticated.* *Authenticated*, it removes the user&#39;s own star (nothing happens if there is none; an anonymous star made earlier is taken back by calling this *without* credentials). *Unauthenticated*, it takes one off `Post.unauthenticated_star_count`, never below 0. |
| SavePost | [Post](#rellm-Post) | [Post](#rellm-Post) | Saves a Post of this server for later. *Authenticated.* Only the request&#39;s `id` is read. Saves are private: nobody but the user sees them, nobody is told and there is no count. |
| UnsavePost | [Post](#rellm-Post) | [Post](#rellm-Post) | Takes a Post out of the user&#39;s saved posts (nothing happens if it isn&#39;t there). *Authenticated.* |
| StarFederatedPost | [FederatedPostRequest](#rellm-FederatedPostRequest) | [FederatedPostStars](#rellm-FederatedPostStars) | Stars a post of another Rellm server, a Mastodon status or a Bluesky post as the current user *of this server*. *Authenticated.* The star is kept and counted only here, once per user, with its time; the post&#39;s own server or network isn&#39;t told. |
| UnstarFederatedPost | [FederatedPostRequest](#rellm-FederatedPostRequest) | [FederatedPostStars](#rellm-FederatedPostStars) | Takes back a star of [`StarFederatedPost`](#grpc-api-StarFederatedPost) (nothing happens if there is none). *Authenticated.* |
| SaveFederatedPost | [FederatedPostRequest](#rellm-FederatedPostRequest) | [FederatedPostStars](#rellm-FederatedPostStars) | Saves a post of another Rellm server, a Mastodon status or a Bluesky post for later. *Authenticated.* Private, like [`SavePost`](#grpc-api-SavePost). |
| UnsaveFederatedPost | [FederatedPostRequest](#rellm-FederatedPostRequest) | [FederatedPostStars](#rellm-FederatedPostStars) | Takes a federated post out of the user&#39;s saved posts (nothing happens if it isn&#39;t there). *Authenticated.* |
| GetFederatedStars | [GetFederatedStarsRequest](#rellm-GetFederatedStarsRequest) | [GetFederatedStarsResponse](#rellm-GetFederatedStarsResponse) | Gets how many of this server&#39;s accounts starred each of a list of posts from any network and, when asked about a single post, who they are. *Publicly accessible **or** Authenticated.* A client showing posts while several Rellm servers are switched on adds each server&#39;s counts to what the post&#39;s own server or network says. |
| GetStarredPosts | [GetStarredPostsRequest](#rellm-GetStarredPostsRequest) | [GetStarredPostsResponse](#rellm-GetStarredPostsResponse) | Gets the posts the current user starred, on this server and elsewhere, most recently starred first. *Authenticated.* |
| GetSavedPosts | [GetSavedPostsRequest](#rellm-GetSavedPostsRequest) | [GetSavedPostsResponse](#rellm-GetSavedPostsResponse) | Gets the posts the current user saved, on this server and elsewhere, most recently saved first. *Authenticated.* |
| SyncPost | [SyncPostRequest](#rellm-SyncPostRequest) | [Post](#rellm-Post) | Syncs (cross-posts) a Post to a SyncDestination. *Authenticated* (destination owner, or Admin), requires `SYNC_POSTS_TO_FACEBOOK` (or Admin). |
| DeletePostSyncDestination | [DeletePostSyncDestinationRequest](#rellm-DeletePostSyncDestinationRequest) | [.google.protobuf.Empty](#google-protobuf-Empty) | Removes a Post&#39;s sync (cross-post) to a SyncDestination, the reverse of [`SyncPost`](#grpc-api-SyncPost). *Authenticated* (destination owner, or Admin), requires `SYNC_POSTS_TO_FACEBOOK` (or Admin). |
| SetPostTags | [SetPostTagsRequest](#rellm-SetPostTagsRequest) | [Post](#rellm-Post) | Replaces the users tagged in a Post or Event (an event is tagged through its own post), returning the updated Post. *Authenticated* (the post&#39;s author, or Admin). See [`Tag`](#rellm-Tag) for how tags are moderated. |
| GetTags | [GetTagsRequest](#rellm-GetTagsRequest) | [GetTagsResponse](#rellm-GetTagsResponse) | Gets the Tags of the current user (posts and events they&#39;re tagged in), newest first, to approve or reject them. *Authenticated.* |
| UpdateTag | [Tag](#rellm-Tag) | [Tag](#rellm-Tag) | Approves (`APPROVED`) or rejects (`REJECTED`) a Tag of the current user -- identified by `post_id`, with `tagged_user.user_id` the current user -- and returns it. *Authenticated* (the tagged user). |
| GetGroupPosts | [GetGroupPostsRequest](#rellm-GetGroupPostsRequest) | [GetGroupPostsResponse](#rellm-GetGroupPostsResponse) | Get GroupPosts for a Post (and optional group). *Publicly accessible **or** Authenticated.* |
| CreateGroupPost | [GroupPost](#rellm-GroupPost) | [GroupPost](#rellm-GroupPost) | Cross-post a Post to a Group. *Authenticated.* |
| UpdateGroupPost | [GroupPost](#rellm-GroupPost) | [GroupPost](#rellm-GroupPost) | Group Moderators: Approve/Reject a GroupPost. *Authenticated.* |
| DeleteGroupPost | [GroupPost](#rellm-GroupPost) | [.google.protobuf.Empty](#google-protobuf-Empty) | Delete a GroupPost. *Authenticated.* |
| GetEvents | [GetEventsRequest](#rellm-GetEventsRequest) | [GetEventsResponse](#rellm-GetEventsResponse) | Gets Events. *Publicly accessible **or** Authenticated.* Unauthenticated calls only return Events of `GLOBAL_PUBLIC` visibility. |
| CreateEvent | [Event](#rellm-Event) | [Event](#rellm-Event) | Creates an Event. *Authenticated.* |
| UpdateEvent | [Event](#rellm-Event) | [Event](#rellm-Event) | Updates an Event. Automatically creates/updates/deletes child Occasions of the Event. *Authenticated.* Since Events are more complex structures, [`UpdateEventDetails`](#grpc-api-UpdateEventDetails), [`CreateNewOccasions`](#grpc-api-CreateNewOccasions), [`UpdateOccasions`](#grpc-api-UpdateOccasions), [`DeleteRemovedOccasions`](#grpc-api-DeleteRemovedOccasions) and [`DeleteOccasion`](#grpc-api-DeleteOccasion) are provided as separate RPCs to break down what happens during this request. |
| DeleteEvent | [Event](#rellm-Event) | [Event](#rellm-Event) | (Soft) deletes a Event. Returns the deleted version of the Event. *Authenticated.* |
| UpdateEventDetails | [Event](#rellm-Event) | [Event](#rellm-Event) | Updates only the [`Event`](#rellm-Event)&#39;s top-level details and those of its [`Post`](#rellm-Post) (not any [`Occasion`](#rellm-Occasion)s or their [`Post`](#rellm-Post)s). *Authenticated.* |
| CreateNewOccasions | [Event](#rellm-Event) | [Event](#rellm-Event) | Creates Occasions in an existing Event for every Occasion in the request that isn&#39;t already on the event. *Authenticated.* Any other Occasions in the request are ignored. |
| UpdateOccasions | [Event](#rellm-Event) | [Event](#rellm-Event) | Updates Occasions in an existing Event for every Occasion in the request that&#39;s already on the event. Any other Occasions in the request are ignored. *Authenticated.* |
| DeleteRemovedOccasions | [Event](#rellm-Event) | [Event](#rellm-Event) | Deletes Occasions in an existing Event that aren&#39;t present in the input Event. *Authenticated.* Careful: *every* occasion missing from the list goes, including ones the caller can&#39;t see (a private date owned by someone else) or that `GetEvents` didn&#39;t return. To delete a particular occasion, use [`DeleteOccasion`](#grpc-api-DeleteOccasion). |
| DeleteOccasion | [Occasion](#rellm-Occasion) | [Event](#rellm-Event) | Deletes the one [`Occasion`](#rellm-Occasion) named by `post.id` (its own [`Post`](#rellm-Post) is left behind) and no other, whether or not the caller can see the event&#39;s other occasions. `event_id` is optional; if set it must be the occasion&#39;s own event. Same permission as the other occasion edits (the event&#39;s owner, or `Admin`/`ModeratePosts`/`ModerateEvents`). Returns the [`Event`](#rellm-Event) with the occasions that remain. *Authenticated.* |
| GetSyncSources | [User](#rellm-User) | [GetSyncSourcesResponse](#rellm-GetSyncSourcesResponse) | Gets a user&#39;s SyncSources. *Authenticated* (self, or Admin for any user). |
| CreateSyncSource | [SyncSource](#rellm-SyncSource) | [SyncSource](#rellm-SyncSource) | Creates a SyncSource for the current user. *Authenticated*, requires `SYNC_EVENTS_FROM_ICS`/ `SYNC_POSTS_FROM_RSS`/`SYNC_POSTS_FROM_ATOM` (whichever matches `configuration`, or Admin). |
| UpdateSyncSource | [SyncSource](#rellm-SyncSource) | [SyncSource](#rellm-SyncSource) | Updates a SyncSource. *Authenticated* (owner, or Admin for any user&#39;s), requires `SYNC_EVENTS_FROM_ICS`/`SYNC_POSTS_FROM_RSS`/`SYNC_POSTS_FROM_ATOM` (whichever matches the effective `configuration` - the request&#39;s own if set, else the existing source&#39;s - or Admin). |
| DeleteSyncSource | [DeleteSyncSourceRequest](#rellm-DeleteSyncSourceRequest) | [.google.protobuf.Empty](#google-protobuf-Empty) | Deletes a SyncSource. *Authenticated* (owner, or Admin). |
| GetSyncDestinations | [User](#rellm-User) | [GetSyncDestinationsResponse](#rellm-GetSyncDestinationsResponse) | Gets a user&#39;s SyncDestinations. *Authenticated* (self, or Admin for any user). |
| CreateSyncDestination | [SyncDestination](#rellm-SyncDestination) | [SyncDestination](#rellm-SyncDestination) | Creates a SyncDestination for the current user. *Authenticated*, requires `SYNC_EVENTS_TO_FACEBOOK` or `SYNC_POSTS_TO_FACEBOOK` (or Admin). |
| UpdateSyncDestination | [SyncDestination](#rellm-SyncDestination) | [SyncDestination](#rellm-SyncDestination) | Updates a SyncDestination. *Authenticated* (owner, or Admin for any user&#39;s), requires `SYNC_EVENTS_TO_FACEBOOK` or `SYNC_POSTS_TO_FACEBOOK` (or Admin). |
| DeleteSyncDestination | [DeleteSyncDestinationRequest](#rellm-DeleteSyncDestinationRequest) | [.google.protobuf.Empty](#google-protobuf-Empty) | Deletes a SyncDestination. *Authenticated* (owner, or Admin). |
| SyncOccasion | [SyncOccasionRequest](#rellm-SyncOccasionRequest) | [Occasion](#rellm-Occasion) | Syncs (cross-posts) an Occasion to a SyncDestination. *Authenticated* (destination owner, or Admin), requires `SYNC_EVENTS_TO_FACEBOOK` (or Admin). |
| DeleteOccasionSyncDestination | [DeleteOccasionSyncDestinationRequest](#rellm-DeleteOccasionSyncDestinationRequest) | [.google.protobuf.Empty](#google-protobuf-Empty) | Removes an Occasion&#39;s sync (cross-post) to a SyncDestination, the reverse of [`SyncOccasion`](#grpc-api-SyncOccasion). *Authenticated* (destination owner, or Admin), requires `SYNC_EVENTS_TO_FACEBOOK` (or Admin). |
| GetAIProviders | [User](#rellm-User) | [GetAIProvidersResponse](#rellm-GetAIProvidersResponse) | Gets a user&#39;s AIProviders. *Authenticated* (self, or Admin for any user). |
| CreateAIProvider | [AIProvider](#rellm-AIProvider) | [AIProvider](#rellm-AIProvider) | Creates an AIProvider for the current user. *Authenticated*, requires `CREATE_AI_PROVIDERS` (or Admin). |
| UpdateAIProvider | [AIProvider](#rellm-AIProvider) | [AIProvider](#rellm-AIProvider) | Updates an AIProvider&#39;s name, provider, or credentials. *Authenticated* (owner, or Admin for any user&#39;s). |
| DeleteAIProvider | [DeleteAIProviderRequest](#rellm-DeleteAIProviderRequest) | [.google.protobuf.Empty](#google-protobuf-Empty) | Deletes an AIProvider (and its AIProviderGrants). *Authenticated* (owner, or Admin). |
| GrantAIProvider | [GrantAIProviderRequest](#rellm-GrantAIProviderRequest) | [AIProviderGrant](#rellm-AIProviderGrant) | Grants (or resets) another user&#39;s metered access to one of the current user&#39;s AIProviders. *Authenticated*, owner-only (no Admin override). |
| RevokeAIProvider | [RevokeAIProviderRequest](#rellm-RevokeAIProviderRequest) | [.google.protobuf.Empty](#google-protobuf-Empty) | Revokes another user&#39;s access to one of the current user&#39;s AIProviders. *Authenticated*, owner-only (no Admin override). |
| GetMarketProducts | [GetMarketProductsRequest](#rellm-GetMarketProductsRequest) | [GetMarketProductsResponse](#rellm-GetMarketProductsResponse) | Gets MarketProducts available for purchase on this server (`market.proto`). *Unauthenticated* -- admins additionally see delisted MarketProducts. |
| CreateMarketProduct | [MarketProduct](#rellm-MarketProduct) | [MarketProduct](#rellm-MarketProduct) | Creates a MarketProduct. *Authenticated*, requires Admin. |
| UpdateMarketProduct | [MarketProduct](#rellm-MarketProduct) | [MarketProduct](#rellm-MarketProduct) | Updates a MarketProduct&#39;s amount/currency/details/delisted_at. *Authenticated*, requires Admin. `type`/`period` are immutable after creation and are ignored if changed. |
| GetMarketSubscriptions | [GetMarketSubscriptionsRequest](#rellm-GetMarketSubscriptionsRequest) | [GetMarketSubscriptionsResponse](#rellm-GetMarketSubscriptionsResponse) | Gets MarketSubscriptions -- self-scoped (&#34;MY subscriptions&#34;, `GET_MARKET_SUBSCRIPTIONS_REQUEST_FOR_PURCHASE`, the default) for any authenticated caller, or every `PURCHASE_TYPE_RELLM_HOSTING` subscription across every buyer (`GET_MARKET_SUBSCRIPTIONS_REQUEST_FOR_FULFILLMENT_ADMIN`, backing `/market/fulfillment` -- see `RellmHostingSubscriptionDetails.fulfillment_status`&#39;s own doc) for an Admin. *Authenticated*. |
| MakeMarketPurchase | [MakeMarketPurchaseRequest](#rellm-MakeMarketPurchaseRequest) | [MakeMarketPurchaseResponse](#rellm-MakeMarketPurchaseResponse) | Starts (or resumes) buying a MarketProduct for the current user, returning a Stripe Checkout URL to redirect to. *Authenticated*. See `MakeMarketPurchaseRequest`&#39;s own doc -- no MarketPurchase/ MarketSubscription is created by this call itself, only once Stripe confirms payment via webhook. If the buyer already has a `SUBSCRIPTION_ACTIVE_BUT_CANCELED` subscription to the product, it is resumed on the spot instead (no checkout, no charge) -- see `MakeMarketPurchaseResponse.resumed_subscription`. |
| RedeemAppleTransaction | [RedeemAppleTransactionRequest](#rellm-RedeemAppleTransactionRequest) | [MarketSubscription](#rellm-MarketSubscription) | Records a purchase (or a renewal) the App Store completed. *Authenticated*. The native app sends the signed transaction StoreKit returned after `MakeMarketPurchase` with `PAYMENT_PROVIDER_APPLE`; the server verifies Apple&#39;s signature and certificate chain, that it is for this server&#39;s app and the product named by the purchase attempt (its `appAccountToken`), and that the token was issued to the caller -- then creates the subscription, applies the entitlement and returns it. Idempotent: redeeming a transaction already recorded returns its subscription. A transaction of an existing subscription (a renewal, or buying again after it lapsed) extends it instead. The App Store Server Notifications webhook (`POST /webhooks/apple`) reports the same events without the app running. |
| SyncApplePrice | [SyncApplePriceRequest](#rellm-SyncApplePriceRequest) | [SyncApplePriceResponse](#rellm-SyncApplePriceResponse) | Sets a product&#39;s App Store price from this server, through the App Store Connect API credentials in `ServerConfiguration.app_store_connect_config`. *Admin only*. The price is the lowest App Store price point at or above `MarketProduct.apple_amount` in the US base territory (the product must be priced in US dollars, and its `apple_product_id` must already exist in App Store Connect -- this sets its price, it doesn&#39;t create the product). A subscription&#39;s current subscribers keep the price they pay. Errors: `app_store_connect_not_configured`, `product_not_sold_in_app_store`, `apple_price_needs_usd`, `app_store_product_not_found`, `app_store_price_unavailable`, `app_store_connect_rejected` (Apple refused the credentials or the change). |
| SetUpAppStore | [SetUpAppStoreRequest](#rellm-SetUpAppStoreRequest) | [SetUpAppStoreResponse](#rellm-SetUpAppStoreResponse) | Connects this server&#39;s Market to an app in App Store Connect, through the same API credentials. *Admin only*. With no `bundle_id`, only lists the apps the credentials can see. With one, points that app&#39;s App Store Server Notifications (version 2, production and sandbox) at this server&#39;s `/webhooks/apple` and turns `AppleConfig` on for it. Errors: `app_store_connect_not_configured`, `app_store_app_not_found`, `app_store_notification_url_in_use`, `app_store_needs_public_host` (this server has no public address Apple could reach), and `SyncApplePrice`&#39;s. |
| CreateAppleProduct | [CreateAppleProductRequest](#rellm-CreateAppleProductRequest) | [CreateAppleProductResponse](#rellm-CreateAppleProductResponse) | Creates a product&#39;s in-app purchase in App Store Connect and saves its ID as `MarketProduct.apple_product_id`. *Admin only*. A monthly or annual product becomes an auto-renewable subscription in a subscription group of its own, a one-time product a non-consumable; each gets a name and description, and is offered in every territory at the prices Apple equates with `apple_amount`. A product that has an `apple_product_id` is created under it. Safe to repeat: what already exists is kept and only what is missing is added, so a call that failed halfway is finished by another. App Review&#39;s screenshot and the submission itself are left to App Store Connect. Errors: `apple_not_configured`, `app_store_product_mismatch` (a product with that ID and another period or type exists), `app_store_connect_busy` (Apple&#39;s request limit; try again later), and `SyncApplePrice`&#39;s. |
| GetAppleProductStatuses | [GetAppleProductStatusesRequest](#rellm-GetAppleProductStatusesRequest) | [GetAppleProductStatusesResponse](#rellm-GetAppleProductStatusesResponse) | How this server&#39;s products stand in App Store Connect right now: each one&#39;s App Review state and US price. *Admin only*. Asks Apple every time (several requests, out of the API key&#39;s hourly limit), so call it when an admin looks, not on a timer. Changes nothing. Errors: `apple_not_configured`, `app_store_app_not_found`, `app_store_connect_busy`, and `SyncApplePrice`&#39;s. |
| CancelMarketSubscription | [MarketSubscription](#rellm-MarketSubscription) | [MarketSubscription](#rellm-MarketSubscription) | Cancels a MarketSubscription by setting `canceled_at` to now -- entitlement (media storage quota, granted permissions, etc.) stays active until whichever is later of `renews_at`/`canceled_at`; the `renew_market_subscriptions` background job is what actually revokes it and sets `service_terminated_at`, once both have passed. *Authenticated* -- the subscription&#39;s own buyer, or an Admin. Refused (`manage_in_app_store`) for a subscription the App Store bills (`MarketSubscription.billed_by`): Apple keeps charging until the buyer cancels it in their App Store settings. |
| UpdateMarketSubscription | [MarketSubscription](#rellm-MarketSubscription) | [MarketSubscription](#rellm-MarketSubscription) | Appends to a MarketSubscription&#39;s own `fulfillment_notes` (any `PurchaseType` -- see `MediaStorageSubscriptionDetails.fulfillment_notes`; the request&#39;s `details` must be the variant matching the subscription&#39;s type; nothing else -- every other field, including `additional_information`, is immutable after purchase and silently ignored if changed) -- backs `/market/fulfillment`. A new entry must be appended (not inserted/reordered/removed) after whatever&#39;s already stored, and its `user_id` must match the caller&#39;s own -- the server stamps `created_at` itself, ignoring whatever the client sent. Its `note` text is required unless the entry also changes `fulfillment_status` from the previous entry&#39;s own value (see `FulfillmentNote.note`&#39;s own doc). `fulfillment_status` on the returned `RellmHostingSubscriptionDetails` is always the last appended entry&#39;s own value -- there&#39;s no way to set it independently of a note. *Authenticated*, requires Admin (for now -- see that field&#39;s own doc on why this may loosen to &#34;buyer, or Admin&#34; later). |
| MarkFulfillmentNotesRead | [MarkFulfillmentNotesReadRequest](#rellm-MarkFulfillmentNotesReadRequest) | [MarketSubscription](#rellm-MarketSubscription) | Marks all of a MarketSubscription&#39;s current `fulfillment_notes` read (any `PurchaseType`) by stamping its details&#39; `notes_last_read` with now. *Authenticated*, and only the subscription&#39;s own buyer (`PermissionDenied` otherwise -- even an Admin, since the marker is the buyer&#39;s) -- or, with `as_host_admin`, any Admin, moving their own `admin_notes_last_read` instead. Idempotent. Returns the updated subscription. |
| GenerateMedia | [GenerateMediaRequest](#rellm-GenerateMediaRequest) | [Media](#rellm-Media) | Generates (or edits, given reference `media_ids`) an image via one of the current user&#39;s AIModels, storing it as a new Media and, if `target` is set, attaching it to that Post/Event. *Authenticated* - caller must own or have been granted access to the chosen AIProvider, and (if `target` is set) have edit access to that Post/Event. A grantee (never the provider&#39;s own owner) spends real AIProviderGrant.tokens_remaining on every call - the provider&#39;s own reported token usage once generation succeeds, or (rejected before any request is even sent to the provider) a rough pre-flight estimate of the request&#39;s input cost alone, whichever catches an insufficient balance first. |
| GetRsvps | [GetRsvpsRequest](#rellm-GetRsvpsRequest) | [Rsvps](#rellm-Rsvps) | Gets Rsvps for an Occasion. *Publicly accessible **or** Authenticated.* |
| UpsertRsvp | [Rsvp](#rellm-Rsvp) | [Rsvp](#rellm-Rsvp) | Upsert an Rsvp. *Publicly accessible **or** Authenticated, with anonymous RSVP support.* See [Rsvp](#rellm-Rsvp) and [AnonymousAttendee](#rellm-AnonymousAttendee) for details. tl;dr: Anonymous RSVPs may updated/deleted with the `AnonymousAttendee.auth_token` returned by this RPC (the client should save this for the user, and ideally, offer a link with the token). |
| DeleteRsvp | [Rsvp](#rellm-Rsvp) | [.google.protobuf.Empty](#google-protobuf-Empty) | Delete an Rsvp. *Publicly accessible **or** Authenticated, with anonymous RSVP support.* |
| FederateProfile | [FederatedAccount](#rellm-FederatedAccount) | [FederatedAccount](#rellm-FederatedAccount) | Federate the current user&#39;s profile with another user profile. *Authenticated*. |
| DefederateProfile | [FederatedAccount](#rellm-FederatedAccount) | [.google.protobuf.Empty](#google-protobuf-Empty) | Authenticated*. |
| ExchangeMastodonCode | [ExchangeMastodonCodeRequest](#rellm-ExchangeMastodonCodeRequest) | [ExchangeMastodonCodeResponse](#rellm-ExchangeMastodonCodeResponse) | Finishes a sign-in to a Mastodon instance through the app this server&#39;s admin registered there ([`MastodonServer`](#rellm-MastodonServer)): exchanges the authorization code for an access token, adding the app&#39;s secret, which clients never see and Mastodon requires. *Publicly accessible* - connecting a Mastodon account needs no Rellm account - but only for the instances in `mastodon_servers`. Nothing is stored. Fails with `mastodon_server_not_configured` (no app registered for the instance), `mastodon_app_secret_missing`, `mastodon_app_rejected` (the instance refused the app ID/secret), `mastodon_code_rejected` (the code is expired or used, or doesn&#39;t match the verifier or redirect URI), `mastodon_request_failed`, or `too_many_mastodon_sign_ins` (too many at once; try again). |
| ConfigureServer | [ServerConfiguration](#rellm-ServerConfiguration) | [ServerConfiguration](#rellm-ServerConfiguration) | Configure the server (i.e. the response to [`GetServerConfiguration`](#grpc-api-GetServerConfiguration)). *Authenticated.* Requires `ADMIN` permissions. Editing `cluster_resources` additionally requires `EDIT_CLUSTER_SETTINGS` - see that field&#39;s own doc. Editing [`supported_contact_protocols`](#rellm-ServerConfiguration) is validated, not just stored -- see [`ContactProtocol`](#rellm-ContactProtocol)&#39;s own doc. |
| GetContactIntegrationsStatus | [.google.protobuf.Empty](#google-protobuf-Empty) | [ContactIntegrationsStatus](#rellm-ContactIntegrationsStatus) | Checks the health of every configured SMS and email provider *right now* by calling their APIs (and, for email, looking up SPF/DKIM/DMARC DNS records) -- see [`ContactIntegrationsStatus`](#rellm-ContactIntegrationsStatus). *Authenticated.* Requires `ADMIN` permissions. Slow (several outbound calls, made in parallel), so call it on demand, not on every page load. Never returns secrets. |
| GetServerFailures | [GetServerFailuresRequest](#rellm-GetServerFailuresRequest) | [GetServerFailuresResponse](#rellm-GetServerFailuresResponse) | Lists the panics and errors this server&#39;s processes recorded in the last 30 days -- in RPCs, web pages, background jobs and the server&#39;s own tasks (see [`ServerFailureSource`](#rellm-ServerFailureSource)) -- most recently seen first. *Authenticated.* Requires `ADMIN` permissions. |
| GetCustomCSS | [.google.protobuf.Empty](#google-protobuf-Empty) | [CustomCSSConfiguration](#rellm-CustomCSSConfiguration) | Gets the server&#39;s [`CustomCSSConfiguration`](#rellm-CustomCSSConfiguration), including the (potentially large) `custom_css` text -- the only RPC that returns it: [`GetServerConfiguration`](#grpc-api-GetServerConfiguration) carries the rest of the message (media, forced theme) but never loads the stylesheet. An unset configuration returns an empty one. *Publicly accessible.* |
| ConfigureCustomCSS | [CustomCSSConfiguration](#rellm-CustomCSSConfiguration) | [CustomCSSConfiguration](#rellm-CustomCSSConfiguration) | Sets the server&#39;s [`CustomCSSConfiguration`](#rellm-CustomCSSConfiguration), creating a new server configuration version (everything else is copied from the current one). Validated: at most 32 `media_ids`, each an existing `GLOBAL_PUBLIC` Media, at most 64 KiB of `custom_css`, and not both `force_light_theme` and `force_dark_theme`. An unset `custom_css` keeps the stored stylesheet. *Authenticated.* Requires `ADMIN` permissions. |
| DeleteLinkPreviewImages | [.google.protobuf.Empty](#google-protobuf-Empty) | [.google.protobuf.Empty](#google-protobuf-Empty) | Unlinks all generated link preview images (see [`MediaSettings.disable_link_preview_images`](#rellm-MediaSettings)) from their posts and makes every post with a link eligible for preview generation again -- including posts that had given up after repeated failures. The old preview media is orphaned, not deleted: it&#39;s removed from storage by the next [`DeleteUnownedMedia`](#grpc-api-DeleteUnownedMedia) run (the periodic `delete_unowned_media` job, or call it directly). *Authenticated.* Requires `ADMIN` permissions. |
| DeleteUnownedMedia | [.google.protobuf.Empty](#google-protobuf-Empty) | [.google.protobuf.Empty](#google-protobuf-Empty) | Deletes all Media with no owner (e.g. orphaned by [`DeleteLinkPreviewImages`](#grpc-api-DeleteLinkPreviewImages) or by deleted users) from object storage and the database, and removes it from any posts still referencing it. *Authenticated.* Requires `ADMIN` permissions. |
| LockClusterResources | [LockClusterResourcesRequest](#rellm-LockClusterResourcesRequest) | [LockClusterResourcesResponse](#rellm-LockClusterResourcesResponse) | Attempts to acquire one or more `ClusterResource` locks on behalf of `namespace_id`. *Not part of the authenticated-user auth system* - this is server-to-server, cluster-internal coordination, authorized *entirely* by the `cluster-shared-secret` gRPC metadata header matching this server&#39;s own stored [`ClusterResources.cluster_shared_secret`](#rellm-ClusterResources) - knowing the secret is what makes a caller entitled to treat this server as the conductor, regardless of what this server&#39;s own `ClusterResources.namespace_id`/`conductor_host` happen to say. Fails with `FAILED_PRECONDITION` if this server has no `cluster_resources` configured at all (nothing to check the secret against), and with `UNAUTHENTICATED` if the header is missing or doesn&#39;t match. See [`LockClusterResourcesResponse`](#rellm-LockClusterResourcesResponse) for the polling contract this expects of callers. |
| FreeClusterResources | [FreeClusterResourcesRequest](#rellm-FreeClusterResourcesRequest) | [.google.protobuf.Empty](#google-protobuf-Empty) | Releases resources previously acquired via [`LockClusterResources`](#grpc-api-LockClusterResources). *Publicly accessible **or** Authenticated* - unlike `LockClusterResources`, this accepts *either* the `cluster-shared-secret` header (same as `LockClusterResources`) *or* normal per-user auth, in which case the caller needs `EDIT_CLUSTER_SETTINGS` (see that permission&#39;s own doc) and the header is ignored entirely - this is what lets an admin free a stuck lock straight from the Cluster tab UI rather than needing shell access to the cluster&#39;s shared secret. See [`FreeClusterResourcesRequest`](#rellm-FreeClusterResourcesRequest)&#39;s own doc for its no-op-if-not-held behavior. |
| ResetData | [.google.protobuf.Empty](#google-protobuf-Empty) | [.google.protobuf.Empty](#google-protobuf-Empty) | Delete ALL Media, Posts, Groups and Users except the user who performed the RPC. *Authenticated.* Requires `ADMIN` permissions. Note: Server Configuration is not deleted. |
| StreamReplies | [Post](#rellm-Post) | [Post](#rellm-Post) stream | (TODO) Reply streaming interface. Currently just streams fake example data. |

 



<a name="authentication-proto"></a>
<p align="right"><a href="#top">Top</a></p>

## authentication.proto



<a name="rellm-AcceptPoliciesRequest"></a>

### AcceptPoliciesRequest
Request for [`AcceptPolicies`](#grpc-api-AcceptPolicies): the versions of the policies the user was shown, from
`ServerInfo.privacy_policy_updated_at` / `media_policy_updated_at`. An unset field accepts nothing.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| privacy_policy_updated_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) | optional |  |
| media_policy_updated_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) | optional |  |






<a name="rellm-AccessTokenRequest"></a>

### AccessTokenRequest
Request for a new access token using a refresh token.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| refresh_token | [string](#string) |  | The refresh token to use to request a new access token. |
| expires_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) | optional | Optional *requested* expiration time for the token. Server may ignore this. |
| device_name | [string](#string) | optional | The name of the device now using this refresh token, so the session&#39;s name follows its device (e.g. a browser or OS that has updated): recorded, replacing the session&#39;s current `RefreshTokenMetadata.device_name`, unless the user has renamed the session themself (`UpdateRefreshToken`). See `RefreshTokenMetadata.device_name` for the rules. If unset, the server describes the device from the request&#39;s `User-Agent`, as for a login; if that says nothing either, the current name is left as it is. |






<a name="rellm-AccessTokenResponse"></a>

### AccessTokenResponse
Returned when requesting access tokens.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| refresh_token | [ExpirableToken](#rellm-ExpirableToken) | optional | If a refresh token is returned, it should be stored: it is the *same* token that was sent, with a new, later expiration -- a refresh token with an expiration that is nearing it is renewed when used (a sliding expiry), so one used regularly never lapses. A refresh token that never expires (the default) is never returned here. |
| access_token | [ExpirableToken](#rellm-ExpirableToken) |  | The new access token. |






<a name="rellm-AccountSessions"></a>

### AccountSessions
One account and its sessions, as listed to an admin by `GetAccountSessions`.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| user | [Author](#rellm-Author) |  | The account: its ID, username, avatar and real name. |
| last_active_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) | optional | When the account was last active: the latest `last_active_at` of its sessions. |
| sessions | [RefreshTokenMetadata](#rellm-RefreshTokenMetadata) | repeated | The account&#39;s sessions (unexpired refresh tokens, without the tokens themselves), most recently active first. `is_this_device` marks the caller&#39;s own session when the account is theirs. |






<a name="rellm-CreateAccountRequest"></a>

### CreateAccountRequest
Request to create a new account. Three ways to prove who you are, which may be combined:

- **Password** (`password` set): the classic flow. One request creates the account.
- **Verified SMS** (`phone` set, server has `CREATE_ACCOUNT_WITH_SMS` enabled) and/or
- **Verified email** (`email` set, server has `CREATE_ACCOUNT_WITH_EMAIL` enabled).

When a server has `CREATE_ACCOUNT_WITH_SMS`/`CREATE_ACCOUNT_WITH_EMAIL` enabled (see
[`AuthenticationFeature`](#rellm-AuthenticationFeature)), every `phone`/`email` supplied here
**must be verified before the account is created**, using two requests with the same contact
methods:

1. Send the request *without* the matching `phone_verification_code`/`email_verification_code`.
   The contact method must have `consent_state` `CONTACT_CONSENT_GRANTED` (we&#39;re about to
   message it). The server sends a code to each unverified contact method and returns a
   [`RefreshTokenResponse`](#rellm-RefreshTokenResponse) with only `verification_challenge` set --
   no account exists yet.
2. Repeat the request with the codes filled in. If every code is correct, the account is
   created with those contact methods already verified (`verified_at` set), and tokens are
   returned as usual.

If `password` is empty the account is passwordless: it can only be logged into via SMS/email
(see [`LoginRequest`](#rellm-LoginRequest)), so at least one of `phone`/`email` must be given.
A contact method that is already verified on another account is rejected
(`contact_already_verified`). If the server doesn&#39;t have the matching `CREATE_ACCOUNT_WITH_*`
feature enabled, `phone`/`email` are saved *unverified* exactly as before.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| username | [string](#string) |  | Username for the account to be created. Must not exist. |
| password | [string](#string) |  | Password for the account to be created. Must be at least 8 characters, or empty to create a passwordless (SMS/email-login-only) account -- see this message&#39;s own doc. |
| email | [ContactMethod](#rellm-ContactMethod) | optional | Email to be used as a contact method. |
| phone | [ContactMethod](#rellm-ContactMethod) | optional | Phone number to be used as a contact method. |
| expires_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) | optional | Request an expiration time for the Auth Token returned. By default it will not expire. |
| device_name | [string](#string) | optional | The name of the device being used to create the account, shown in the user&#39;s list of sessions (`GetCurrentUserRefreshTokens`) and renameable there (`UpdateRefreshToken`). See `RefreshTokenMetadata.device_name` for the rules; if unset, the server describes the device from the request&#39;s `User-Agent` (e.g. &#34;Firefox 127 on Android 14&#34;). |
| phone_verification_code | [string](#string) | optional | Second-phase code sent to `phone` (via SMS) by the first phase of this request. See this message&#39;s own doc. |
| email_verification_code | [string](#string) | optional | Second-phase code sent to `email` by the first phase of this request. See this message&#39;s own doc. |
| accepted_privacy_policy_updated_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) | optional | The versions of the server&#39;s policies the person was shown and accepted before creating the account: `ServerInfo.privacy_policy_updated_at` and `media_policy_updated_at` as the client read them. Recorded with the account; a policy not echoed here (or changed since) is listed in the new user&#39;s `pending_policies`. |
| accepted_media_policy_updated_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) | optional |  |






<a name="rellm-CreateThirdPartyRefreshTokenRequest"></a>

### CreateThirdPartyRefreshTokenRequest
Request to create a new third-party refresh token. Unlike [`LoginRequest`](#rellm-LoginRequest) or [`CreateAccountRequest`](#rellm-CreateAccountRequest), the user must be logged in to create a third-party refresh token.

Generally, this is used to create a refresh token for another Rellm instance,
e.g., accessing `bullcity.social/jon`&#39;s data from `jonline.io`. On the web side, this is implemented as follows:

1. When the `bullcity.social` user wants to login on `jonline.io`, `bullcity.social` will redirect 
the user to `jonline.io/third_party_auth?to=bullcity.social`.
2. `jonline.io` will force the user to login if needed on this page.
3. `jonline.io` will prompt/warn the user, and then call this RPC to create a refresh &#43; access token for `bullcity.social`.
4. `jonline.io` will redirect the user back to `bullcity.social/third_party_auth?from=jonline.io&amp;token=&lt;Base64RefreshTokenResponse&gt;` with the refresh token POSTed in form data.
    * (`&lt;Base64RefreshTokenResponse&gt;` is a base64-encoded [`RefreshTokenResponse`](#rellm-RefreshTokenResponse) message.)
6. `bullcity.social` will ensure it can [`GetCurrentUser`](#grpc-api-GetCurrentUser) on `jonline.io` with its new auth token.
5. `bullcity.social` will replace the current location with `bullcity.social/third_party_auth?from=jonline.io`.
7. `bullcity.social` will use the access token to make requests to `jonline.io` (the same as with `bullcity.social`).

Note that refresh tokens


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| expires_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) | optional | The third-party refresh token&#39;s expiration time. |
| user_id | [string](#string) |  | The third-party refresh token&#39;s user ID. |
| device_name | [string](#string) |  | The third-party refresh token&#39;s device name. |






<a name="rellm-DeleteRefreshTokensRequest"></a>

### DeleteRefreshTokensRequest
Request to sign out of some of the current user&#39;s sessions, or of every other one.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| ids | [uint64](#uint64) | repeated | The refresh tokens (`RefreshTokenMetadata.id`) to delete, signing those devices out. Ones that are already gone (or aren&#39;t the caller&#39;s) are skipped; if none is left, the call fails with `refresh_token_not_found`. If neither this nor `others` is set, the *current* session&#39;s refresh token is deleted: the caller signs themself out. So never send an empty list meaning &#34;nothing to sign out&#34;. |
| others | [bool](#bool) |  | Delete every refresh token of the current user except the one making the request (&#34;sign out of all other devices&#34;). Mutually exclusive with `ids`. |






<a name="rellm-EmailLoginRequest"></a>

### EmailLoginRequest
Request to login via email. Two EmailLoginRequests are required to complete
a login.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| email | [string](#string) |  | The email address to be used for login (a leading `mailto:` is accepted; matched case-insensitively). Always required. Must be an address the account has verified. |
| code | [string](#string) | optional | Response code sent to the email address for the second phase of authentication. Must be valid. |
| expires_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) | optional | Request an expiration time for the Auth Token returned. By default it will not expire. |
| device_name | [string](#string) | optional | The name of the device being used to login, shown in the user&#39;s list of sessions (`GetCurrentUserRefreshTokens`) and renameable there (`UpdateRefreshToken`). See `RefreshTokenMetadata.device_name` for the rules; if unset, the server describes the device from the request&#39;s `User-Agent` (e.g. &#34;Firefox 127 on Android 14&#34;). |
| user_id | [string](#string) | optional | Only needed if (unusually) more than one account has this contact method verified: picks which account to log into. Otherwise ignored. |
| consent_to_contact | [bool](#bool) |  | Same as [`SMSLoginRequest.consent_to_contact`](#rellm-SMSLoginRequest), for the account&#39;s email `ContactMethod`. |






<a name="rellm-ExpirableToken"></a>

### ExpirableToken
Generic type for refresh and access tokens.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| token | [string](#string) |  | The secure token value. |
| expires_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) | optional | Optional expiration time for the token. If not set, the token will not expire. |






<a name="rellm-GetAccountSessionsRequest"></a>

### GetAccountSessionsRequest
Request for `GetAccountSessions`.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| limit | [uint32](#uint32) | optional | At most how many accounts to return, most recently active first. Default 100; at most 500. |






<a name="rellm-GetAccountSessionsResponse"></a>

### GetAccountSessionsResponse
Response for `GetAccountSessions`.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| accounts | [AccountSessions](#rellm-AccountSessions) | repeated | The accounts with sessions on this server, most recently active first. |
| has_more | [bool](#bool) |  | Whether more accounts have sessions than `limit` allowed (the least recently active are left out). |






<a name="rellm-LoginRequest"></a>

### LoginRequest
Request to login to an existing account. Exactly one of the `request` variants must be set.

`sms` and `email` logins are **two-phase**, and only work for a contact method that the account
has already *verified* (`ContactMethod.verified_at`, see
[`VerifyContactMethod`](#grpc-api-VerifyContactMethod)) and still consents to being contacted
through (`consent_state` `CONTACT_CONSENT_GRANTED`):

1. Send the request with no `code`. If an account matches, the server sends it a one-time code
   and returns a [`RefreshTokenResponse`](#rellm-RefreshTokenResponse) with only
   `verification_challenge` set. To avoid revealing which phone numbers/emails have accounts, the
   response looks the same whether or not an account matched.
2. Send the request again with the `code`. On success the response carries tokens and the user,
   as with a password login.

Codes are 6 digits, expire after 10 minutes, are limited to 5 wrong guesses, and can be re-sent
at most once a minute -- the same rules as [`ContactMethodVerification`](#rellm-ContactMethodVerification).
Servers advertise which login methods they allow in
[`ServerConfiguration.authentication_features`](#rellm-ServerConfiguration).


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| username_password | [UsernamePasswordLoginRequest](#rellm-UsernamePasswordLoginRequest) |  |  |
| sms | [SMSLoginRequest](#rellm-SMSLoginRequest) |  |  |
| email | [EmailLoginRequest](#rellm-EmailLoginRequest) |  |  |
| code_challenge | [string](#string) | optional | Signs in *on behalf of another client*: a successful login then answers `RefreshTokenResponse.sign_in_code` in place of tokens, and makes no session here. This is the `code_challenge` that client put in its link to this server&#39;s sign-in page (see &#34;Federated Authentication&#34; in the protocol docs): the base64url (unpadded) SHA-256 hash of a secret only it knows, 43 characters. Only a client that has the secret can turn the code into tokens ([`RedeemSignInCode`](#grpc-api-RedeemSignInCode)). The first phase of an SMS/email login ignores it. The session gets its name from the client that redeems the code, so `device_name` is not used, while `expires_at` applies to the session&#39;s refresh token as usual. |






<a name="rellm-RedeemSignInCodeRequest"></a>

### RedeemSignInCodeRequest
Request for [`RedeemSignInCode`](#grpc-api-RedeemSignInCode).


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| code | [string](#string) |  | `SignInCode.code`, as the sign-in page handed it back. |
| code_verifier | [string](#string) |  | The secret whose SHA-256 hash was the login&#39;s `code_challenge`: 43 to 128 characters from `A-Z a-z 0-9 - . _ ~` (as PKCE&#39;s `code_verifier`, RFC 7636). |
| device_name | [string](#string) | optional | The name of the device the session is for. See `RefreshTokenMetadata.device_name` for the rules; if unset, the server describes the device from the request&#39;s `User-Agent`, as for a login. |






<a name="rellm-RefreshTokenMetadata"></a>

### RefreshTokenMetadata
Metadata on a refresh token for the current user, used when managing refresh tokens as a user.
Does not include the token itself.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| id | [uint64](#uint64) |  | The DB ID of the refresh token. Used when deleting the token or updating the device_name. |
| expires_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) | optional | Expiration date of the refresh token. |
| device_name | [string](#string) | optional | The device name the refresh token is on. Set when signing in (`device_name` on `CreateAccountRequest`/the login requests, or else derived from the request&#39;s `User-Agent`), kept current by `AccessToken` (which takes a `device_name` too) until the user renames the session (`UpdateRefreshToken`), after which it stays as they set it. Unset if the server could make nothing of the request or the user cleared it. At most 100 characters, with surrounding whitespace and control characters removed. |
| is_this_device | [bool](#bool) |  | Whether the refresh token is associated with the current device (based on what user is making the request). |
| third_party | [bool](#bool) |  |  |
| created_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) | optional | When the refresh token was created, i.e. when this device signed in. |
| last_active_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) | optional | When the session was last active: the last time an access token was minted from its refresh token (a signed-in client does so whenever its short-lived access token runs out, so this is accurate to roughly the access token&#39;s own lifetime, 15 minutes). Equals `created_at` for a session that has only ever had its sign-in&#39;s access token. |
| push_registrations | [SessionPushRegistration](#rellm-SessionPushRegistration) | repeated | The push-notification registrations this session made -- the browser&#39;s Web Push subscription, an iOS app&#39;s APNs device, an Android app&#39;s FCM device -- which go when the session does (sign-out, a password reset, an expired session). Empty when the session never registered one. Registrations from before sessions were recorded belong to no session and aren&#39;t listed. |






<a name="rellm-RefreshTokenResponse"></a>

### RefreshTokenResponse
Returned when creating an account, logging in, or creating a third-party refresh token.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| refresh_token | [ExpirableToken](#rellm-ExpirableToken) |  | The persisted token the device should store and associate with the account. Used to request new access tokens. |
| access_token | [ExpirableToken](#rellm-ExpirableToken) |  | An initial access token provided for convenience. |
| user | [User](#rellm-User) |  | The user associated with the account that was created/logged into. |
| verification_challenge | [VerificationChallenge](#rellm-VerificationChallenge) | optional | Set *instead of* the tokens and `user` when this was the first phase of a two-phase [`LoginRequest`](#rellm-LoginRequest) (SMS/email) or [`CreateAccountRequest`](#rellm-CreateAccountRequest): a code was sent (or, for login, would have been -- see `LoginRequest`), and the client should prompt for it and repeat the request with the code filled in. |
| sign_in_code | [SignInCode](#rellm-SignInCode) | optional | Set *instead of* the tokens when this was a successful [`LoginRequest`](#rellm-LoginRequest) with a `code_challenge` (`user` still says who signed in). A server that predates it ignores the challenge and answers with tokens. |






<a name="rellm-ResetPasswordRequest"></a>

### ResetPasswordRequest
Request to reset a password.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| user_id | [string](#string) | optional | If not set, use the current user of the request. |
| password | [string](#string) |  | The new password to set. |
| current_password | [string](#string) | optional | The user&#39;s *current* password. Required when resetting one&#39;s own password on an account that has one -- it proves the person asking is the account&#39;s owner and not merely someone holding a copy of an access token (which also authorizes this RPC) -- and ignored when an Admin resets someone else&#39;s. Wrong guesses are limited: after a few within about fifteen minutes the account answers `too_many_attempts` (even to the right password) until that passes. An account with no password yet (see `User.has_password`) sets its first one without it. |
| verification_code | [string](#string) | optional | Setting a *first* password on an account that has none (see `User.has_password`) has no current password to present, so it requires proof of control of one of the account&#39;s verified sign-in contact methods instead -- an access token alone (they can leak in media URLs) must not be enough to claim an account. Two-phase, like SMS/email `Login`: call without this and the server texts/emails a code to those contact methods and fails with `verification_required` (or `verification_could_not_be_sent`, if nothing could be sent); call again with the code. Only contact methods verified *before the session making the request began* count, so one added and verified with a copied access token doesn&#39;t. Ignored when the account has a password (`current_password` applies) and for an Admin resetting someone else&#39;s. |






<a name="rellm-SMSLoginRequest"></a>

### SMSLoginRequest
Request to login via SMS. Two SMSLoginRequests are required to complete
a login.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| phone_number | [string](#string) |  | The phone number to be used for login, in E.164 format (`&#43;19195551234`); a leading `tel:` is accepted. Always required. Must be a phone number the account has verified. |
| code | [string](#string) | optional | Response code sent to the phone number via SMS for the second phase of authentication. Must be valid. |
| expires_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) | optional | Request an expiration time for the Auth Token returned. By default it will not expire. |
| device_name | [string](#string) | optional | The name of the device being used to login, shown in the user&#39;s list of sessions (`GetCurrentUserRefreshTokens`) and renameable there (`UpdateRefreshToken`). See `RefreshTokenMetadata.device_name` for the rules; if unset, the server describes the device from the request&#39;s `User-Agent` (e.g. &#34;Firefox 127 on Android 14&#34;). |
| user_id | [string](#string) | optional | Only needed if (unusually) more than one account has this contact method verified: picks which account to log into. Otherwise ignored. |
| consent_to_contact | [bool](#bool) |  | The person signing in attests that they consent to being sent one-time sign-in codes by SMS (the sign-in form&#39;s consent checkbox). Send it on **both** phases. Only matters when the matched account&#39;s phone `ContactMethod.consent_state` is not `CONTACT_CONSENT_GRANTED` (they unchecked it, or replied STOP): with it set, phase 1 sends the code anyway, and phase 2 -- once the code proves control of the phone number -- records the consent (`CONTACT_CONSENT_GRANTED`, with a server-timestamped `consent_history` entry). Without it, a contact method that doesn&#39;t consent is sent nothing (the response is unchanged, see [`LoginRequest`](#rellm-LoginRequest)). Never changes consent on its own: an unverified phase 2 changes nothing, so it can&#39;t be used to grant consent for a number you don&#39;t control. |






<a name="rellm-SessionPushRegistration"></a>

### SessionPushRegistration
One push-notification registration, as listed on the session that made it (`RefreshTokenMetadata.push_registrations`).
Describes where it delivers, never the secret endpoint or device token itself.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| channel | [SessionPushRegistration.Channel](#rellm-SessionPushRegistration-Channel) |  |  |
| target | [string](#string) |  | What it delivers to: for `WEB` the push service&#39;s host name (e.g. `fcm.googleapis.com`, `web.push.apple.com`); for `APNS` the app&#39;s bundle ID; for `FCM` the app&#39;s package name. |
| sandbox | [bool](#bool) |  | `APNS` only: the token is for Apple&#39;s sandbox (a development build) rather than production. |
| created_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) | optional | When the registration was made (registering again moves it to the newest session and resets this). |






<a name="rellm-SignInCode"></a>

### SignInCode
A one-time code standing for a completed sign-in, returned by [`Login`](#grpc-api-Login) in place of tokens when the
request has a `code_challenge`. It is safe to carry in a URL: it can be used once, soon, and only along with the secret
behind the challenge.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| code | [string](#string) |  | The code, for [`RedeemSignInCode`](#grpc-api-RedeemSignInCode). |
| expires_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) |  | When the code stops working (5 minutes after the login). |






<a name="rellm-UpdateRefreshTokenRequest"></a>

### UpdateRefreshTokenRequest
Request to rename a session&#39;s device.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| id | [uint64](#uint64) | optional | The session to rename (`RefreshTokenMetadata.id`); it must be one of the caller&#39;s own. If unset, the *current* session (the one making the request) is renamed. |
| device_name | [string](#string) |  | The new device name. Surrounding whitespace and control characters are removed, and it may be at most 100 characters (`device_name_too_long_max_100`); empty clears the name. |






<a name="rellm-UserRefreshTokensResponse"></a>

### UserRefreshTokensResponse
Response for `GetUserRefreshTokens` RPC. Returns all refresh tokens associated with the current user.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| refresh_tokens | [RefreshTokenMetadata](#rellm-RefreshTokenMetadata) | repeated | The refresh tokens associated with the current user. |






<a name="rellm-UsernamePasswordLoginRequest"></a>

### UsernamePasswordLoginRequest
Request to login with username &#43; password.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| username | [string](#string) |  | Username for the account to be logged into. Must exist. |
| password | [string](#string) |  | Password for the account to be logged into. |
| expires_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) | optional | Request an expiration time for the Auth Token returned. By default it will not expire. |
| device_name | [string](#string) | optional | The name of the device being used to login, shown in the user&#39;s list of sessions (`GetCurrentUserRefreshTokens`) and renameable there (`UpdateRefreshToken`). See `RefreshTokenMetadata.device_name` for the rules; if unset, the server describes the device from the request&#39;s `User-Agent` (e.g. &#34;Firefox 127 on Android 14&#34;). |
| user_id | [string](#string) | optional | (TODO) If provided, username is ignored and login is initiated via user_id instead. |






<a name="rellm-VerificationChallenge"></a>

### VerificationChallenge
Returned in [`RefreshTokenResponse.verification_challenge`](#rellm-RefreshTokenResponse) after the
first phase of an SMS/email login or account creation.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| sent_to | [string](#string) | repeated | The `tel:`/`mailto:` values a code was sent to, e.g. `[&#34;tel:&#43;19195551234&#34;]` -- shown to the user as &#34;We sent a code to ...&#34;. For login this echoes the requested value even when no account matched. |
| expires_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) |  | When the code(s) expire (10 minutes after being sent). |
| resend_available_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) |  | The earliest a new code can be requested for the same contact method. |





 


<a name="rellm-SessionPushRegistration-Channel"></a>

### SessionPushRegistration.Channel


| Name | Number | Description |
| ---- | ------ | ----------- |
| CHANNEL_UNKNOWN | 0 |  |
| WEB | 1 | A browser&#39;s Web Push subscription (`RegisterPushSubscription`). |
| APNS | 2 | An iOS/macOS app&#39;s Apple Push device (`RegisterApnsDevice`). |
| FCM | 3 | An Android app&#39;s Firebase Cloud Messaging device (`RegisterFcmDevice`). |


 

 

 



<a name="visibility_moderation-proto"></a>
<p align="right"><a href="#top">Top</a></p>

## visibility_moderation.proto


 


<a name="rellm-Moderation"></a>

### Moderation
Nearly everything in Rellm has one or more `Moderation`s on it.

From a high level:

- A [`User`](#rellm-User) has a `moderation` that determines whether they can log in (and their visibility per their `visibility`).
  (This is poorly enforced currently! Fix it if you want!)
    - This is managed by `people_settings.default_moderation` in [`ServerConfiguration`](#rellm-ServerConfiguration).
      A default of `UNMODERATED` means that all users can log in. A default of `PENDING`
      means that all users must be approved by a moderator/admin before they can log in.
- A [`Follow`](#rellm-Follow) has a `target_user_moderation` that determines whether the [`User`](#rellm-User) is following the [`Group`](#rellm-Group).
   - It is managed by `default_follow_moderation` in the targeted [`User`](#rellm-User).
- A [`Group`](#rellm-Group) has a `moderation` that determines whether the [`Group`](#rellm-Group) is visible to users (per its `visibility`).
    - This is managed by `group_settings.default_moderation` in [`ServerConfiguration`](#rellm-ServerConfiguration).
- A [`Membership`](#rellm-Membership) has a `group_moderation` and `user_moderation` that determine whether
  the [`Group`](#rellm-Group) admins and/or the invited user has approved the [`Membership`](#rellm-Membership), respectively.
    - User invites to [`Group`](#rellm-Group)s (i.e. the `user_moderation`) always start as `PENDING`.
      The group side of this is managed by `default_membership_moderation` of the [`Group`](#rellm-Group) in question.
- A [`Post`](#rellm-Post) has a `moderation` that determines whether the [`Post`](#rellm-Post) is visible to users (per its `visibility`).
    - This is managed by `post_settings.default_moderation` in [`ServerConfiguration`](#rellm-ServerConfiguration).
- A [`GroupPost`](#rellm-GroupPost) has a `moderation` that determines whether the admins/mods of the [`Group`](#rellm-Group) has approved the [`Post`](#rellm-Post) (or [`Post`](#rellm-Post)-descended thing like [`Event`](#rellm-Event)s).
- [`Event`](#rellm-Event)s and further objects contain a [`Post`](#rellm-Post) and thus inherit its `moderation` and
  related [`GroupPost`](#rellm-GroupPost) behavior, for &#34;Group Events.&#34;

| Name | Number | Description |
| ---- | ------ | ----------- |
| MODERATION_UNKNOWN | 0 | A moderation that is not known to the protocol. (Likely, the client and server use different versions of the Rellm protocol.) |
| UNMODERATED | 1 | Subject has not been moderated and is visible to all users. |
| PENDING | 2 | Subject is awaiting moderation and not visible to any users. |
| APPROVED | 3 | Subject has been approved by moderators and is visible to all users. |
| REJECTED | 4 | Subject has been rejected by moderators and is not visible to any users. |



<a name="rellm-Visibility"></a>

### Visibility
Visibility in Rellm is a complex topic. There are several different types of visibility, 
and each type of entity ([`User`](#rellm-User), [`Media`](#rellm-Media), [`Group`](#rellm-Group), then [`Post`](#rellm-Post)/[`Event`](#rellm-Event)/etc. with common logic)
has different rules for visibility.

From the top down, the rules break down as follows:

- Even a `PRIVATE` entity is always visible to the user who owns it.
    - For [`Group`](#rellm-Group)s, this means all full members of the [`Group`](#rellm-Group).
    - For [`User`](#rellm-User)s, this is confusing and there is a whole [`PrivateUserStrategy`](#rellm-PrivateUserStrategy) thing
      in [`ServerConfiguration`](#rellm-ServerConfiguration) for this.
- A `LIMITED` entity is visible to to the owner(s) and any explicitly associated
  [`User`](#rellm-User)s and [`Group`](#rellm-Group)s. Generally, this only applies to [`Post`](#rellm-Post)/[`Event`](#rellm-Event)/etc. entities.
  Associations exist via [`UserPost`](#rellm-UserPost)s and [`GroupPost`](#rellm-GroupPost)s.
    - This is currently only implemented for [`Group`](#rellm-Group)s and [`GroupPost`](#rellm-GroupPost)s. There are some
      choices to be made about how to implement this for [`User`](#rellm-User)s and [`UserPost`](#rellm-UserPost)s, and whether
      `DIRECT` should be a separate visibility type.
- A `SERVER_PUBLIC` entity is visible to all authenticated users.
- A `GLOBAL_PUBLIC` entity is visible to the open internet.

| Name | Number | Description |
| ---- | ------ | ----------- |
| VISIBILITY_UNKNOWN | 0 | A visibility that is not known to the protocol. (Likely, the client and server use different versions of the Rellm protocol.) |
| PRIVATE | 1 | Subject is only visible to the user who owns it. |
| LIMITED | 2 | Subject is only visible to explictly associated Groups and Users. See: [`GroupPost`](#rellm-GroupPost) and [`UserPost`](#rellm-UserPost). |
| SERVER_PUBLIC | 3 | Subject is visible to all authenticated users. |
| GLOBAL_PUBLIC | 4 | Subject is visible to all users on the internet. |
| DIRECT | 5 | [TODO] Subject is visible to explicitly-associated Users. Only applicable to Posts and Events. For Users, this is the same as LIMITED. See: [`UserPost`](#rellm-UserPost). |
| LICENSED | 6 | Only applicable to [`Media`](#rellm-Media). The media&#39;s metadata is discoverable by logged-in users (like `SERVER_PUBLIC`) -- or by anyone, if `MediaSettings.licensed_media_visible_globally` is set -- but its full-quality bytes are only served to the owner, admins, and holders of an active [`License`](#rellm-License). Everyone else gets the `UNLICENSED_PREVIEW_MEDIUM` conversion. |


 

 

 



<a name="permissions-proto"></a>
<p align="right"><a href="#top">Top</a></p>

## permissions.proto


 


<a name="rellm-Permission"></a>

### Permission
Rellm Permissions are a set of permissions that can be granted directly to [`User`](#rellm-User)s and [`Membership`](#rellm-Membership)s.
(A [`Membership`](#rellm-Membership) is the link between a [`Group`](#rellm-Group) and a [`User`](#rellm-User).)

Subsets of these permissions are also applicable to anonymous users via [`anonymous_user_permissions` in `ServerConfiguration`](#rellm-ServerConfiguration),
and to Group non-members via [`non_member_permissions` in `Group`](#rellm-Group), as well as others documented there.

| Name | Number | Description |
| ---- | ------ | ----------- |
| PERMISSION_UNKNOWN | 0 | A permission that could not be read using the Rellm protocol. (Perhaps, a permission from a newer Rellm version.) |
| VIEW_USERS | 1 | Allow the user to view profiles with `SERVER_PUBLIC` Visibility. Allow anonymous users to view profiles with `GLOBAL_PUBLIC` Visibility (when configured as an anonymous user permission). |
| PUBLISH_USERS_LOCALLY | 2 | Allow the user to publish profiles with `SERVER_PUBLIC` Visibility. This generally only applies to the user&#39;s own profile, except for Admins. |
| PUBLISH_USERS_GLOBALLY | 3 | Allow the user to publish profiles with `GLOBAL_PUBLIC` Visibility. This generally only applies to the user&#39;s own profile, except for Admins. |
| MODERATE_USERS | 4 | Allow the user to grant `VIEW_POSTS`, `CREATE_POSTS`, `VIEW_EVENTS` and `CREATE_EVENTS` permissions to users. |
| FOLLOW_USERS | 5 | Allow the user to follow other users. |
| GRANT_BASIC_PERMISSIONS | 6 | Allow the user to grant Basic Permissions to other users. &#34;Basic Permissions&#34; are defined by your [`ServerConfiguration`](#rellm-ServerConfiguration)&#39;s `basic_user_permissions`. |
| VIEW_GROUPS | 10 | Allow the user to view groups with `SERVER_PUBLIC` visibility. Allow anonymous users to view groups with `GLOBAL_PUBLIC` visibility (when configured as an anonymous user permission). |
| CREATE_GROUPS | 11 | Allow the user to create groups. |
| PUBLISH_GROUPS_LOCALLY | 12 | Allow the user to give groups `SERVER_PUBLIC` visibility. |
| PUBLISH_GROUPS_GLOBALLY | 13 | Allow the user to give groups `GLOBAL_PUBLIC` visibility. |
| MODERATE_GROUPS | 14 | The Moderate Groups permission makes a user effectively an admin of *any* group. |
| JOIN_GROUPS | 15 | Allow the user to (potentially request to) join groups of `SERVER_PUBLIC` or higher visibility. |
| INVITE_GROUP_MEMBERS | 16 | Allow the user to invite other users to groups. Only applicable as a Group permission (not at the User level). |
| VIEW_POSTS | 20 | As a user permission, allow the user to view posts with `SERVER_PUBLIC` or higher visibility. As a group permission, allow the user to view [`GroupPost`](#rellm-GroupPost)s whose [`Post`](#rellm-Post)s have `LIMITED` or higher visibility. Allow anonymous users to view posts with `GLOBAL_PUBLIC` visibility (when configured as an anonymous user permission). |
| CREATE_POSTS | 21 | As a user permission, allow the user to create [`Post`](#rellm-Post)s of `PRIVATE` and `LIMITED` visibility. As a group permission, allow the user to create [`GroupPost`](#rellm-GroupPost)s for `POST` and `FEDERATED_POST` [`PostContext`](#rellm-PostContext)s.. |
| PUBLISH_POSTS_LOCALLY | 22 | Allow the user to publish posts with `SERVER_PUBLIC` visibility. |
| PUBLISH_POSTS_GLOBALLY | 23 | Allow the user to publish posts with `GLOBAL_PUBLIC` visibility. |
| MODERATE_POSTS | 24 | Allow the user to moderate posts. |
| REPLY_TO_POSTS | 25 | Allow the user to reply to posts. |
| EDIT_POST_TITLES_AND_LINKS | 26 | Allow the user to edit post titles and/or links. |
| VIEW_EVENTS | 30 | As a user permission, allow the user to view posts with `SERVER_PUBLIC` or higher visibility. As a group permission, allow the user to view [`GroupPost`](#rellm-GroupPost)s whose [`Event`](#rellm-Event) [`Post`](#rellm-Post)s have `LIMITED` or higher visibility. Allow anonymous users to view events with `GLOBAL_PUBLIC` visibility (when configured as an anonymous user permission). |
| CREATE_EVENTS | 31 | As a user permission, allow the user to create [`Event`](#rellm-Event)s of `PRIVATE` and `LIMITED` visibility. As a group permission, allow the user to create [`GroupPost`](#rellm-GroupPost)s for `EVENT` and `FEDERATED_OCCASION` [`PostContext`](#rellm-PostContext)s.. |
| PUBLISH_EVENTS_LOCALLY | 32 | Allow the user to publish events with `SERVER_PUBLIC` visibility. |
| PUBLISH_EVENTS_GLOBALLY | 33 | Allow the user to publish events with `GLOBAL_PUBLIC` visibility. |
| MODERATE_EVENTS | 34 | Allow the user to moderate events. |
| RSVP_TO_EVENTS | 35 | Allow the user to RSVP to events that allow RSVPs. |
| VIEW_MEDIA | 40 | Allow the user to view media with `SERVER_PUBLIC` or higher visibility. *Not currently enforced.* Allow anonymous users to view media with `GLOBAL_PUBLIC` visibility (when configured as an anonymous user permission). *Not currently enforced.* |
| CREATE_MEDIA | 41 | Allow the user to create media of `PRIVATE` and `LIMITED` visibility. *Not currently enforced.* |
| PUBLISH_MEDIA_LOCALLY | 42 | Allow the user to publish media with `SERVER_PUBLIC` visibility. *Not currently enforced.* |
| PUBLISH_MEDIA_GLOBALLY | 43 | Allow the user to publish media with `GLOBAL_PUBLIC` visibility. *Not currently enforced.* |
| MODERATE_MEDIA | 44 | Allow the user to moderate events. |
| READ_PERSONAL_MESSAGES | 50 |  |
| READ_ALL_SYSTEM_MESSAGES | 51 |  |
| CREATE_AI_PROVIDERS | 60 | Allow the user to create/update their own [`AIProvider`](#rellm-AIProvider)s (see `ai_providers.proto`) and grant/revoke other users&#39; access to them. |
| SYNC_EVENTS_FROM_ICS | 700 | Allow the user to create/update [`SyncSource`](#rellm-SyncSource)s (iCal subscriptions) that synchronize [`Event`](#rellm-Event)s in. |
| SYNC_POSTS_FROM_RSS | 701 | Allow the user to create/update [`SyncSource`](#rellm-SyncSource)s (RSS subscriptions) that synchronize [`Post`](#rellm-Post)s in. |
| SYNC_POSTS_FROM_ATOM | 702 | Allow the user to create/update [`SyncSource`](#rellm-SyncSource)s (Atom subscriptions) that synchronize [`Post`](#rellm-Post)s in. |
| SYNC_EVENTS_TO_FACEBOOK | 1000 | Allow the user to create/update [`SyncDestination`](#rellm-SyncDestination)s that cross-post Occasions to a connected Facebook Page, and to sync Occasions to them. |
| SYNC_POSTS_TO_FACEBOOK | 1001 | Allow the user to create/update [`SyncDestination`](#rellm-SyncDestination)s that cross-post Posts to a connected Facebook Page, and to sync Posts to them. |
| SYNC_EVENTS_TO_INSTAGRAM | 1010 | Allow the user to create/update [`SyncDestination`](#rellm-SyncDestination)s that cross-post Occasions to a connected Instagram Business/Creator account, and to sync Occasions to them. |
| SYNC_POSTS_TO_INSTAGRAM | 1011 | Allow the user to create/update [`SyncDestination`](#rellm-SyncDestination)s that cross-post Posts to a connected Instagram Business/Creator account, and to sync Posts to them. |
| SYNC_EVENTS_TO_MASTODON | 1020 | Allow the user to create/update [`SyncDestination`](#rellm-SyncDestination)s that cross-post Occasions to a connected Mastodon account, and to sync Occasions to them. |
| SYNC_POSTS_TO_MASTODON | 1021 | Allow the user to create/update [`SyncDestination`](#rellm-SyncDestination)s that cross-post Posts to a connected Mastodon account, and to sync Posts to them. |
| SYNC_EVENTS_TO_BLUESKY | 1030 | Allow the user to create/update [`SyncDestination`](#rellm-SyncDestination)s that cross-post Occasions to a connected Bluesky account, and to sync Occasions to them. |
| SYNC_POSTS_TO_BLUESKY | 1031 | Allow the user to create/update [`SyncDestination`](#rellm-SyncDestination)s that cross-post Posts to a connected Bluesky account, and to sync Posts to them. |
| SYNC_EVENTS_TO_X_TWITTER | 1040 | Allow the user to create/update [`SyncDestination`](#rellm-SyncDestination)s that cross-post Occasions to a connected X (Twitter) account, and to sync Occasions to them. |
| SYNC_POSTS_TO_X_TWITTER | 1041 | Allow the user to create/update [`SyncDestination`](#rellm-SyncDestination)s that cross-post Posts to a connected X (Twitter) account, and to sync Posts to them. |
| SYNC_EVENTS_TO_THREADS | 1050 | Allow the user to create/update [`SyncDestination`](#rellm-SyncDestination)s that cross-post Occasions to a connected Threads account, and to sync Occasions to them. |
| SYNC_POSTS_TO_THREADS | 1051 | Allow the user to create/update [`SyncDestination`](#rellm-SyncDestination)s that cross-post Posts to a connected Threads account, and to sync Posts to them. |
| BUSINESS | 9998 | Indicates the user is a business. Used purely for display purposes. |
| RUN_BOTS | 9999 | Allow the user to run bots. There is no enforcement of this permission (yet), but it lets other users know that the user is allowed to run bots. |
| ADMIN | 10000 | Marks the user as an admin. In the context of user permissions, allows the user to configure the server, moderate/update visibility/permissions to any [`User`](#rellm-User), [`Group`](#rellm-Group), [`Post`](#rellm-Post) or [`Event`](#rellm-Event). In the context of group permissions, allows the user to configure the group, modify members and member permissions, and moderate [`GroupPost`](#rellm-GroupPost)s and `GroupEvent`s. |
| VIEW_PRIVATE_CONTACT_METHODS | 10001 | Allow the user to view the private contact methods of other users. Kept separate from `ADMIN` to allow for more fine-grained privacy control. |
| EDIT_CLUSTER_SETTINGS | 10002 | Allow the user to edit [`ServerConfiguration.cluster_resources`](#rellm-ClusterResources) via [`ConfigureServer`](#grpc-api-ConfigureServer). `cluster_resources` is otherwise visible (read-only) to any `ADMIN` - this permission gates *editing* it specifically, on top of `ADMIN`, since misconfiguring it (wrong `conductor_host`/`cluster_shared_secret`) affects cluster-mates this admin may not operate. Kept separate from `ADMIN` the same way `VIEW_PRIVATE_CONTACT_METHODS` is, and deliberately *not* grantable via [`UpdateUser`](#grpc-api-UpdateUser) like other permissions - only settable directly in the database (e.g. via the `set_permission` binary), so granting it is always a deliberate operator action, never a side effect of a normal admin-managing-admins flow. |
| EDIT_SERVER_MEDIA_ALLOCATION | 10003 | Allow the user to edit [`MediaSettings.server_media_allocation_bytes`](#rellm-MediaSettings) via [`ConfigureServer`](#grpc-api-ConfigureServer). Raising this cap changes how much total Media storage the server will accept across every user, so - same reasoning as `EDIT_CLUSTER_SETTINGS` above - it&#39;s kept separate from `ADMIN` and deliberately *not* grantable via [`UpdateUser`](#grpc-api-UpdateUser), only settable directly in the database (e.g. via the `set_permission` binary). |
| VIEW_SERVER_LOGS | 10004 | Allow the user to read the server&#39;s recent logs via [`GetServerLogs`](#grpc-api-GetServerLogs).<br><br>Server logs can contain other users&#39; usernames, IP addresses and request details, and error output (panics, failed connections) that can echo server configuration. So - same reasoning as `EDIT_CLUSTER_SETTINGS` and `EDIT_SERVER_MEDIA_ALLOCATION` above - this is kept separate from `ADMIN` and `ADMIN` does **not** imply it: `GetServerLogs` requires this permission *exactly*. It is also deliberately *not* grantable via [`UpdateUser`](#grpc-api-UpdateUser) - an `UpdateUser` request can neither grant nor revoke it, it is always carried forward from what the user already has - and is only settable directly in the database (e.g. via the `set_permission` binary), so granting it is always a deliberate operator action.<br><br>Clients should recognize and display it (e.g. on a user&#39;s profile) but must **not** offer it in &#34;grant permission&#34; pickers. |


 

 

 



<a name="users-proto"></a>
<p align="right"><a href="#top">Top</a></p>

## users.proto



<a name="rellm-ContactConsentChange"></a>

### ContactConsentChange
A single entry in a [`ContactMethod.consent_history`](#rellm-ContactMethod), recording that its
`consent_state` became `state` as of `changed_at`. Our ultimate consent state is always the
`state` of the most recent (last) entry in `consent_history` --
[`ContactMethod.consent_state`](#rellm-ContactMethod) is just a denormalized copy of it, kept
for convenient access without walking the history.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| state | [ContactConsentState](#rellm-ContactConsentState) |  | The [`ContactConsentState`](#rellm-ContactConsentState) the `ContactMethod` was changed to. |
| changed_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) |  | When this change took effect. Always the server&#39;s own time as of the [`UpdateUser`](#grpc-api-UpdateUser) call that made the change -- any `changed_at` sent by a client is ignored. |






<a name="rellm-ContactMethod"></a>

### ContactMethod
A contact method for a user (`tel:` or `mailto:`). SMS verification via
[`StartContactMethodVerification`](#grpc-api-StartContactMethodVerification)/
[`VerifyContactMethod`](#grpc-api-VerifyContactMethod), backed by whichever of
[`TwilioConfig`](#rellm-TwilioConfig)/[`BirdConfig`](#rellm-BirdConfig)/
[`TelnyxConfig`](#rellm-TelnyxConfig) the server has enabled -- see `supported_by_server` below,
and [`ContactProtocol`](#rellm-ContactProtocol) for the corresponding server-wide toggle.
`mailto:` has no verification provider yet.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| value | [string](#string) | optional | Either a valid `mailto:` or valid `tel:` URL. |
| visibility | [Visibility](#rellm-Visibility) |  | The visibility of the contact method. |
| supported_by_server | [bool](#bool) |  | Server-side flag indicating whether the server can verify (and otherwise interact via) the contact method. Always computed server-side (never trusted from client input) -- `true` iff this value&#39;s scheme (`tel:`/`mailto:`) is the corresponding [`ContactProtocol`](#rellm-ContactProtocol) currently listed in `ServerConfiguration.supported_contact_protocols` (see the [`ServerConfiguration`](#rellm-ServerConfiguration) message). `users.proto` deliberately never imports `server_configuration.proto` (server configuration is kept abstracted from the rest of the protocol), so this relationship exists only in backend logic (`contact_verification::contact_protocol_supported`, called from `update_user.rs`) and in this doc comment, not as a formal schema reference. |
| verified_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) | optional | Time the contact method was verified. Indicates the user has completed verification of the contact method. Verification requires `supported_by_server` to be `true`, and is set by [`VerifyContactMethod`](#grpc-api-VerifyContactMethod) on a correct code. |
| verification_in_progress | [ContactMethodVerification](#rellm-ContactMethodVerification) | optional | Set while an SMS verification code has been sent and not yet confirmed, expired, or exhausted -- populated by [`StartContactMethodVerification`](#grpc-api-StartContactMethodVerification) and cleared by a successful [`VerifyContactMethod`](#grpc-api-VerifyContactMethod) (which sets `verified_at` instead) or by expiry/too-many-attempts. See [`ContactMethodVerification`](#rellm-ContactMethodVerification) for its own fields. |
| consent_state | [ContactConsentState](#rellm-ContactConsentState) |  | Whether the user currently consents to being contacted via this `ContactMethod` (e.g. by SMS, for `tel:` values) by external services -- see `docs/contact_integrations.md`. External services (Twilio/Bird/Telnyx) may not contact the user unless this is `CONTACT_CONSENT_GRANTED` -- this includes [`StartContactMethodVerification`](#grpc-api-StartContactMethodVerification)&#39;s own outbound verification SMS, which fails with `contact_consent_not_granted` until consent is granted, even though the user is the one requesting the send. Defaults to `CONTACT_CONSENT_REVOKED` (proto3&#39;s zero value) so a `ContactMethod` with no explicit consent action is treated as not-consented. Settable via the [`UpdateUser`](#grpc-api-UpdateUser) RPC -- same self-or-`ADMIN` gate as `value`/ `visibility` (see `update_user.rs`&#39;s `admin || self_update` check), not restricted further; every change appends a new entry to `consent_history` (server-timestamped, never trusted from client input). Only ever sent to the `ContactMethod`&#39;s own owner or an `ADMIN` -- unlike `value`, never relaxed by `VIEW_PRIVATE_CONTACT_METHODS`; every other viewer sees this blanked to `CONTACT_CONSENT_REVOKED` regardless of the `ContactMethod`&#39;s own `visibility`. |
| consent_history | [ContactConsentChange](#rellm-ContactConsentChange) | repeated | Append-only history of every `consent_state` change, oldest first. Not directly modifiable -- the server appends to it whenever [`UpdateUser`](#grpc-api-UpdateUser) changes `consent_state`, using the server&#39;s own time for [`ContactConsentChange.changed_at`](#rellm-ContactConsentChange) regardless of what the client sends. Same owner-or-`ADMIN`-only visibility as `consent_state` (blanked to empty for every other viewer). |
| use_for_sign_in | [bool](#bool) | optional | Whether this contact method can be used to sign in (the SMS/email codes of [`LoginRequest`](#rellm-LoginRequest)). Only ever `true` for a *verified* contact method: [`UpdateUser`](#grpc-api-UpdateUser) can switch it on only once `verified_at` is set -- and only if that was *before the session making the request began* (`sign_in_contact_needs_fresh_session` otherwise: sign in again first), so a copied access token can&#39;t add a contact method of its own, verify it and sign in with it -- and editing `value` (which un-verifies) switches it off. A contact method verified at [`CreateAccount`](#grpc-api-CreateAccount) is made a sign-in method implicitly. Turning it off, or removing/changing the contact method while it is on, is refused with `password_required_for_sign_in` unless the account has a password ([`User.has_password`](#rellm-User)) -- otherwise the account could be left with no way in. Unset (as sent by clients that predate this field) means &#34;leave it as it is&#34; in an `UpdateUser`. |






<a name="rellm-ContactMethodVerification"></a>

### ContactMethodVerification
Encapsulates verification of a [`ContactMethod`](#rellm-ContactMethod). Verification cannot
begin until contact consent (`ContactMethod.consent_state`) is granted -- see
[`StartContactMethodVerification`](#grpc-api-StartContactMethodVerification).


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| verification_code | [string](#string) |  | Never serialized to gRPC by the backend. Only stored server-side; a client&#39;s own attempt to verify goes through [`VerifyContactMethodRequest.code`](#rellm-VerifyContactMethodRequest) instead, not this field. |
| verification_started_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) |  |  |
| attempts | [int32](#int32) |  | Number of failed [`VerifyContactMethod`](#grpc-api-VerifyContactMethod) attempts against `verification_code` since it was sent. Capped (see that RPC&#39;s own doc) to prevent brute-forcing the 6-digit code within its expiry window. |






<a name="rellm-Follow"></a>

### Follow



| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| user_id | [string](#string) |  | The follower in the relationship. |
| target_user_id | [string](#string) |  | The user being followed. |
| target_user_moderation | [Moderation](#rellm-Moderation) |  | Tracks whether the target user needs to approve the follow. |
| created_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) |  | The time the follow was created. |
| updated_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) | optional | The time the follow was last updated. |






<a name="rellm-GetUsersRequest"></a>

### GetUsersRequest
Request to get one or more users by a variety of parameters.
Supported parameters depend on `listing_type`.

- `{listing_type: USERS_TEXT_SEARCH, search_text:}`
    - Full-text search across accessible users&#39; username, real name, and bio.
- `{listing_type: FOLLOWERS_TEXT_SEARCH, search_text:, user_id:}` (and the
  `FOLLOWING_TEXT_SEARCH`/`FRIENDS_TEXT_SEARCH`/`FOLLOW_REQUESTS_TEXT_SEARCH` equivalents)
    - Scopes that same full-text search to `user_id`&#39;s followers/following/friends/follow
      requests, same relationship rules as the non-search `listing_type`.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| username | [string](#string) | optional | The username to search for. Substrings are supported. |
| user_id | [string](#string) | optional | The user ID to search for. |
| search_text | [string](#string) | optional | Full-text search query, matched against the user&#39;s username/real name/bio. Required (and only used) when `listing_type` is `USERS_TEXT_SEARCH` or one of the `*_TEXT_SEARCH` variants. |
| page | [int32](#int32) | optional | The page of results to return. Pages are 0-indexed. |
| listing_type | [UserListingType](#rellm-UserListingType) |  | The number of results to return per page. |






<a name="rellm-GetUsersResponse"></a>

### GetUsersResponse
Response to a [`GetUsersRequest`](#rellm-GetUsersRequest).


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| users | [User](#rellm-User) | repeated | The users matching the request. |
| has_next_page | [bool](#bool) | optional | Whether another page of users follows (the next `page` number). Unset by a server that predates it (then a full page of 1000 is the only sign there may be more). |






<a name="rellm-Membership"></a>

### Membership
Model for a user&#39;s membership in a group. Memberships are generically
included as part of User models when relevant in Rellm, but UIs should use the group_id
to reconcile memberships with groups.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| user_id | [string](#string) |  | The member (or requested/invited member). |
| group_id | [string](#string) |  | The group the membership pertains to. |
| permissions | [Permission](#rellm-Permission) | repeated | Valid Membership Permissions are: `VIEW_POSTS`, `CREATE_POSTS`, `MODERATE_POSTS`, `VIEW_EVENTS`, CREATE_EVENTS, `MODERATE_EVENTS`, `ADMIN`, `RUN_BOTS`, and `MODERATE_USERS` |
| group_moderation | [Moderation](#rellm-Moderation) |  | Tracks whether group moderators need to approve the membership. |
| user_moderation | [Moderation](#rellm-Moderation) |  | Tracks whether the user needs to approve the membership. |
| created_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) |  | The time the membership was created. |
| updated_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) | optional | The time the membership was last updated. |






<a name="rellm-PendingPolicies"></a>

### PendingPolicies
Which of the server&#39;s policies are waiting for a user&#39;s acceptance. A field is set only if that policy is pending, to
the version pending (`ServerInfo.privacy_policy_updated_at` / `media_policy_updated_at`).


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| privacy_policy_updated_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) | optional |  |
| media_policy_updated_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) | optional |  |






<a name="rellm-SaveSubdomainSettingsRequest"></a>

### SaveSubdomainSettingsRequest
Request for [`SaveSubdomainSettings`](#grpc-api-SaveSubdomainSettings).


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| subdomain_settings | [SubdomainSettings](#rellm-SubdomainSettings) |  | The new settings. Only `share_content_from_followers`/`_following`/`_friends`, `custom_css_configuration`, `custom_frontend_host`, `site_name`, `site_short_name`, `site_description`, `custom_tabs`, `site_logo`, `site_colors`, `site_privacy_policy`, `site_media_policy`, and `disable_countabilibar` are read -- `subdomain_of`/`subdomain` are server-assigned and ignored. Each of the optional ones keeps its stored value when unset, so a save of one thing (the stylesheet, the name, the tabs) never needs to carry the rest. |
| keep_sharing_settings | [bool](#bool) |  | When true, `subdomain_settings.share_content_from_*` are ignored and the stored toggles are kept -- for a save that only changes the stylesheet (the Theme tab), so a stale copy of the toggles can&#39;t undo a change made elsewhere. |






<a name="rellm-SetUserSubdomainRequest"></a>

### SetUserSubdomainRequest
Request for [`SetUserSubdomain`](#grpc-api-SetUserSubdomain).


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| user_id | [string](#string) |  | The ID of the user to enable/disable a subdomain for. |
| enabled | [bool](#bool) |  | True to enable the subdomain without a subscription; false to withdraw that grant (a subscription, if the user has one, keeps the subdomain enabled). |






<a name="rellm-User"></a>

### User
Model for a Rellm user. This user may have [`Media`](#rellm-Media), [`Group`](#rellm-Group) [`Membership`](#rellm-Membership)s,
[`Post`](#rellm-Post)s, [`Event`](#rellm-Event)s, and other objects associated with them.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| id | [string](#string) |  | Permanent string ID for the user. Will never contain a `@` symbol. |
| username | [string](#string) |  | Impermanent string username for the user. Will never contain a `@` symbol. |
| real_name | [string](#string) |  | The user&#39;s real name. |
| email | [ContactMethod](#rellm-ContactMethod) | optional | The user&#39;s email address. |
| phone | [ContactMethod](#rellm-ContactMethod) | optional | The user&#39;s phone number. |
| permissions | [Permission](#rellm-Permission) | repeated | The user&#39;s permissions. See [`Permission`](#rellm-Permission) for details. |
| avatar | [MediaReference](#rellm-MediaReference) | optional | The user&#39;s avatar. Note that its visibility is managed by the User and thus it may not be accessible to the current user. |
| bio | [string](#string) |  | The user&#39;s bio. |
| media_storage_limit_bytes | [uint64](#uint64) | optional | The maximum number of bytes this user&#39;s Media (see `Media.sizes[].size_bytes`) may collectively occupy in storage. Enforced by `POST /media` (see `Media`&#39;s own doc), which rejects an upload that would push `media_storage_bytes_used` over this limit with an HTTP 413 and a plaintext error body. Unset means unlimited. |
| media_storage_bytes_used | [uint64](#uint64) |  | The total size, in bytes, of every stored copy (original plus any converted sizes) of every Media item this user owns -- the sum of `Media.sizes[].size_bytes` across all their Media. A denormalized counter, recomputed (never trusted from client input) after every operation that could change it -- upload, delete, size conversion, `DeleteMediaSizes` -- by `backend/src/logic/user_counts.rs`&#39;s `update_media_storage_used`, and self-healed on an interval by `bin/update_user_counts.rs` the same way every other denormalized `User` counter (`follower_count`, `post_count`, etc.) is. |
| visibility | [Visibility](#rellm-Visibility) |  | User visibility is a bit different from Post visibility. LIMITED means the user can only be seen by users they follow (as opposed to Posts&#39; individualized visibilities). PRIVATE visibility means no one can see the user. See server_configuration.proto for details about PRIVATE users&#39; ability to creep. |
| moderation | [Moderation](#rellm-Moderation) |  | The user&#39;s moderation status. See [`Moderation`](#rellm-Moderation) for details. |
| default_follow_moderation | [Moderation](#rellm-Moderation) |  | Only PENDING or UNMODERATED are valid. |
| follower_count | [int32](#int32) | optional | The number of users following this user. |
| following_count | [int32](#int32) | optional | The number of users this user is following. |
| friend_count | [int32](#int32) | optional | The number of users this user mutually follows (and is followed by). |
| group_count | [int32](#int32) | optional | The number of groups this user is a member of. |
| post_count | [int32](#int32) | optional | The number of posts this user has made. |
| response_count | [int32](#int32) | optional | The number of responses to [`Post`](#rellm-Post)s and [`Event`](#rellm-Event)s this user has made. |
| event_count | [int32](#int32) | optional | The number of events this user has created. |
| occasion_count | [int32](#int32) | optional | The number of occasions this user has created (across all of their events). |
| current_user_follow | [Follow](#rellm-Follow) | optional | Presence indicates the current user is following or has a pending follow request for this user. |
| target_current_user_follow | [Follow](#rellm-Follow) | optional | Presence indicates this user is following or has a pending follow request for the current user. |
| current_group_membership | [Membership](#rellm-Membership) | optional | Returned by [`GetMembers`](#grpc-api-GetMembers) calls, for use when managing [`Group`](#rellm-Group) [`Membership`](#rellm-Membership)s. The [`Membership`](#rellm-Membership) should match the [`Group`](#rellm-Group) from the originating [`GetMembersRequest`](#rellm-GetMembersRequest), providing whether the user is a member of that [`Group`](#rellm-Group), has been invited, requested to join, etc.. |
| federated_profiles | [FederatedAccount](#rellm-FederatedAccount) | repeated | Federated profiles for the user. *Not always loaded.* This is a list of profiles from other servers that the user has connected to their account. Managed by the user via `Federate` |
| sync_destinations | [SyncDestination](#rellm-SyncDestination) | repeated | The target user&#39;s own linked SyncDestinations (e.g. Facebook Pages). Populated by [`GetUsers`](#grpc-api-GetUsers)&#39; single-user lookups (by username or by user_id) when the viewer is the target user themselves (and holds `SYNC_EVENTS_TO_FACEBOOK` or `SYNC_POSTS_TO_FACEBOOK`) or an Admin, and by [`Login`](#grpc-api-Login)/[`CreateAccount`](#grpc-api-CreateAccount)/[`GetCurrentUser`](#grpc-api-GetCurrentUser) (always a self-view) - always empty otherwise, including via every other [`GetUsers`](#grpc-api-GetUsers) listing type. |
| sync_sources | [SyncSource](#rellm-SyncSource) | repeated | The target user&#39;s own [`SyncSource`](#rellm-SyncSource)s. Unlike `sync_destinations`, also populated for the target user themselves *or an Admin* across every [`GetUsers`](#grpc-api-GetUsers) listing type (not just single-user lookups) - e.g. an Admin&#39;s `EVERYONE` listing gets every returned user&#39;s sources filled in, batch-loaded in one query rather than per-user. Also populated by [`Login`](#grpc-api-Login)/[`CreateAccount`](#grpc-api-CreateAccount)/[`GetCurrentUser`](#grpc-api-GetCurrentUser) (always a self-view). Always empty for any other viewer. |
| ai_models | [AIModel](#rellm-AIModel) | repeated | Every [`AIProvider`](#rellm-AIProvider) model the target user may currently call - their own providers&#39; models, plus any models granted to them on other users&#39; providers (see [`AIModel`](#rellm-AIModel)). Gated and populated the same way as `sync_sources` (target user themselves, or an Admin, across any [`GetUsers`](#grpc-api-GetUsers) listing type, plus [`Login`](#grpc-api-Login)/[`CreateAccount`](#grpc-api-CreateAccount)/[`GetCurrentUser`](#grpc-api-GetCurrentUser)). |
| market_subscriptions | [MarketSubscription](#rellm-MarketSubscription) | repeated | The target user&#39;s own MarketSubscriptions (`market.proto`), each with its own `billing_history`. Gated and populated the same way as `ai_models`/`sync_sources` (target user themselves, or an Admin, across any [`GetUsers`](#grpc-api-GetUsers) listing type, plus [`Login`](#grpc-api-Login)/[`CreateAccount`](#grpc-api-CreateAccount)/[`GetCurrentUser`](#grpc-api-GetCurrentUser)). |
| has_password | [bool](#bool) |  | Whether the account has a password it can sign in with. `false` for an account created without one (a passwordless SMS/email account) until a password is set with [`ResetPassword`](#grpc-api-ResetPassword). While `false`, a sign-in [`ContactMethod`](#rellm-ContactMethod) can&#39;t be turned off, changed or removed. Only sent to the user themselves or an `ADMIN`; `true` for everyone else (so it&#39;s never read as a signal). |
| subdomain | [UserSubdomain](#rellm-UserSubdomain) | optional | The user&#39;s Rellm Subdomain -- see [`UserSubdomain`](#rellm-UserSubdomain). Gated and populated the same way as `market_subscriptions` (target user themselves, or an Admin, across any [`GetUsers`](#grpc-api-GetUsers) listing type, plus `Login`/`CreateAccount`/`GetCurrentUser`); unset for everyone else, and ignored by [`UpdateUser`](#grpc-api-UpdateUser) -- use [`SaveSubdomainSettings`](#grpc-api-SaveSubdomainSettings) and [`SetUserSubdomain`](#grpc-api-SetUserSubdomain). |
| friend_tag_moderation | [Moderation](#rellm-Moderation) |  | Whether *friends* (mutual follows) may tag this user in their posts and events without their approval. Only `UNMODERATED` (friends&#39; tags are approved automatically) or `PENDING` (the default: every tag waits for the user&#39;s approval, see [`Tag`](#rellm-Tag)) are valid. Tags from anyone who isn&#39;t a friend always need approval. Only sent to the user themselves or an `ADMIN` (everyone else sees `PENDING`), and only changed by the user themselves (or an `ADMIN`) through [`UpdateUser`](#grpc-api-UpdateUser). |
| pending_policies | [PendingPolicies](#rellm-PendingPolicies) | optional | The server&#39;s policies that changed since this user last accepted them, which a client should show and then accept with [`AcceptPolicies`](#grpc-api-AcceptPolicies). Unset when there is nothing to accept. Computed by the server, sent only to the user themself (by `Login`, `CreateAccount`, `GetCurrentUser` and `AcceptPolicies`), and ignored by [`UpdateUser`](#grpc-api-UpdateUser). |
| created_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) |  | The time the user was created. |
| updated_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) | optional | The time the user was last updated. |






<a name="rellm-UserSubdomain"></a>

### UserSubdomain
Model for a user&#39;s follow of another user.
A user&#39;s Rellm Subdomain (`jon.bullcity.social` for `bullcity.social/jon`), stored on the user -- the settings, who may
use them and why. A subdomain is *enabled* while the user holds an in-force `PURCHASE_TYPE_SUBDOMAIN`
[`MarketSubscription`](#rellm-MarketSubscription) (`subscribed`) **or** an `ADMIN` enabled it for them
(`granted_by_admin`, [`SetUserSubdomain`](#grpc-api-SetUserSubdomain)) -- no subscription needed. The user edits the
settings with [`SaveSubdomainSettings`](#grpc-api-SaveSubdomainSettings) while it is enabled; they are kept when it
lapses, so re-enabling brings the old theme and toggles back.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| settings | [SubdomainSettings](#rellm-SubdomainSettings) |  | The settings. `subdomain_of`/`subdomain` are set while the user holds the label (always the user&#39;s lower-cased username, fixed when first enabled, released when the subdomain stops being enabled); `custom_css` is never carried here -- read it with `GetCustomCSS` on the subdomain&#39;s own host. |
| enabled | [bool](#bool) |  | Whether the subdomain resolves right now: `subscribed || granted_by_admin`. |
| subscribed | [bool](#bool) |  | The user holds an in-force (not canceled-and-lapsed) `PURCHASE_TYPE_SUBDOMAIN` subscription. |
| granted_by_admin | [bool](#bool) |  | An `ADMIN` enabled the subdomain for this user without a subscription. |






<a name="rellm-VerifyContactMethodRequest"></a>

### VerifyContactMethodRequest
Request for [`VerifyContactMethod`](#grpc-api-VerifyContactMethod).


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| value | [string](#string) |  | The `tel:` or `mailto:` value being verified -- must match the current user&#39;s own stored `phone`/`email` value. |
| code | [string](#string) |  | The code the user was sent by `StartContactMethodVerification`. |





 


<a name="rellm-ContactConsentState"></a>

### ContactConsentState
Whether a user has consented to being contacted (e.g. via SMS/email sent by external services)
through a given [`ContactMethod`](#rellm-ContactMethod). See
[`ContactMethod.consent_state`](#rellm-ContactMethod).

| Name | Number | Description |
| ---- | ------ | ----------- |
| CONTACT_CONSENT_REVOKED | 0 | The user has not consented, or has revoked a prior consent. External services may not use this `ContactMethod` to contact the user. |
| CONTACT_CONSENT_GRANTED | 1 | The user currently consents to being contacted via this `ContactMethod`. |



<a name="rellm-UserListingType"></a>

### UserListingType
Ways of listing users.

| Name | Number | Description |
| ---- | ------ | ----------- |
| EVERYONE | 0 | Get all users. |
| FOLLOWING | 1 | Get users the current user is following. |
| FRIENDS | 2 | Get users who follow and are followed by the current user. |
| FOLLOWERS | 3 | Get users who follow the current user. |
| FOLLOW_REQUESTS | 4 | Get users who have requested to follow the current user. |
| USERS_TEXT_SEARCH | 5 | Returns users matching the full-text `search_text` query, scoped the same way `EVERYONE` is. Requires `search_text` parameter.<br><br>Named `USERS_TEXT_SEARCH` (not the bare `TEXT_SEARCH` used by [`PostListingType`](#rellm-PostListingType)) because proto3 enum values share a single namespace across the whole `rellm` package (C&#43;&#43; scoping rules) - [`PostListingType`](#rellm-PostListingType) already claimed `TEXT_SEARCH`. |
| FOLLOWERS_TEXT_SEARCH | 6 | Scopes `TEXT_SEARCH` to users following `user_id`. Requires `search_text` and `user_id`. |
| FOLLOWING_TEXT_SEARCH | 7 | Scopes `TEXT_SEARCH` to users `user_id` follows. Requires `search_text` and `user_id`. |
| FRIENDS_TEXT_SEARCH | 8 | Scopes `TEXT_SEARCH` to `user_id`&#39;s friends (mutual follows). Requires `search_text` and `user_id`. |
| FOLLOW_REQUESTS_TEXT_SEARCH | 9 | Scopes `TEXT_SEARCH` to the signed-in caller&#39;s pending follow requests. Requires `search_text`. |
| ADMINS | 10 | [TODO] Gets admins for a server. |


 

 

 



<a name="media-proto"></a>
<p align="right"><a href="#top">Top</a></p>

## media.proto



<a name="rellm-Author"></a>

### Author
Post/authorship-centric version of User. UI can cross-reference user details from its own
cache (for things like admin/bot icons).

Lives in `media.proto` (rather than `users.proto`, where it used to live, or its own
`authors.proto`, split out from `users.proto` for a time) because `Author.avatar` needs
`MediaReference` and `Media`/`MediaReference` need `Author` (see this field&#39;s own doc) --
mutually recursive types belong in the same file, since `protoc` rejects circular *file*
imports even though the recursive *types* themselves are perfectly valid. `users.proto`
(`User.sync_destinations`) and `sync.proto` (`SyncDestination.owner`, `SyncSource.owner`) both
depend on this without depending on each other, via their own `import &#34;media.proto&#34;` (both
already needed it anyway, for `User.avatar`/`Media`-shaped fields).


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| user_id | [string](#string) |  | Permanent string ID for the user. Will never contain a `@` symbol. |
| username | [string](#string) | optional | Impermanent string username for the user. Will never contain a `@` symbol. |
| avatar | [MediaReference](#rellm-MediaReference) | optional | The user&#39;s avatar. |
| real_name | [string](#string) | optional |  |
| permissions | [Permission](#rellm-Permission) | repeated |  |






<a name="rellm-GetMediaRequest"></a>

### GetMediaRequest
Valid GetMediaRequest formats:
- `{user_id: abc123}` - Gets the media of the given user that the current user can see. IE:
    - *all* of the current user&#39;s own media
    - `GLOBAL_PUBLIC` media (and `LICENSED`, if `MediaSettings.licensed_media_visible_globally`) for the user if the current user is not logged in.
    - `LICENSED` media too for any logged-in user.
    - `SERVER_PUBLIC` media for the user if the current user is logged in.
    - `LIMITED` media for the user if the current user is following the user.
- `{media_id: abc123}` - Gets the media with the given ID, if visible to the current user.
- `{}` (neither `media_id` nor `user_id`) - Browses *all* media on the server visible to the current user
  (never other users&#39; `PRIVATE`/`LIMITED` media), newest first -- the basis of the Media/Video/Audio pages.
  Combine with `content_type` and/or `search_text`.

`content_type` and `search_text` also narrow `{user_id: ...}` requests.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| media_id | [string](#string) | optional | Returns the single media item with the given ID. |
| user_id | [string](#string) | optional | Returns all media items for the given user. |
| content_type | [string](#string) | optional | Filters by the original upload&#39;s MIME content type. Either exact (`video/mp4`) or a wildcard subtype (`audio/*`, `video/*`, `image/*`). Backed by an indexed column. |
| search_text | [string](#string) | optional | Full-text search over name, credits (artist, album, composer, ...) and description -- see `MediaMetadata`&#39;s doc for field weighting. Prefix-matches, like `GetPosts`&#39; `TEXT_SEARCH`. Results are ranked by match quality, then recency. |
| page | [uint32](#uint32) |  |  |






<a name="rellm-GetMediaResponse"></a>

### GetMediaResponse



| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| media | [Media](#rellm-Media) | repeated |  |
| has_next_page | [bool](#bool) |  |  |






<a name="rellm-GetMediaStarsRequest"></a>

### GetMediaStarsRequest
Asks one server how many of its accounts starred some media items, and -- for a single item -- who.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| media_ids | [string](#string) | repeated | Media IDs (see [`MediaStarRequest`](#rellm-MediaStarRequest)), this server&#39;s and others&#39; in any mix; at most 500. One that isn&#39;t valid is left out of the answer. |
| page | [uint32](#uint32) |  | With exactly one `media_ids`, the page of `starred_by` to return (100 users per page). Defaults to 0. Ignored otherwise. |






<a name="rellm-GetMediaStarsResponse"></a>

### GetMediaStarsResponse
See [`GetMediaStars`](#grpc-api-GetMediaStars).


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| stars | [MediaStars](#rellm-MediaStars) | repeated | One entry per requested item, in the order asked, zeroes included; an ID given twice is answered once. An item of this server that the caller can&#39;t see is left out. |
| starred_by | [MediaStar](#rellm-MediaStar) | repeated | Who starred the item, newest star first. *Only set when exactly one item was asked about*, and only naming users whose profile the caller may see, exactly as [`GetFederatedStarsResponse`](#rellm-GetFederatedStarsResponse)`.starred_by` does. |
| has_next_page | [bool](#bool) |  | Whether another page of `starred_by` follows. |






<a name="rellm-GetSavedMediaRequest"></a>

### GetSavedMediaRequest
Gets the media the current user saved.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| page | [uint32](#uint32) |  | The page of results to return (100 items per page). Defaults to 0. |






<a name="rellm-GetSavedMediaResponse"></a>

### GetSavedMediaResponse
The media the current user saved, most recently saved first.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| media | [MarkedMedia](#rellm-MarkedMedia) | repeated |  |
| has_next_page | [bool](#bool) |  | Whether another page follows (the next `page` number). |






<a name="rellm-GetStarredMediaRequest"></a>

### GetStarredMediaRequest
Gets the media the current user starred.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| page | [uint32](#uint32) |  | The page of results to return (100 items per page). Defaults to 0. |






<a name="rellm-GetStarredMediaResponse"></a>

### GetStarredMediaResponse
The media the current user starred, most recently starred first.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| media | [MarkedMedia](#rellm-MarkedMedia) | repeated |  |
| has_next_page | [bool](#bool) |  | Whether another page follows (the next `page` number). |






<a name="rellm-License"></a>

### License
Grants `licensed_to` access to a `LICENSED` [`Media`](#rellm-Media) item&#39;s full-quality bytes.
Stored in the `media_licenses` table. A license is *active* while `revoked_at` is unset.
(Purchasing licenses through Rellm&#39;s Market is not implemented yet.)


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| id | [string](#string) |  |  |
| licensed_to | [Author](#rellm-Author) |  | The user holding the license to the media. |
| media | [MediaReference](#rellm-MediaReference) |  | The licensed media. |
| created_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) |  |  |
| revoked_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) | optional | When set, the license no longer grants access. |






<a name="rellm-MarkedMedia"></a>

### MarkedMedia
A media item the current user starred or saved -- one of this server&#39;s, or another Rellm server&#39;s. See
[`GetStarredMedia`](#grpc-api-GetStarredMedia) and [`GetSavedMedia`](#grpc-api-GetSavedMedia).


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| media_id | [string](#string) |  | The plain ID of an item of this server, or a federated media ID (see [`MediaStarRequest`](#rellm-MediaStarRequest)), which always has an `@`. |
| media | [Media](#rellm-Media) | optional | The item, if it is this server&#39;s and the user can (still) see it. Another server&#39;s is the client&#39;s to fetch from there. |
| marked_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) |  | When the user starred or saved it, with the fraction of a second. Clients list posts and media together by it (see [`MarkedPost`](#rellm-MarkedPost)`.marked_at`). |






<a name="rellm-Media"></a>

### Media
A Rellm `Media` message represents a single media item, such as a photo or video.
Media data is deliberately *not accessible from the gRPC API*. Instead, the client
should fetch media from `http[s]://my.rellm.instance/media/{id}`, unless `url` is set,
in which case that URL should be used instead (used for media Rellm doesn&#39;t store
locally, e.g. from federated ActivityPub/Mastodon or AT Protocol/Bluesky content).

Media items may be created with a HTTP POST to `http[s]://my.rellm.instance/media`
along with an &#34;Authorization&#34; header (your access token) and a &#34;Content-Type&#34; header.
On success, the endpoint will return the media ID in plaintext. Large files are uploaded in chunks instead, with
`POST /media/uploads`: see the HTTP-based media endpoints of the [`Rellm`](#rellm-Rellm) service.

`POST /media` supports the following headers:
- `Content-Type` - The MIME content type of the media item.
- `Filename` - An optional title for the media item.
- `Authorization` - Rellm Access Token for the user. Required, but may be supplied in `Cookies`.
- `Cookies` - Standard web cookies. The `rellm_access_token` cookie may be used for authentication.

`GET /media/{id}` supports the following:
- **Headers**:
    - `Authorization` - Rellm Access Token for the user. May also be supplied in `Cookies` or via query parameter.
    - `Cookies` - Standard web cookies. The `rellm_access_token` cookie may be used for authentication.
- **Query Parameters**:
    - `authorization` - Rellm Access Token for the user. May also be supplied in the `Cookies` or `Authorization` headers.
- Fetching media without authentication requires that it has `GLOBAL_PUBLIC` visibility (or `LICENSED`,
  if `MediaSettings.licensed_media_visible_globally` is set). Visibility is otherwise enforced
  like `GetMedia`&#39;s: `SERVER_PUBLIC` for any logged-in user, `LIMITED` for followers of the owner,
  `PRIVATE` for the owner and admins only. A media item the viewer can&#39;t see responds `404`.
- Anonymous (unauthenticated) responses omit CORS `Access-Control-Allow-*` headers when the server&#39;s
  `MediaSettings.block_cors_anonymous_media_access` is set, so third-party sites can embed (`&lt;img&gt;`,
  `&lt;video&gt;`) but not script-read public media.
- `LICENSED` media&#39;s full-quality bytes are only served to its owner, admins, and users holding an active
  [`License`](#rellm-License) for it. Everyone else is served its `UNLICENSED_PREVIEW_MEDIUM` conversion
  (audio/video only; see `MediaMetadata.unlicensed_preview_start_ms`), or `403 Forbidden` if none exists yet.
- `Range` (one `bytes=` range) is answered with `206` and at most 4 MB of it; ask again from where it ended for the rest.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| id | [string](#string) |  | The ID of the media item. |
| author | [Author](#rellm-Author) | optional | The user who created the media item. |
| name | [string](#string) | optional | An optional title for the media item. |
| description | [string](#string) | optional | An optional description for the media item. |
| visibility | [Visibility](#rellm-Visibility) |  | Visibility of the media item. |
| moderation | [Moderation](#rellm-Moderation) |  | Moderation of the media item. |
| generated | [bool](#bool) |  | Indicates the media was generated by the server rather than uploaded manually by a user. |
| processed | [bool](#bool) |  | Media is generally stored as-is on upload. When background jobs process and compress the media, this flag is set to true. (It goes back to false while the copies are made again, e.g. after an edit; they are still there meanwhile.) |
| created_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) |  |  |
| updated_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) |  |  |
| metadata | [MediaMetadata](#rellm-MediaMetadata) |  |  |
| url | [string](#string) | optional | An external URL to fetch the media from, in lieu of `/media/{id}`. Used for representing media owned by other protocols/servers (e.g. ActivityPub/Mastodon, AT Protocol/Bluesky) that Rellm does not store locally. If unset, clients fall back to `/media/{id}`. |
| sizes | [MediaSize](#rellm-MediaSize) | repeated | Every stored copy of this media item&#39;s bytes -- the original upload (`MEDIA_CONVERSION_ORIGINAL`) plus any auto-generated resized copies (see `convert_media_sizes`&#39;s background job) -- each with its own content type, byte size, and (once known) aspect ratio. Always has at least one `MEDIA_CONVERSION_ORIGINAL` entry unless `url` is set (externally-hosted media has no locally-stored copies at all). The original is tracked here rather than as a separate top-level field so it can eventually be deleted to free space once converted copies exist, while remaining fully accounted for by `User.media_storage_bytes_used` up until that point. |






<a name="rellm-MediaMetadata"></a>

### MediaMetadata
Free-form metadata about a [`Media`](#rellm-Media) item that isn&#39;t queried/filtered on, so doesn&#39;t need its
own columns.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| video_preview_time_ms | [uint64](#uint64) | optional | For video media, how far into the video (in milliseconds) its preview/poster frame should be taken from -- both via a `#t=&lt;seconds&gt;` Media Fragments URI on the `&lt;video&gt;` element&#39;s `src`, and as the timestamp `ffmpeg` seeks to when generating the `VIDEO_PREVIEW_THUMBNAIL_*` poster frames (see `MediaConversion`). Unset defaults to 1s (1000 in ms), or if the video is shorter than 1.5s, the midpoint of the video. Settable via `UpdateMedia`; changing it invalidates (deletes) any existing `VIDEO_PREVIEW_THUMBNAIL_*` sizes, so the `convert_media_sizes` background job regenerates them at the new time. |
| artist | [string](#string) | optional | Credits. All free-form text; unset/blank means &#34;none&#34;. Editable via `UpdateMedia` (setting one to an empty string clears it). Searched by `GetMediaRequest.search_text`, most to least important: name/artist/director, then album/composer/starring/cast/narrator, then producer/crew/publisher, then description. |
| album | [string](#string) | optional |  |
| composer | [string](#string) | optional |  |
| director | [string](#string) | optional |  |
| producer | [string](#string) | optional |  |
| starring | [string](#string) | optional |  |
| cast | [string](#string) | optional |  |
| crew | [string](#string) | optional |  |
| narrator | [string](#string) | optional |  |
| publisher | [string](#string) | optional |  |
| unlicensed_preview_start_ms | [uint64](#uint64) | optional | For audio and video media only: the range of the original (in milliseconds) that is cropped into the `UNLICENSED_PREVIEW_MEDIUM` conversion served to viewers without a license for `LICENSED` media. Unset start defaults to 0; unset end defaults to start &#43; 30s (clamped to the media&#39;s duration). Changing either invalidates (deletes) any existing `UNLICENSED_PREVIEW_MEDIUM` size so the `convert_media_sizes` background job regenerates it. |
| unlicensed_preview_end_ms | [uint64](#uint64) | optional |  |
| cover_art_media_id | [string](#string) | optional | For audio media: the ID of another, *image* `Media` item to show as this track&#39;s cover art, overriding the art embedded in the file (`AUDIO_COVER_ART_*`). Must be an image belonging to the caller (or the caller must be an Admin); validated by `UpdateMedia`. Clients render it as `GET /media/{cover_art_media_id}?size=medium`, so only viewers who can see that image itself get it (others fall back to the embedded art/placeholder) -- give it a visibility at least as open as the track&#39;s. Unset/blank clears it. |
| start_bpm | [float](#float) | optional | For audio media: the track&#39;s tempo, in beats per minute -- at its start (`start_bpm`), at its end (`end_bpm`), and the slowest and fastest it gets anywhere in the track (`min_bpm`/`max_bpm`). For a steady track all four are about equal. Each must be finite, greater than 0 and at most 999, and `min_bpm` must not exceed `max_bpm`, else `UpdateMedia` fails with `INVALID_ARGUMENT` (`invalid_start_bpm`/`invalid_end_bpm`/`invalid_min_bpm`/`invalid_max_bpm`/`min_bpm_exceeds_max_bpm`). Fractions are fine (`127.5`). Unset clears it. (`start_bpm`/`end_bpm` aren&#39;t required to fall within `min_bpm`..`max_bpm`; clients may treat that as a hint to fix one.)<br><br>Seeded when the track is first converted (`convert_media_sizes`): from the file&#39;s own BPM tag (ID3 `TBPM`/Vorbis `BPM`, which sets all four) if it has one, otherwise estimated from the audio -- the first and last 30s (silence trimmed) analyzed for start/end, and sliding 20s windows across the whole track for min/max. Estimates are best-effort: half/double time mistakes are the usual failure, so owners can correct them via `UpdateMedia`. Only ever filled while unset; an owner&#39;s edit (or clearing) is never overwritten by a later conversion. |
| end_bpm | [float](#float) | optional |  |
| min_bpm | [float](#float) | optional |  |
| max_bpm | [float](#float) | optional |  |
| start_key | [string](#string) | optional | For audio media: the track&#39;s musical key at its start (`start_key`) and end (`end_key`) -- equal for a track that doesn&#39;t modulate. Each is formatted `&lt;tonic&gt;&lt;accidental?&gt;&lt;mode?&gt;`: - tonic: one uppercase letter `A`-`G`; - accidental (optional): a sharp or flat, any of sharp: `#` (ASCII), `♯` (U&#43;266F), `＃` (U&#43;FF03), `﹟` (U&#43;FE5F) flat: `b` (ASCII lowercase), `♭` (U&#43;266D) optionally followed by the emoji variation selector U&#43;FE0F (what emoji keyboards insert, e.g. `♭️`); - mode (optional): `m` or `-` for minor, `M` for major; no mode means major. E.g. `C#m`, `DbM`, `Db`, `F`, `Am`, `B♭-`, `F♯m`. Case matters (`am` and `db` are invalid), and `b` is only a flat *after* the tonic letter (`Bb` = B-flat; `B` = B). At most one accidental: double sharps/flats (`C##`, `Dbb`, `𝄪`, `𝄫`) aren&#39;t accepted, nor are naturals (`♮`) -- omit the accidental. Stored exactly as sent (trimmed), so the client&#39;s chosen glyphs round-trip; `UpdateMedia` fails with `INVALID_ARGUMENT` (`invalid_start_key`/`invalid_end_key`) for anything else. Unset (or blank) clears it. Validated identically by the Elm client (`Shared.MediaViewerPanel.keyError`) and the backend (`models::is_valid_musical_key`) -- keep them in sync.<br><br>Seeded like the BPMs: from the file&#39;s key tag (ID3 `TKEY`/`INITIALKEY`, which sets both; spelled-out forms like `A minor` are normalized to `Am`; Camelot codes like `8A` are ignored), else estimated from the first/last 30s of the audio. Estimates use bare majors and `m` minors, flats for `Db`/`Eb`/`Ab`/`Bb` and sharps for `F#`/`C#m`/`G#m`/`F#m` (e.g. `Bb`, `F#m`), and often confuse relative major/minor (`C` vs `Am`). |
| end_key | [string](#string) | optional |  |






<a name="rellm-MediaReference"></a>

### MediaReference
A reference to a media item, designed to be included in other messages as a reference.
Contains the bare minimum data needed to fetch media via the HTTP API and render it,
and the media item&#39;s name (for alt text usage).


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| id | [string](#string) |  | The ID of the media item. |
| name | [string](#string) | optional | An optional title for the media item. |
| generated | [bool](#bool) |  | Indicates the media was generated by the server rather than uploaded manually by a user. |
| metadata | [MediaMetadata](#rellm-MediaMetadata) |  |  |
| sizes | [MediaSize](#rellm-MediaSize) | repeated | See `Media.sizes`. |
| url | [string](#string) | optional | An external URL to fetch the media from, in lieu of `/media/{id}`. See `Media.url`. If unset, clients fall back to `/media/{id}`. |
| description | [string](#string) | optional |  |
| author | [Author](#rellm-Author) | optional | The user who created the media item. See `Media.author`. Included here (unlike most other `MediaReference` fields, which are deliberately pared down from `Media`) so clients that only ever see a `MediaReference` -- e.g. a `Post.media` item -- can still tell whether the current viewer owns it, without a separate `Media` lookup. |
| visibility | [Visibility](#rellm-Visibility) |  | See `Media.visibility`. Included so a client holding only a `MediaReference` (e.g. the media viewer) can show/edit it and tell whether it&#39;s `LICENSED`. |
| processed | [bool](#bool) | optional | See `Media.processed`. A video with this `false` and no size but its original is still waiting for its first converted copies, which clients say on it. Unset by servers from before the field. |






<a name="rellm-MediaSize"></a>

### MediaSize
One stored copy of a `Media` item&#39;s bytes -- either its untouched original upload
(`MEDIA_CONVERSION_ORIGINAL`) or an auto-generated resized copy, as produced by the
`convert_media_sizes` background job. Fields are tracked per-size (rather than once on `Media`
itself) so that a future conversion producing a different kind of derived copy -- e.g. a
`image/jpeg` poster frame for a `video/mp4` original, or a differently-cropped aspect ratio --
can vary any of them independently of the original.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| conversion | [MediaConversion](#rellm-MediaConversion) |  | Which copy this is -- the untouched original, or one of the auto-generated resized copies. |
| size_bytes | [uint64](#uint64) |  | This copy&#39;s size on disk/in object storage, in bytes. Summed (across every size, of every Media a user owns) into `User.media_storage_bytes_used`. |
| aspect_ratio | [float](#float) | optional | Width divided by height. Set by the `convert_media_sizes` background job once it&#39;s able to read the media&#39;s dimensions (via ImageMagick/ffprobe); unset until then. |
| content_type | [string](#string) |  | The MIME content type of this copy specifically. Usually identical across every size of a given `Media`, but not guaranteed to be -- e.g. a future video-thumbnail conversion could produce an `image/jpeg` size for a `video/mp4` original. |






<a name="rellm-MediaStar"></a>

### MediaStar
One user&#39;s star on a media item.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| user | [Author](#rellm-Author) |  | The user who starred it. |
| starred_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) |  | When they did. |






<a name="rellm-MediaStarRequest"></a>

### MediaStarRequest
Names one media item to star or save: this server&#39;s, or another Rellm server&#39;s.

Files in Mastodon and Bluesky posts have no lasting ID of their own there. Clients showing one star or save the *post* it is in
(see [`FederatedPostRequest`](#rellm-FederatedPostRequest)).


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| media_id | [string](#string) |  | `{media id}` or `{media id}@{this server&#39;s host}` for this server&#39;s media; the **federated media ID** `{media id}@{frontend host}` (`4rAfoSKAuJo@bullcity.social`) for another Rellm server&#39;s. It is validated (`INVALID_ARGUMENT`, `invalid_federated_media_id`) and stored with the host in lower case. The other server is never contacted: that the item exists there isn&#39;t checked. |






<a name="rellm-MediaStars"></a>

### MediaStars
One server&#39;s stars on one media item. See [`GetMediaStars`](#grpc-api-GetMediaStars).


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| media_id | [string](#string) |  | The federated media ID (see [`MediaStarRequest`](#rellm-MediaStarRequest)), in its canonical spelling. For an item of this very server, its plain ID. |
| star_count | [int64](#int64) |  | How many of *this server&#39;s* accounts starred the item. There are no unauthenticated media stars. |
| current_user_starred_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) | optional | When the current user starred the item; unset if they haven&#39;t. |
| current_user_saved_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) | optional | When the current user saved the item; unset if they haven&#39;t. Only ever shown to that user. |





 


<a name="rellm-MediaConversion"></a>

### MediaConversion
Which stored copy of a `Media` item&#39;s bytes a `MediaSize` represents.

| Name | Number | Description |
| ---- | ------ | ----------- |
| MEDIA_CONVERSION_ORIGINAL | 0 | The untouched original upload. |
| MEDIA_CONVERSION_SMALL | 1 | Resized to fit within 320x320 px, preserving aspect ratio (never upscaled). |
| MEDIA_CONVERSION_MEDIUM | 2 | Resized to fit within 800x800 px, preserving aspect ratio (never upscaled). |
| MEDIA_CONVERSION_LARGE | 3 | Resized to fit within 1600x1600 px, preserving aspect ratio (never upscaled). |
| VIDEO_PREVIEW_THUMBNAIL_SMALL | 5 | For video media only: a `image/jpeg` poster frame captured (via `ffmpeg`) at `MediaMetadata.video_preview_time_ms`, resized to fit within 320x320 px, preserving aspect ratio (never upscaled) -- same dimension tier as `MEDIA_CONVERSION_SMALL`, just a still frame of the video rather than a resized copy of it. Regenerated by the same `convert_media_sizes` background job; deleted (and marked for regeneration) whenever `UpdateMedia` changes `video_preview_time_ms`, since the existing frame no longer matches the requested time. |
| VIDEO_PREVIEW_THUMBNAIL_MEDIUM | 6 | Same as `VIDEO_PREVIEW_THUMBNAIL_SMALL`, but resized to fit within 800x800 px -- the `MEDIA_CONVERSION_MEDIUM` tier. |
| VIDEO_PREVIEW_THUMBNAIL_LARGE | 7 | Same as `VIDEO_PREVIEW_THUMBNAIL_SMALL`, but resized to fit within 1600x1600 px -- the `MEDIA_CONVERSION_LARGE` tier. |
| AUDIO_PREVIEW_THUMBNAIL_SMALL | 10 | For audio media only: an `image/png` waveform image of the whole file (rendered via `ffmpeg`&#39;s `showwavespic` filter, transparent background), 320x320 px (square, so clients can squash it vertically to suit their layout) -- same width tier as `MEDIA_CONVERSION_SMALL`. Audio has no pixel dimensions of its own, so unlike the video/image sizes these are *not* &#34;fit within NxN&#34;: they&#39;re always exactly the tier&#39;s size. Regenerated by the same `convert_media_sizes` background job. |
| AUDIO_PREVIEW_THUMBNAIL_MEDIUM | 11 | Same as `AUDIO_PREVIEW_THUMBNAIL_SMALL`, but 800x800 px -- the `MEDIA_CONVERSION_MEDIUM` tier. |
| AUDIO_PREVIEW_THUMBNAIL_LARGE | 12 | Same as `AUDIO_PREVIEW_THUMBNAIL_SMALL`, but 1600x1600 px -- the `MEDIA_CONVERSION_LARGE` tier. |
| UNLICENSED_PREVIEW_MEDIUM | 13 | For audio and video media only: a medium-quality crop of the original from `MediaMetadata.unlicensed_preview_start_ms` to `unlicensed_preview_end_ms` (via `ffmpeg`), in the original&#39;s own container-family content type (video: `video/mp4`, audio: `audio/mpeg`). This is what viewers *without* a [`License`](#rellm-License) are served for `LICENSED` media. Regenerated by the `convert_media_sizes` background job; deleted (and marked for regeneration) whenever `UpdateMedia` changes either bound. May also be deleted manually via `DeleteMediaSizes`.<br><br>(Numbered 13 rather than 11 because `AUDIO_PREVIEW_THUMBNAIL_MEDIUM` already holds 11.) |
| AUDIO_COVER_ART_SMALL | 15 | For audio media only, and only when the file has embedded cover art (an ID3 `APIC` frame, a FLAC/Vorbis picture, an MP4 `covr` atom, ...): the cover image extracted via `ffmpeg`, as `image/jpeg`, resized to fit within 320x320 px, preserving aspect ratio (never upscaled) -- same dimension tier as `MEDIA_CONVERSION_SMALL`. Unlike the `AUDIO_PREVIEW_THUMBNAIL_*` waveforms, these are the artist&#39;s actual artwork, so clients should prefer them over a waveform for list/grid thumbnails and the player&#39;s artwork (waveforms remain for the playback progress display). Absent when the file has no embedded art. Generated by the `convert_media_sizes` background job; also servable to viewers without a license for `LICENSED` media (like waveforms). Request one via `GET /media/{id}?size=audio_cover_art_small|medium|large`. |
| AUDIO_COVER_ART_MEDIUM | 16 | Same as `AUDIO_COVER_ART_SMALL`, but fit within 800x800 px -- the `MEDIA_CONVERSION_MEDIUM` tier. |
| AUDIO_COVER_ART_LARGE | 17 | Same as `AUDIO_COVER_ART_SMALL`, but fit within 1600x1600 px -- the `MEDIA_CONVERSION_LARGE` tier. |


 

 

 



<a name="messages-proto"></a>
<p align="right"><a href="#top">Top</a></p>

## messages.proto



<a name="rellm-GetMessagesRequest"></a>

### GetMessagesRequest
Request to get messages from the server. The request may be filtered by message ID, search text, or creation time.
All non-text-search requests return messages in reverse chronological order (newest first). 
Text search requests return messages in order of relevance to the search text.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| listing_type | [MessageListingType](#rellm-MessageListingType) |  | The type of message listing to return. Required. |
| message_id | [string](#string) | optional | Returns the single message with the given ID (assuming the user has access to it). |
| message_group_id | [string](#string) | optional | Returns messages that are part of the given messaging group (assuming the user has access to it). |
| search_text | [string](#string) | optional | Full-text search query, matched against the sender&#39;s username/real name and the message&#39;s subject and body. Required (and only used) when `listing_type` is `TEXT_SEARCH`. |
| sent_before | [google.protobuf.Timestamp](#google-protobuf-Timestamp) | optional | Request to only return posts that were published or created before the given timestamp. |
| page_cursor | [string](#string) | optional | Continues a listing where a previous response&#39;s `next_page_cursor` left off. Opaque: pass it back unchanged with the rest of the request the same. Takes precedence over `sent_before`, which can only restart at a whole second and so can&#39;t step through more than a page of messages that share one. |
| from_email | [string](#string) | optional | Returns messages (assuming the user has access to each) whose email &#34;from&#34; header exactly matches the given value - i.e. `Message.from` as returned by a previous response. Meant for expanding the &#34;sender&#34; grouping a client falls back to when `Message.messaging_group` isn&#39;t set (see that field&#39;s own doc comment): unlike `message_group_id`, there&#39;s no server-side group backing this, so it&#39;s just a straight filter, not an access-controlled entity lookup. Since `from` is unauthenticated/spoofable (see this file&#39;s own top-level doc comment), so is this filter - it matches whatever string the sender&#39;s email client sent, nothing more. |






<a name="rellm-GetMessagesResponse"></a>

### GetMessagesResponse
Response to a [`GetMessagesRequest`](#rellm-GetMessagesRequest), containing the requested messages.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| messages | [Message](#rellm-Message) | repeated | The messages that match the request. May be empty if no messages match. May be shortened to a server-defined limit, dependent on service version, configuration, load, etc. |
| has_next_page | [bool](#bool) | optional | Whether older messages than these remain: request the same listing again with `page_cursor` set to `next_page_cursor` (or, from a server that sends none, `sent_before` set to the oldest returned message&#39;s `created_at`). Always `false` for a single `message_id`. Unset by a server that predates it (then a full page of 200 is the only sign). |
| next_page_cursor | [string](#string) | optional | Set when `has_next_page` is true: the `page_cursor` that requests the next (older) page exactly. A client that doesn&#39;t get one (a server that predates it) falls back to `sent_before` with the oldest `created_at`. |






<a name="rellm-GetPushSubscriptionStatusRequest"></a>

### GetPushSubscriptionStatusRequest
Checks whether the current user has already registered a given Web Push subscription endpoint.
See [`GetPushSubscriptionStatus`](#grpc-api-GetPushSubscriptionStatus)&#39;s own RPC doc comment.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| endpoint | [string](#string) |  | The Web Push subscription endpoint URL to check, as given by `PushManager.subscribe()`. |






<a name="rellm-GetPushSubscriptionStatusResponse"></a>

### GetPushSubscriptionStatusResponse



| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| registered | [bool](#bool) |  | Whether the current user has a [`PushSubscription`](#rellm-PushSubscription) registered for this exact `endpoint`. |






<a name="rellm-MarkMessagesReadRequest"></a>

### MarkMessagesReadRequest
Marks (or unmarks) one or more Messages as read by the calling user, e.g. every message in a
thread once it&#39;s been opened. *Authenticated* - read status is inherently personal, so there&#39;s
no anonymous variant the way [`SendMessage`](#grpc-api-SendMessage) has one.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| unread | [bool](#bool) |  | If `false` (the default), the request is to mark the messages as read. If `true`, marks them (back) as unread instead - e.g. an explicit &#34;mark unread&#34; action on an already-read message. |
| message_ids | [string](#string) | repeated | The Messages to mark read/unread. The caller must have the same access to each of them [`GetMessages`](#grpc-api-GetMessages) would require (sender, a `messaging_group` member, a Bcc recipient, or an admin) - see [`MarkMessagesRead`](#grpc-api-MarkMessagesRead)&#39;s own RPC doc comment. A message id the caller doesn&#39;t have access to fails the whole request (see that RPC&#39;s own doc on atomicity) rather than silently skipping it. |






<a name="rellm-MarkMessagesReadResponse"></a>

### MarkMessagesReadResponse
Response to a [`MarkMessagesReadRequest`](#rellm-MarkMessagesReadRequest) - one [`MessageRead`](#rellm-MessageRead) per `message_ids` entry, in the
same order, each reflecting that message&#39;s own read/unread result (see `MarkMessagesReadRequest.unread`).


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| message_reads | [MessageRead](#rellm-MessageRead) | repeated |  |






<a name="rellm-Message"></a>

### Message
A Rellm `Message` represents a single message/email sent to one or more recipients
(really, &#34;zero or more&#34;, as the design incorporates undeliverable messages).


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| id | [string](#string) |  | The ID of the message. |
| sender | [Author](#rellm-Author) | optional | The sender of the message. Note that this is *purported* (we don&#39;t protect against spoofing). |
| messaging_group | [MessagingGroup](#rellm-MessagingGroup) | optional | Note that, on the backend, every message actually has a messaging group. From the client&#39;s perspective, if messaging_group is not set, you were BCC&#39;ed on the message and don&#39;t have access to the messaging group. |
| body_text | [string](#string) |  | The body text of the message. For email messages, this is the email body. |
| subject | [string](#string) | optional | Subject of the message. For email messages, this is the email subject. |
| email_message_id | [string](#string) | optional | If this message derived from an email, the original email&#39;s message ID (RFC 5322). Used to prevent duplicate messages from being created when the same email is sent multiple times. |
| from | [string](#string) | optional | If this message derived from an email, the original email&#39;s &#34;from&#34; address. |
| to | [string](#string) | optional | If this message derived from an email, the original email&#39;s &#34;to&#34; address. |
| cc | [string](#string) | optional | If this message derived from an email, the original email&#39;s &#34;cc&#34; address. |
| bcc | [string](#string) | optional | If this message derived from an email, the original email&#39;s &#34;bcc&#34; address. |
| current_user_read | [MessageRead](#rellm-MessageRead) | optional | Whether/when *this response&#39;s viewer* has read the message - unset means unread. Always reflects the currently-authenticated caller&#39;s own read status (via [`MarkMessagesRead`](#grpc-api-MarkMessagesRead)), even when browsing `ALL_SYSTEM_MESSAGES(_TEXT_SEARCH)` as an admin: it&#39;s a personal &#34;have I seen this&#34; marker, not tied to whichever user this response happens to be showing `messaging_group` for. |
| created_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) |  | The time the message was created. |






<a name="rellm-MessageRead"></a>

### MessageRead
Records that a user has read a particular Message - one row (conceptually; see the composite
`message_id`/`user_id` key on the backing table) per (Message, user) that&#39;s ever been marked
read. Only ever surfaced back to the user it belongs to, as `Message.current_user_read` - there&#39;s
no RPC to see *other* users&#39; read status on a Message.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| message_id | [string](#string) |  |  |
| user_id | [string](#string) |  |  |
| read_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) |  | When the message was marked read. Always set on a [`MessageRead`](#rellm-MessageRead) returned from [`MarkMessagesRead`](#grpc-api-MarkMessagesRead) - including a `{ unread: true }` call, where it&#39;s simply the time of that unmark request, not a meaningful &#34;last read&#34; timestamp (there&#39;s no longer a row for it to come from at that point). |






<a name="rellm-MessagingGroup"></a>

### MessagingGroup
A group of users who are participating in a conversation.
Most servers will probably have a (dynamically created) &#34;empty group&#34; for an email like
`not_a_user@my_rellm_instance.com`.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| id | [string](#string) |  | The ID of the messaging group. |
| members | [Author](#rellm-Author) | repeated | The users who are members of the group. Note that this is a superset of the users who are |
| created_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) |  | The time the group was created. |






<a name="rellm-PushSubscription"></a>

### PushSubscription
A browser&#39;s Web Push subscription (see https://developer.mozilla.org/en-US/docs/Web/API/Push_API),
registered so the server can push new-Message notifications to it even while the browser tab is
closed. Only ever surfaced back to the user who registered it - there&#39;s no RPC to list other
users&#39; subscriptions.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| id | [string](#string) |  | The ID of the subscription. |
| endpoint | [string](#string) |  | The Web Push subscription endpoint URL, as given by `PushManager.subscribe()`. |
| created_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) |  | The time the subscription was registered. |






<a name="rellm-RegisterApnsDeviceRequest"></a>

### RegisterApnsDeviceRequest
Registers (or re-registers) an iPhone, iPad or Mac running the native Rellm app to get push notifications for the current
user. See [`RegisterApnsDevice`](#grpc-api-RegisterApnsDevice)&#39;s own RPC doc comment.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| device_token | [string](#string) |  | The device token iOS hands the app (`didRegisterForRemoteNotificationsWithDeviceToken`), as lowercase hex. |
| bundle_id | [string](#string) |  | The app&#39;s bundle identifier (the push&#39;s `apns-topic`): one app per brand serves many servers, and each has its own. |
| environment | [ApnsEnvironment](#rellm-ApnsEnvironment) |  |  |






<a name="rellm-RegisterFcmDeviceRequest"></a>

### RegisterFcmDeviceRequest
Registers (or re-registers) an Android phone or tablet running the native Rellm app to get push notifications for the current
user, through Firebase Cloud Messaging. See [`RegisterFcmDevice`](#grpc-api-RegisterFcmDevice)&#39;s own RPC doc comment.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| registration_token | [string](#string) |  | The registration token Firebase Cloud Messaging hands the app (`FirebaseMessaging.getToken`). |
| package_name | [string](#string) |  | The app&#39;s package name (its application ID), one per brand: `org.rellm.app`. The server can limit which apps may register (`FCM_ALLOWED_PACKAGE_NAMES`). |






<a name="rellm-RegisterPushSubscriptionRequest"></a>

### RegisterPushSubscriptionRequest
Registers (or re-registers) a browser&#39;s Web Push subscription for the current user, so new
Messages sent/delivered to them push a notification even while the browser tab is closed.
See [`RegisterPushSubscription`](#grpc-api-RegisterPushSubscription)&#39;s own RPC doc comment.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| endpoint | [string](#string) |  | The Web Push subscription endpoint URL, as given by `PushManager.subscribe()`. |
| p256dh_key | [string](#string) |  | The subscription&#39;s `p256dh` key (base64url), as given by `PushSubscription.getKey(&#39;p256dh&#39;)`. |
| auth_key | [string](#string) |  | The subscription&#39;s `auth` key (base64url), as given by `PushSubscription.getKey(&#39;auth&#39;)`. |






<a name="rellm-SendMessageRequest"></a>

### SendMessageRequest
Request to create a new message.
The server will create a new messaging group for the message, and send it to the given recipients.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| to_user_ids | [string](#string) | repeated |  |
| subject | [string](#string) | optional |  |
| body_text | [string](#string) | optional |  |






<a name="rellm-UnregisterApnsDeviceRequest"></a>

### UnregisterApnsDeviceRequest
Unregisters a device token for the current user, e.g. on sign-out. See
[`UnregisterApnsDevice`](#grpc-api-UnregisterApnsDevice)&#39;s own RPC doc comment.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| device_token | [string](#string) |  | The device token to unregister, as previously passed to [`RegisterApnsDevice`](#grpc-api-RegisterApnsDevice). |






<a name="rellm-UnregisterFcmDeviceRequest"></a>

### UnregisterFcmDeviceRequest
Unregisters a Firebase Cloud Messaging registration token for the current user, e.g. on sign-out. See
[`UnregisterFcmDevice`](#grpc-api-UnregisterFcmDevice)&#39;s own RPC doc comment.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| registration_token | [string](#string) |  | The token to unregister, as previously passed to [`RegisterFcmDevice`](#grpc-api-RegisterFcmDevice). |






<a name="rellm-UnregisterPushSubscriptionRequest"></a>

### UnregisterPushSubscriptionRequest
Unregisters a browser&#39;s Web Push subscription for the current user, e.g. on logout or when
`PushManager.subscribe()` reports the subscription as no longer valid. See
[`UnregisterPushSubscription`](#grpc-api-UnregisterPushSubscription)&#39;s own RPC doc comment.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| endpoint | [string](#string) |  | The Web Push subscription endpoint URL to unregister, as previously passed to [`RegisterPushSubscription`](#grpc-api-RegisterPushSubscription). |





 


<a name="rellm-ApnsEnvironment"></a>

### ApnsEnvironment
Which Apple Push Notification service a device token belongs to: a build signed for the App Store / TestFlight gets
production tokens, one run from Xcode gets sandbox tokens, and a token only works against the service that issued it.

| Name | Number | Description |
| ---- | ------ | ----------- |
| APNS_PRODUCTION | 0 | Builds from TestFlight or the App Store (`aps-environment` = `production`). |
| APNS_SANDBOX | 1 | Builds run from Xcode (`aps-environment` = `development`). |



<a name="rellm-MessageListingType"></a>

### MessageListingType


| Name | Number | Description |
| ---- | ------ | ----------- |
| PERSONAL_MESSAGES | 0 | Gets messages sent to the current user, and messages (purportedly) sent by the user. |
| PERSONAL_MESSAGES_TEXT_SEARCH | 1 | Gets messages sent to the current user, and messages (purportedly) sent by the user, that match the given search text. Returns results in order of relevance to the search text. |
| ALL_SYSTEM_MESSAGES | 10 | Gets all messages on the server (to a limit), including those sent to other users. Requires admin privileges. |
| ALL_SYSTEM_MESSAGES_TEXT_SEARCH | 11 |  |


 

 

 



<a name="posts-proto"></a>
<p align="right"><a href="#top">Top</a></p>

## posts.proto



<a name="rellm-DeletePostSyncDestinationRequest"></a>

### DeletePostSyncDestinationRequest
Removes a single Post&#39;s sync (cross-post) to one SyncDestination - the reverse of [`SyncPost`](#grpc-api-SyncPost).
Does not delete the post already made on the destination (e.g. the Facebook Page post), only the local sync record.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| post_id | [string](#string) |  | The Post to un-sync. |
| sync_destination_id | [string](#string) |  | The SyncDestination to un-sync it from. |






<a name="rellm-FederatedPostRequest"></a>

### FederatedPostRequest
Names one post on *any* network Rellm federates with, for the `*FederatedPost` RPCs.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| post_id | [string](#string) |  | The **federated post ID**: a post&#39;s ID and where it lives, exactly as it appears in the web app&#39;s `/post/{id}` addresses.<br><br>Rellm: `{post id}@{frontend host}`, such as `4rAfoSKAuJo@bullcity.social`. Mastodon: `{status id}@mastodon:{host}`, such as `113700000000000000@mastodon:mastodon.social`. Bluesky: `{did}~{rkey}@bluesky`, such as `did:plc:z72i7hdynmk6r22z27h6tvur~3lbqexample2x@bluesky`.<br><br>An ID is validated (`INVALID_ARGUMENT`, `invalid_federated_post_id`) and stored in one canonical spelling: hosts are lower-cased, and Bluesky&#39;s `@bluesky:`, `@bluesky:{handle}` and `at://{did}/app.bsky.feed.post/{rkey}` forms are accepted and become the one above. Responses always carry the canonical spelling. The server never contacts the other network: that the post exists isn&#39;t checked.<br><br>**A Mastodon status has a different ID on every instance.** Clients must send the one of the instance the status was *written* on, which is in its ActivityPub `uri` (`https://{host}/users/{name}/statuses/{status id}`, or `https://{host}/ap/users/{number}/statuses/{status id}`), not the ID and host of the instance they happen to read it through; otherwise one post&#39;s stars are split over several IDs. Only when the `uri` has another form (other ActivityPub software) is the reading instance&#39;s ID and host the fallback. A client that has only the status&#39;s `url` finds the same ID there (`https://{host}/@{name}/{status id}`).<br><br>A post of the server being asked -- `{post id}` with no host, or with the server&#39;s own -- is handled like [`StarPost`](#grpc-api-StarPost)/[`SavePost`](#grpc-api-SavePost) would. |






<a name="rellm-FederatedPostStars"></a>

### FederatedPostStars
One server&#39;s stars on one post of any network. See [`GetFederatedStars`](#grpc-api-GetFederatedStars).


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| post_id | [string](#string) |  | The federated post ID (see [`FederatedPostRequest`](#rellm-FederatedPostRequest)), in its canonical spelling. For a post of this very server, its plain ID. |
| star_count | [int64](#int64) |  | How many of *this server&#39;s* accounts starred the post. |
| unauthenticated_star_count | [int64](#int64) |  | Unauthenticated stars; only ever non-zero for this server&#39;s own posts (see `Post.unauthenticated_star_count`). |
| current_user_starred_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) | optional | When the current user starred the post; unset if they haven&#39;t. |
| current_user_saved_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) | optional | When the current user saved the post; unset if they haven&#39;t. |






<a name="rellm-GetFederatedStarsRequest"></a>

### GetFederatedStarsRequest
Asks one server how many of its accounts starred some posts, and -- for a single post -- who.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| post_ids | [string](#string) | repeated | Federated post IDs (see [`FederatedPostRequest`](#rellm-FederatedPostRequest)), of any mix of networks; at most 500. One that isn&#39;t valid is left out of the answer. |
| page | [uint32](#uint32) |  | With exactly one `post_ids`, the page of `starred_by` to return (100 users per page). Defaults to 0. Ignored otherwise. |






<a name="rellm-GetFederatedStarsResponse"></a>

### GetFederatedStarsResponse
See [`GetFederatedStars`](#grpc-api-GetFederatedStars).


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| stars | [FederatedPostStars](#rellm-FederatedPostStars) | repeated | One entry per requested post, in the order asked, zeroes included; an ID given twice is answered once. A post of this server that the caller can&#39;t see is left out. |
| starred_by | [PostStar](#rellm-PostStar) | repeated | Who starred the post, newest star first. *Only set when exactly one post was asked about.* Only users whose profile the caller may see are named -- `GLOBAL_PUBLIC` ones; for a signed-in caller also `SERVER_PUBLIC` ones and themself -- so there may be fewer than `star_count`. |
| has_next_page | [bool](#bool) |  | Whether another page of `starred_by` follows. |






<a name="rellm-GetGroupPostsRequest"></a>

### GetGroupPostsRequest
Used for getting context about [`GroupPost`](#rellm-GroupPost)s of an existing [`Post`](#rellm-Post).


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| post_id | [string](#string) |  | The ID of the post to get [`GroupPost`](#rellm-GroupPost)s for. |
| group_id | [string](#string) | optional | The ID of the group to get [`GroupPost`](#rellm-GroupPost)s for. |






<a name="rellm-GetGroupPostsResponse"></a>

### GetGroupPostsResponse
Used for getting context about [`GroupPost`](#rellm-GroupPost)s of an existing [`Post`](#rellm-Post).


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| group_posts | [GroupPost](#rellm-GroupPost) | repeated | The [`GroupPost`](#rellm-GroupPost)s for the given [`Post`](#rellm-Post) or [`Group`](#rellm-Group). |






<a name="rellm-GetPostsRequest"></a>

### GetPostsRequest
Valid GetPostsRequest formats:

- `{[listing_type: AllAccessiblePosts]}`
    - Get ServerPublic/GlobalPublic posts you can see based on your authorization (or lack thereof).
- `{listing_type:MyGroupsPosts|FollowingPosts}`
    - Get posts from groups you&#39;re a member of or from users you&#39;re following. Authorization required.
- `{post_id:}`
    - Get one post ,including preview data/
- `{post_id:, reply_depth: 1}`
    - Get replies to a post - only support for replyDepth=1 is done for now though.
- `{listing_type: MyGroupsPosts|[`GroupPost`](#rellm-GroupPost)sPendingModeration, group_id:}`
    - Get posts/posts needing moderation for a group. Authorization may be required depending on group visibility.
- `{author_user_id:, group_id:}`
    - Get posts by a user for a group. (TODO)
- `{listing_type: AuthorPosts, author_user_id:}`
    - Get posts by a user. (TODO)
- `{listing_type: TextSearch, search_text:}`
    - Full-text search across accessible posts&#39; author username/real name, title, link, and content.
    - `{listing_type: TextSearch, search_text:, author_user_id:}` scopes the search to one author.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| post_id | [string](#string) | optional | Returns the single post with the given ID. |
| author_user_id | [string](#string) | optional | Limits results to those by the given author user ID. |
| excluded_author_user_ids | [string](#string) | repeated | Excludes results by any of the given author user IDs. Applies to every feed-style listing (all listing types except single `post_id`/reply lookups). Numbered out of order (it logically belongs right after `author_user_id`) so as not to break compatibility; the order will be straightened out in a later protocol version. |
| group_id | [string](#string) | optional | Limits results to those in the given group ID. |
| reply_depth | [uint32](#uint32) | optional | Only supported for depth=2 for now. |
| context | [PostContext](#rellm-PostContext) | optional | Only POST and REPLY are supported for now. |
| post_ids | [string](#string) | optional | Returns expanded posts with the given IDs. |
| listing_type | [PostListingType](#rellm-PostListingType) |  | The listing type of the request. See [`PostListingType`](#rellm-PostListingType) for more info. |
| page | [uint32](#uint32) |  | The page of results to return. Defaults to 0. |
| search_text | [string](#string) | optional | Full-text search query, matched against the author&#39;s username/real name and the post&#39;s title/link/content. Required (and only used) when `listing_type` is `TEXT_SEARCH`. |
| published_or_created_before | [google.protobuf.Timestamp](#google-protobuf-Timestamp) | optional | Request to only return posts that were published or created before the given timestamp. |






<a name="rellm-GetPostsResponse"></a>

### GetPostsResponse
Used for getting posts.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| posts | [Post](#rellm-Post) | repeated | The posts returned by the request. |
| has_next_page | [bool](#bool) | optional | Whether another page of posts follows: requesting the same listing with the next `page` number returns more. Always `false` for a single `post_id` and for a post&#39;s replies (`reply_depth`), which are not paged. Unset by a server that predates it (then a page of exactly 200 posts is the only sign there may be more). |






<a name="rellm-GetSavedPostsRequest"></a>

### GetSavedPostsRequest
Gets the posts the current user saved.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| page | [uint32](#uint32) |  | The page of results to return (100 posts per page). Defaults to 0. |






<a name="rellm-GetSavedPostsResponse"></a>

### GetSavedPostsResponse
The posts the current user saved, most recently saved first.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| posts | [MarkedPost](#rellm-MarkedPost) | repeated |  |
| has_next_page | [bool](#bool) |  | Whether another page follows (the next `page` number). |






<a name="rellm-GetStarredPostsRequest"></a>

### GetStarredPostsRequest
Gets the posts the current user starred.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| page | [uint32](#uint32) |  | The page of results to return (100 posts per page). Defaults to 0. |






<a name="rellm-GetStarredPostsResponse"></a>

### GetStarredPostsResponse
The posts the current user starred, most recently starred first.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| posts | [MarkedPost](#rellm-MarkedPost) | repeated |  |
| has_next_page | [bool](#bool) |  | Whether another page follows (the next `page` number). |






<a name="rellm-GetTagsRequest"></a>

### GetTagsRequest
Used for getting the tags of the current user, to manage their approval.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| moderation | [Moderation](#rellm-Moderation) | optional | Only return tags with this moderation (`PENDING`, `APPROVED` or `REJECTED`). Omit for all of them. |
| page | [uint32](#uint32) |  | The page of results to return (50 per page). Defaults to 0. |






<a name="rellm-GetTagsResponse"></a>

### GetTagsResponse
The current user&#39;s tags, newest first.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| tags | [Tag](#rellm-Tag) | repeated |  |
| has_next_page | [bool](#bool) | optional | Whether another page follows (the next `page` number). Unset by a server that predates it (then a full page of 50 is the only sign). |






<a name="rellm-GroupPost"></a>

### GroupPost
A `GroupPost` is a cross-post of a [`Post`](#rellm-Post) to a [`Group`](#rellm-Group). It contains
information about the moderation of the post in the group, as well as
the time it was cross-posted and the user who did the cross-posting.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| group_id | [string](#string) |  | The ID of the group this post is in. |
| post_id | [string](#string) |  | The ID of the post. |
| user_id | [string](#string) |  | **Deprecated.** Deprecated.** Prefer to use `shared_by`. The ID of the user who cross-posted the post. |
| group_moderation | [Moderation](#rellm-Moderation) |  | The moderation of the post in the group. |
| created_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) |  | The time the post was cross-posted. |
| shared_by | [Author](#rellm-Author) |  | Author info for the user who cross-posted the post. |






<a name="rellm-MarkedPost"></a>

### MarkedPost
A post the current user starred or saved -- one of this server&#39;s, or a federated one. See
[`GetStarredPosts`](#grpc-api-GetStarredPosts) and [`GetSavedPosts`](#grpc-api-GetSavedPosts).


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| post_id | [string](#string) |  | The plain ID of a post of this server, or a federated post ID (see [`FederatedPostRequest`](#rellm-FederatedPostRequest)), which always has an `@`. |
| post | [Post](#rellm-Post) | optional | The post, if it is this server&#39;s and the user can (still) see it. A federated post is the client&#39;s to fetch from its own server. Unset for a post of this server that is no longer visible to the user. |
| marked_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) |  | When the user starred or saved it, with the fraction of a second (most times in this API are whole seconds): clients list posts and media together by it. |






<a name="rellm-Post"></a>

### Post
A `Post` is a message that can be posted to the server. Its `visibility`
as well as any associated [`GroupPost`](#rellm-GroupPost)s and [`UserPost`](#rellm-UserPost)s determine what users
see it and where.

`Post`s are also a fundamental unit of the system. They provide a building block
of Visibility and Moderation management that is used throughout Posts, Replies, Events,
and Occasions.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| id | [string](#string) |  | Unique ID of the post. |
| author | [Author](#rellm-Author) | optional | The author of the post. This is a smaller version of User. |
| reply_to_post_id | [string](#string) | optional | If this is a reply, this is the ID of the post it&#39;s replying to. |
| title | [string](#string) | optional | The title of the post. This is invalid for replies. |
| link | [string](#string) | optional | The link of the post. This is invalid for replies. |
| content | [string](#string) | optional | The content of the post. This is required for replies. |
| response_count | [int32](#int32) |  | The number of responses (replies *and* replies to replies, etc.) to this post. |
| reply_count | [int32](#int32) |  | The number of *direct* replies to this post. |
| group_count | [int32](#int32) |  | The number of groups this post is in. |
| media | [MediaReference](#rellm-MediaReference) | repeated | List of Media IDs associated with this post. Order is preserved. |
| media_generated | [bool](#bool) |  | Flag indicating whether Media has been generated for this Post. Currently previews are generated for any Link post. |
| shareable | [bool](#bool) |  | Flag indicating a `LIMITED` or `SERVER_PUBLIC` post can be shared with groups and individuals, and a `DIRECT` post can be shared with individuals. |
| context | [PostContext](#rellm-PostContext) |  | Context of the Post (`POST`, `REPLY`, `EVENT`, or `OCCASION`.) |
| visibility | [Visibility](#rellm-Visibility) |  | The visibility of the Post. |
| moderation | [Moderation](#rellm-Moderation) |  | The moderation of the Post. |
| post_media_layout | [PostMediaLayout](#rellm-PostMediaLayout) |  | The desired end-user layout of Media attached to the post. |
| current_group_post | [GroupPost](#rellm-GroupPost) | optional | If the Post was retrieved from GetPosts with a group_id, the GroupPost metadata may be returned along with the Post. |
| replies | [Post](#rellm-Post) | repeated | Hierarchical replies to this post. There will never be more than `reply_count` replies. However, there may be fewer than `reply_count` replies if some replies are hidden by moderation or visibility. Replies are not generally loaded by default, but can be added to Posts in the frontend. |
| created_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) |  | The time the post was created. |
| updated_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) | optional | The time the post was last updated. |
| published_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) | optional | The time the post was published (its visibility first changed to `SERVER_PUBLIC` or `GLOBAL_PUBLIC`). |
| last_activity_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) |  | The time the post was last interacted with (replied to, etc.) |
| unauthenticated_star_count | [int64](#int64) |  | The number of *unauthenticated* stars on the post: ones given by people who weren&#39;t signed in to any account. `0` while the server&#39;s `PostSettings.unauthenticated_star_counts_enabled` is off. The post&#39;s stars on its own server are this plus `authenticated_star_count`; other servers&#39; accounts may have starred it too, see [`GetFederatedStars`](#grpc-api-GetFederatedStars). |
| sync_destinations | [SyncDestinationStatus](#rellm-SyncDestinationStatus) | repeated | SyncDestinations this post has been synced (cross-posted) to, and their status. |
| sync_source | [SyncSource](#rellm-SyncSource) | optional | If the Post was created/is kept in sync from a [`SyncSource`](#rellm-SyncSource) (an ICS Event/Occasion, or an RSS/Atom feed item), this is the source it was synced from. Only its media should be considered editable for such a Post. |
| quoted_post | [Post](#rellm-Post) | optional | A post this post quotes (embeds), for posts translated from a federated network such as Bluesky or Mastodon. Only ever set client-side by the Elm frontend&#39;s federation translators -- Rellm servers never populate it. May itself quote another post, up to however many levels the client chose to resolve.<br><br>A Rellm post quotes another post by putting a link to it in its own `link` -- clients embed it when `link` is (or points at) a `/post/{id}`, `/event/{id}` or short `/{x}{id}` URL on any Rellm server, or a Bluesky or Mastodon post (its own URL, or a Rellm `/post/{id}@bluesky:` / `@mastodon:{host}` route). That&#39;s only meaningful on a `POST`-context post (`link` is invalid for replies). |
| tags | [Tag](#rellm-Tag) | repeated | Users tagged in this post (or, for an `EVENT`-context post, in the [`Event`](#rellm-Event)). Only ever set on `POST`- and `EVENT`-context posts, and only by `GetPosts`/`GetEvents`/`CreatePost`/`CreateEvent`/`UpdatePost`/etc. responses -- *ignored on requests* except by `CreatePost`/`CreateEvent` (the initial tags, as `Tag.tagged_user`s); after that tags are managed with [`SetPostTags`](#grpc-api-SetPostTags). Everyone sees `APPROVED` tags; the post&#39;s author (and Admins) also see the `PENDING` ones awaiting approval, and each tagged user also sees their own `PENDING`/`REJECTED` tag. `REJECTED` tags are never shown to anyone else. |
| moderation_only | [bool](#bool) | optional | Request only* ([`UpdatePost`](#grpc-api-UpdatePost)): apply just `moderation` -- the title, link, content, media, visibility and layout this request carries are ignored, so a moderator or Admin deciding on someone else&#39;s post can send only its `id` and the decision, and never writes back an older copy of what the author has edited since they read it. Without it an Admin&#39;s update replaces all of those fields (as it always has). |
| authenticated_star_count | [int64](#int64) |  | The number of this server&#39;s accounts that starred the post with [`StarPost`](#grpc-api-StarPost), each counted once. Like `unauthenticated_star_count`, for an event this is about the event&#39;s own post, and each date&#39;s post has its own. *Ignored on requests.* |
| current_user_starred_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) | optional | When the current user starred the post; unset if they haven&#39;t (or nobody is signed in). Set in the response to an *authenticated* [`StarPost`](#grpc-api-StarPost): a response without it means the star was counted anonymously (as a server that predates this field does for everyone), so the client has to remember it itself. *Ignored on requests.* |
| current_user_saved_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) | optional | When the current user saved the post; unset if they haven&#39;t. Only ever shown to that user. *Ignored on requests.* |






<a name="rellm-PostStar"></a>

### PostStar
One user&#39;s star on a post.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| user | [Author](#rellm-Author) |  | The user who starred it. |
| starred_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) |  | When they did. |






<a name="rellm-SetPostTagsRequest"></a>

### SetPostTagsRequest
Replaces the set of users tagged in a post. Existing tags keep their moderation (an `APPROVED` tag stays approved,
a `REJECTED` one stays rejected and hidden); tags for users no longer listed are removed; newly listed users get
a tag whose moderation follows the rules described on [`Tag`](#rellm-Tag).


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| post_id | [string](#string) |  | The post (or event -- an event&#39;s ID is its post&#39;s ID) to tag users in. Must be a `POST`- or `EVENT`-context post. |
| tagged_user_ids | [string](#string) | repeated | The complete set of users to be tagged, replacing the current one. At most 25, and never the post&#39;s own author. |






<a name="rellm-SyncPostRequest"></a>

### SyncPostRequest
Syncs (cross-posts) a single Post to one SyncDestination.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| post_id | [string](#string) |  | The Post to sync. |
| sync_destination_id | [string](#string) |  | The SyncDestination to sync it to. |






<a name="rellm-Tag"></a>

### Tag
A user tagged in a [`Post`](#rellm-Post) or [`Event`](#rellm-Event) (an event is tagged through its own `post`).

Who may tag whom: only a post&#39;s author (or an Admin) tags users, never in replies, and an author can&#39;t tag themself
(they&#39;re already named on the post -- `INVALID_ARGUMENT`, `cannot_tag_self`). A tag is `APPROVED` straight away only
when the tagged user is a *friend* (a mutual follow) of the author whose `friend_tag_moderation` is `UNMODERATED`;
every other tag is created `PENDING` and only shows to the public once the tagged user approves it with
[`UpdateTag`](#grpc-api-UpdateTag). A tagged user can also `REJECT` a tag at any time (even one they approved
earlier); a rejected tag stays on record, hidden, so the author can&#39;t just re-tag them -- see
[`SetPostTagsRequest`](#rellm-SetPostTagsRequest).


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| post_id | [string](#string) |  | The ID of the tagged post. |
| tagged_user | [Author](#rellm-Author) |  | The tagged user. Only `user_id` is required when sending a Tag. |
| tagged_by | [Author](#rellm-Author) | optional | The user who added the tag (the post&#39;s author, unless an Admin tagged on their behalf). |
| moderation | [Moderation](#rellm-Moderation) |  | `PENDING` (awaiting the tagged user&#39;s approval), `APPROVED` or `REJECTED`. |
| created_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) |  | When the tag was added. |
| post | [Post](#rellm-Post) | optional | The tagged post. Only set on the Tags returned by [`GetTags`](#grpc-api-GetTags), and only when the tagged user can see the post -- so the tagged user can decide whether to approve the tag. |






<a name="rellm-UserPost"></a>

### UserPost
A `UserPost` is a &#34;direct share&#34; of a [`Post`](#rellm-Post) to a [`User`](#rellm-User). Currently unused/unimplemented.
See also: [`DIRECT` `Visibility`](#rellm-Visibility).


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| user_id | [string](#string) |  | The ID of the user the post is shared with. |
| post_id | [string](#string) |  | The ID of the post shared. |
| created_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) |  | The time the post was shared. |





 


<a name="rellm-PostContext"></a>

### PostContext
Differentiates the context of a Post, as in Rellm&#39;s data models, Post is the &#34;core&#34; type where Rellm consolidates moderation and visibility data and logic.

| Name | Number | Description |
| ---- | ------ | ----------- |
| POST | 0 | &#34;Standard&#34; or &#34;Top-Level&#34; Post. Can have media, a link, a title, and/or content. If provided, its `link` and `title` are permanent. |
| REPLY | 1 | Reply to a `POST`, `REPLY`, `EVENT`, or `OCCASION` Does not support a `link`. Requires a `reply_to_post_id`. |
| EVENT | 2 | Post behind an &#34;Event&#34; (which does not actually have a start/end time - it&#39;s a group of Occasions, at least one, which each do). The Events table should have a row for this Post. Never created by the CreatePost RPC (this is an error); use CreateEvent. These Posts&#39; `link` and `title` fields are modifiable. |
| OCCASION | 3 | An &#34;Occasion&#34; Post (which relates to an event with a start and end time). The Occasions table should have a row for this Post. Never created by the CreatePost RPC (this is an error); use CreateEvent/UpdateEvent to manage Occasions implicitly. These Posts&#39; `link` and `title` fields are modifiable. |
| FEDERATED_REPLY | 10 | A reply to a Post on another server. The post *must* have a link of the format `http[s]://&lt;server/post/&lt;post_id&gt;` in its `link` field. It will not have a `reply_to_post_id` value. |



<a name="rellm-PostListingType"></a>

### PostListingType
A high-level enumeration of general ways of requesting posts.

| Name | Number | Description |
| ---- | ------ | ----------- |
| ALL_ACCESSIBLE_POSTS | 0 | Gets SERVER_PUBLIC and GLOBAL_PUBLIC posts as is sensible. Also usable for getting replies anywhere. |
| FOLLOWING_POSTS | 1 | Returns posts from users the user is following. |
| MY_GROUPS_POSTS | 2 | Returns posts from any group the user is a member of. |
| DIRECT_POSTS | 3 | Returns `DIRECT` posts that are directly addressed to the user. |
| POSTS_PENDING_MODERATION | 4 | Returns posts pending moderation by the server-level mods/admins. |
| TEXT_SEARCH | 5 | Returns posts matching the full-text `search_text` query, scoped the same way ALL_ACCESSIBLE_POSTS is (plus author_user_id, if provided). Requires search_text parameter. |
| RECENTLY_POPULAR_POSTS | 6 | Returns posts published recently (within the last 14 days, or, if `published_or_created_before` is given, the 14 days before that time), scoped the same way ALL_ACCESSIBLE_POSTS is (plus author_user_id, if provided), ranked by popularity rather than strictly by recency. A post&#39;s score is `(stars &#43; 2 * response_count &#43; 1) / (age_in_hours &#43; 2) ^ 1.5` - engagement (this server&#39;s stars, unauthenticated ones only while the server counts them, and responses to the post, which count double) decayed by how long ago it was published (`published_at`, falling back to `created_at`), like Hacker News&#39; ranking. The `&#43; 1` means a post with no engagement still scores, just lower, and ties fall to recency - so on a quiet server this degrades gracefully to roughly ALL_ACCESSIBLE_POSTS. Like every listing, returns at most one page of results; `page` continues down the same ranking, which drifts a little as time passes (every score depends on the current age of its post), so a client paging through should skip posts it has already seen - or pin `published_or_created_before` to keep the ranking still while it does. |
| GROUP_POSTS | 10 | Returns posts from a specific group. Requires group_id parameter. |
| GROUP_POSTS_PENDING_MODERATION | 11 | Returns pending_moderation posts from a specific group. Requires group_id parameter and user must have group (or server) admin permissions. |



<a name="rellm-PostMediaLayout"></a>

### PostMediaLayout


| Name | Number | Description |
| ---- | ------ | ----------- |
| MEDIA_LAYOUT_STANDARD | 0 |  |
| MEDIA_LAYOUT_DYNAMIC_VERTICAL_SCROLL | 1 |  |


 

 

 



<a name="events-proto"></a>
<p align="right"><a href="#top">Top</a></p>

## events.proto



<a name="rellm-AnonymousAttendee"></a>

### AnonymousAttendee
An anonymous internet user who has RSVP&#39;d to an [`Occasion`](#rellm-Occasion).

(TODO:) The visibility on `AnonymousAttendee` [`ContactMethod`](#rellm-ContactMethod)s should support the `LIMITED` visibility, which will
make them visible to the event creator.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| name | [string](#string) |  | A name for the anonymous user. For instance, &#34;Bob Gomez&#34; or &#34;The guy on your front porch.&#34; |
| contact_methods | [ContactMethod](#rellm-ContactMethod) | repeated | Contact methods for anonymous attendees. Currently not linked to Contact methods for users. |
| auth_token | [string](#string) | optional | Used to allow anonymous users to RSVP to an event. Generated by the server when an RSVP is upserted for the first time. Subsequent RSVP upserts, with the same occasion_id and anonymous_attendee.auth_token, will update existing anonymous RSVP records. Invalid auth tokens used during upserts will always create a new [`Rsvp`](#rellm-Rsvp). |






<a name="rellm-DeleteOccasionSyncDestinationRequest"></a>

### DeleteOccasionSyncDestinationRequest
Removes a single Occasion&#39;s sync (cross-post) to one SyncDestination - the reverse of [`SyncOccasion`](#grpc-api-SyncOccasion).
Does not delete the post already made on the destination (e.g. the Facebook Page post), only the local sync record.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| occasion_id | [string](#string) |  | The Occasion to un-sync. |
| sync_destination_id | [string](#string) |  | The SyncDestination to un-sync it from. |






<a name="rellm-Event"></a>

### Event
An `Event` is a top-level type used to organize calendar events, RSVPs, and messaging/posting
about the `Event`. Actual time data lies in its `Occasions`.

(Eventually, Rellm Events should also support ticketing.)


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| post | [Post](#rellm-Post) |  | The Post containing the underlying data for the event (title, content, moderation, visibility, etc.). Its [`PostContext`](#rellm-PostContext) should be `EVENT`. An `Event`&#39;s ID *is* its `post.id` - there is no separate surrogate ID. |
| info | [EventInfo](#rellm-EventInfo) |  | Event configuration like whether to allow (anonymous) RSVPs, etc. |
| occasions | [Occasion](#rellm-Occasion) | repeated | A list of occasions for the Event. *Events will only include all occasions if the request is for a single event.* |
| occasion_count | [uint64](#uint64) |  | The total number of occasions this Event has that the viewer can see, regardless of how many are included in `occasions` (listings only include occasions matching their time filter). |






<a name="rellm-EventInfo"></a>

### EventInfo
To be used for ticketing, RSVPs, etc.
Stored as JSON in the database.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| allows_rsvps | [bool](#bool) | optional | Whether to allow RSVPs for the event. New RSVPs are refused (`PERMISSION_DENIED`, `rsvps_not_allowed`) unless this is true (or an Occasion overrides it); existing RSVPs can still be updated. |
| allows_anonymous_rsvps | [bool](#bool) | optional | Whether to allow anonymous RSVPs for the event. No effect unless `allows_rsvps` is true. New anonymous RSVPs are otherwise refused (`PERMISSION_DENIED`, `anonymous_rsvps_not_allowed`). |
| max_attendees | [uint32](#uint32) | optional | Limit the max number of attendees. No effect unless `allows_rsvps` is true. Enforced by `UpsertRsvp`: only `GOING` RSVPs with passing moderation (`UNMODERATED`/`APPROVED`) count, by `Rsvp.number_of_guests`. An RSVP that would exceed the limit - whether new, grown, or being approved by the event owner - fails with `FAILED_PRECONDITION` (`attendee_limit_reached`). An Occasion&#39;s `OccasionRsvpInfo.max_attendees` overrides this. |
| hide_location_until_rsvp_approved | [bool](#bool) | optional | Hide the location until the user RSVPs (and it&#39;s accepted). From a system perspective, when this is set, Events will not include the [`Location`](#rellm-Location) until the user has RSVP&#39;d. Location will always be returned in `Rsvps` if the request for the `Rsvps` came from a (logged in or anonymous) user whose RSVP is approved (or the event owner). |
| default_rsvp_moderation | [Moderation](#rellm-Moderation) | optional | Default moderation for new RSVPs from logged-in users other than the event owner (either `PENDING` or `APPROVED`). Anonymous RSVPs are always moderated (default to `PENDING`). |






<a name="rellm-GetEventsRequest"></a>

### GetEventsRequest
Request to get Events in a formatted *per-Occasion* structure. i.e. the response will carry duplicate [`Event`](#rellm-Event)s with the same ID
if that [`Event`](#rellm-Event) has multiple [`Occasion`](#rellm-Occasion)s in the time frame the client asked for.

These structured Occasions are ordered by start time unless otherwise specified (specifically, `EventListingType.NEWLY_ADDED_EVENTS`).

Valid GetEventsRequest formats:
- `{[listing_type: PublicEvents]}`                 (TODO: get ServerPublic/GlobalPublic events you can see)
- `{listing_type:MyGroupsEvents|FollowingEvents}`  (TODO: get events for groups joined or user followed; auth required)
- `{post_id:}`                                     (get a single event, by its own Post ID or one of its Occasions&#39; Post IDs)
- `{listing_type: GroupEvents| GroupEventsPendingModeration, group_id:}`
                                                   (TODO: get events/events needing moderation for a group)
- `{author_user_id:, group_id:}`                   (TODO: get events by a user for a group)
- `{listing_type: AuthorEvents, author_user_id:}`  (TODO: get events by a user)


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| author_user_id | [string](#string) | optional | Limits results to those by the given author user ID. |
| excluded_author_user_ids | [string](#string) | repeated | Excludes events by any of the given author user IDs. Applies to every feed-style listing (all but single `post_id`/`occasion_post_ids` lookups). Numbered out of order (it logically belongs right after `author_user_id`) so as not to break compatibility; the order will be straightened out in a later protocol version. |
| group_id | [string](#string) | optional | Limits results to those in the given group ID (via [`GroupPost`](#rellm-GroupPost) association&#39;s for the Event&#39;s internal [`Post`](#rellm-Post)). |
| time_filter | [TimeFilter](#rellm-TimeFilter) | optional | Filters returned [`Occasion`](#rellm-Occasion)s by time. |
| attendee_id | [string](#string) | optional | If set, only returns events that the given user is attending. If `rsvp_statuses` is also set, returns events where that user&#39;s status is one of the given statuses. |
| rsvp_statuses | [RsvpStatus](#rellm-RsvpStatus) | repeated | If set, only return events for which the current user&#39;s RSVP status matches one of the given statuses. If `attendee_id` is also set, only returns events where the given user&#39;s status matches one of the given statuses. |
| post_id | [string](#string) | optional | Finds Events for the Post with the given ID. The Post should have a [`PostContext`](#rellm-PostContext) of `EVENT` or `OCCASION`. |
| listing_type | [EventListingType](#rellm-EventListingType) |  | The listing type, e.g. `ALL_ACCESSIBLE_EVENTS`, `FOLLOWING_EVENTS`, `MY_GROUPS_EVENTS`, `DIRECT_EVENTS`, `GROUP_EVENTS`, `GROUP_EVENTS_PENDING_MODERATION`. |
| search_text | [string](#string) | optional | Search text for full-text search. |
| occasion_post_ids | [string](#string) | repeated | Loads multiple events by their occasions&#39; Post IDs - returns one Event per matching Occasion (see GetEventsResponse&#39;s own doc), not the requested Occasion&#39;s whole parent Event&#39;s full occasion list. |
| anonymous_attendee_auth_token | [string](#string) | optional | Auth token(s) proving ownership of anonymous RSVPs, mirroring `GetRsvpsRequest.anonymous_attendee_auth_token`. Either a plain `&lt;token&gt;`, or several at once as `&lt;occasionId&gt;-&lt;token&gt;--&lt;occasionId&gt;-&lt;token&gt;...` (the form the web frontends keep in their `?anonymousAuthToken=` URL parameter, so it can be passed straight through) -- the occasion id prefix is only advisory; every token is tried against every returned occasion&#39;s RSVPs. Lets an anonymous attendee&#39;s own (possibly still-`PENDING`) [`Rsvp`](#rellm-Rsvp) and its `Occasion.location` (when `EventInfo.hide_location_until_rsvp_approved` is set) surface via each returned `Occasion.rsvps`/`current_user_rsvp`, same as a logged-in user&#39;s own RSVP does automatically. |
| page | [uint32](#uint32) |  | The page of occasions to return, counting from 0: a listing returns up to 1000 occasions per page, in start order (a text search, in rank order). Not used by single `post_id`/`occasion_post_ids` lookups. |






<a name="rellm-GetEventsResponse"></a>

### GetEventsResponse
A list of [`Event`](#rellm-Event)s with a maybe-incomplete (see [`GetEventsRequest`](#rellm-GetEventsRequest)) set of their [`Occasion`](#rellm-Occasion)s.

Note that `GetEventsResponse` may often include duplicate Events with the same ID.
I.E. something like: `{events: [{id: a, occasions: [{id: x}]}, {id: a, occasions: [{id: y}]}, ]}` is a valid response.
This semantically means: &#34;Event A has both occasions X and Y in the time frame the client asked for.&#34;
The client should be able to handle this.

A client typically &#34;compacts&#34; all responses into its own internal Events store, in a form something like:
`{events: {a: {id: a, occasions: [{id: x}, {id: y}]}, ...}, occasionEventIds: {x:a, y:a}}`.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| events | [Event](#rellm-Event) | repeated |  |
| has_next_page | [bool](#bool) | optional | Whether more occasions follow this page: requesting the same listing with the next `page` number returns them. Always `false` for single `post_id`/`occasion_post_ids` lookups. Unset by a server that predates it (then a page of exactly 1000 occasions is the only sign there may be more). |






<a name="rellm-GetRsvpsRequest"></a>

### GetRsvpsRequest
Request to get RSVP data for an event.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| occasion_id | [string](#string) |  | The ID of the event to get RSVP data for. |
| anonymous_attendee_auth_token | [string](#string) | optional | If set, and if the token has an RSVP for this even, request that RSVP data in addition to the rest of the RSVP data. (The event creator can always see and moderate anonymous RSVPs.) Takes the same plain / multi-occasion forms as `GetEventsRequest.anonymous_attendee_auth_token`. |






<a name="rellm-Occasion"></a>

### Occasion
The time-based component of an [`Event`](#rellm-Event). Has a `starts_at` and `ends_at` time,
a [`Location`](#rellm-Location), and an optional [`Post`](#rellm-Post) (and discussion thread) specific to this particular
`Occasion` in addition to the parent [`Event`](#rellm-Event).


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| event_id | [string](#string) |  | ID of the parent [`Event`](#rellm-Event) (i.e. the parent `Event.post.id`). |
| post | [Post](#rellm-Post) |  | Optional [`Post`](#rellm-Post) containing alternate title/link/description for this particular Occasion. Its [`PostContext`](#rellm-PostContext) should be `OCCASION`. An `Occasion`&#39;s ID *is* its `post.id` - there is no separate surrogate ID. |
| info | [OccasionInfo](#rellm-OccasionInfo) |  | Additional configuration for this [`Occasion`](#rellm-Occasion) beyond the [`EventInfo`](#rellm-EventInfo) in its parent [`Event`](#rellm-Event). |
| starts_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) |  | The time the event starts (UTC/Timestamp format). |
| ends_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) |  | The time the event ends (UTC/Timestamp format). |
| location | [Location](#rellm-Location) | optional | The location of the event. |
| sync_missing_since | [google.protobuf.Timestamp](#google-protobuf-Timestamp) | optional | The time since this event &#34;disappeared&#34; from the sync source. It is up to the owner whether this means it should be deleted. |
| rsvps | [Rsvps](#rellm-Rsvps) | optional | RSVP &#43; invite data for this Occasion. |
| current_user_rsvp | [Rsvp](#rellm-Rsvp) | optional | If the request was made by a logged-in user, this is the current user&#39;s RSVP for this Occasion. |
| sync_destinations | [SyncDestinationStatus](#rellm-SyncDestinationStatus) | repeated | SyncDestinations this Occasion has been synced (cross-posted) to, and their status. |
| timezone | [string](#string) | optional | A time zone for the Occasion. Used when serializing it for, e.g., Facebook or Instagram posts, or generating media. |






<a name="rellm-OccasionInfo"></a>

### OccasionInfo
To be used for ticketing, RSVPs, etc.
Stored as JSON in the database.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| rsvp_info | [OccasionRsvpInfo](#rellm-OccasionRsvpInfo) | optional | RSVP configuration and metadata for the Occasion. |






<a name="rellm-OccasionRsvpInfo"></a>

### OccasionRsvpInfo
Consolidated type for RSVP info for an [`Occasion`](#rellm-Occasion).
Curently, the `optional` counts below are *never* returned by the API.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| allows_rsvps | [bool](#bool) | optional | Overrides `EventInfo.allows_rsvps`, if set, for this Occasion. |
| allows_anonymous_rsvps | [bool](#bool) | optional | Overrides `EventInfo.allows_anonymous_rsvps`, if set, for this Occasion. |
| max_attendees | [uint32](#uint32) | optional | Overrides `EventInfo.max_attendees`, if set, for this Occasion. Enforced the same way - see there. |
| going_rsvps | [uint32](#uint32) | optional | The number of users who have RSVP&#39;d to the event. |
| going_attendees | [uint32](#uint32) | optional | The number of attendees who have RSVP&#39;d to the event. (RSVPs may have multiple attendees, i.e. guests.) |
| interested_rsvps | [uint32](#uint32) | optional | The number of users who have signaled interest in the event. |
| interested_attendees | [uint32](#uint32) | optional | The number of attendees who have signaled interest in the event. (RSVPs may have multiple attendees, i.e. guests.) |
| invited_rsvps | [uint32](#uint32) | optional | The number of users who have been invited to the event. |
| invited_attendees | [uint32](#uint32) | optional | The number of attendees who have been invited to the event. (RSVPs may have multiple attendees, i.e. guests.) |






<a name="rellm-Rsvp"></a>

### Rsvp
An RSVP: describes a user&#39;s attendance at an [`Occasion`](#rellm-Occasion). Such as:
* A user&#39;s RSVP to an [`Occasion`](#rellm-Occasion) (one of `INTERESTED`, `GOING`, `NOT_GOING`, or , `REQUESTED` (i.e. invited)).
* Invitation status of a user to an [`Occasion`](#rellm-Occasion).
* [`ContactMethod`](#rellm-ContactMethod)-driven management for anonymous RSVPs to an [`Occasion`](#rellm-Occasion).


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| id | [string](#string) |  | Unique server-generated ID for the RSVP. |
| occasion_id | [string](#string) |  | ID of the [`Occasion`](#rellm-Occasion) the RSVP is for. |
| user_attendee | [UserAttendee](#rellm-UserAttendee) |  | If the RSVP is non-anonymous, core data about the user. |
| anonymous_attendee | [AnonymousAttendee](#rellm-AnonymousAttendee) |  | If the RSVP is anonymous, core data about the anonymous attendee. |
| number_of_guests | [uint32](#uint32) |  | Number of guests including the RSVPing user. (Minimum 1). |
| status | [RsvpStatus](#rellm-RsvpStatus) |  | The user&#39;s RSVP to an [`Occasion`](#rellm-Occasion) (one of `INTERESTED`, `REQUESTED` (i.e. invited), `GOING`, `NOT_GOING`) |
| inviting_user_id | [string](#string) | optional | User who invited the attendee. (Not yet used.) |
| private_note | [string](#string) |  | Public note for everyone who can see the event to see. |
| public_note | [string](#string) |  | Private note for the event owner. |
| moderation | [Moderation](#rellm-Moderation) |  | Moderation status for the RSVP. Moderated by the [`Event`](#rellm-Event) owner (or [`Occasion`](#rellm-Occasion) owner if applicable). |
| created_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) |  | The time the RSVP was created. |
| updated_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) | optional | The time the RSVP was last updated. |






<a name="rellm-Rsvps"></a>

### Rsvps
Response to get RSVP data for an event.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| rsvps | [Rsvp](#rellm-Rsvp) | repeated | The RSVP data for the event, in no particular order. |
| hidden_location | [Location](#rellm-Location) | optional | When `hide_location_until_rsvp_approved` is set, the location of the event. |
| going_count | [uint32](#uint32) |  | Totals over *every* RSVP the viewer is allowed to see for the Occasion -- not just the ones returned in `rsvps`. `GetEvents` caps how many `rsvps` it returns per Occasion (for big events), so these counts can be *greater than* `rsvps.length` -- much like `Post.reply_count` can exceed the replies actually loaded. (`GetRsvps` is not capped, so there they match `rsvps` exactly.)<br><br>`*_count` is a number of RSVPs; `*_attendees` is the sum of their `number_of_guests`. The per-status counts only include RSVPs whose moderation passes (`UNMODERATED`/`APPROVED`) -- the ones everyone can see. `pending_*` counts the `PENDING` ones the viewer can see (their own, or all of them for the event owner), whatever their status. `REJECTED` RSVPs are not counted. |
| going_attendees | [uint32](#uint32) |  |  |
| interested_count | [uint32](#uint32) |  |  |
| interested_attendees | [uint32](#uint32) |  |  |
| requested_count | [uint32](#uint32) |  |  |
| requested_attendees | [uint32](#uint32) |  |  |
| not_going_count | [uint32](#uint32) |  |  |
| not_going_attendees | [uint32](#uint32) |  |  |
| pending_count | [uint32](#uint32) |  |  |
| pending_attendees | [uint32](#uint32) |  |  |






<a name="rellm-SyncOccasionRequest"></a>

### SyncOccasionRequest
Syncs (cross-posts) a single Occasion to one SyncDestination.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| occasion_id | [string](#string) |  | The Occasion to sync. |
| sync_destination_id | [string](#string) |  | The SyncDestination to sync it to. |






<a name="rellm-TimeFilter"></a>

### TimeFilter
Time filter that works on the `starts_at` and `ends_at` fields of [`Occasion`](#rellm-Occasion).
API currently only supports `ends_after`.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| starts_after | [google.protobuf.Timestamp](#google-protobuf-Timestamp) | optional | Filter to events that start after the given time. |
| ends_after | [google.protobuf.Timestamp](#google-protobuf-Timestamp) | optional | Filter to events that end after the given time. |
| starts_before | [google.protobuf.Timestamp](#google-protobuf-Timestamp) | optional | Filter to events that start before the given time. |
| ends_before | [google.protobuf.Timestamp](#google-protobuf-Timestamp) | optional | Filter to events that end before the given time. |






<a name="rellm-UserAttendee"></a>

### UserAttendee
Wire-identical to [Author](#rellm-Author), but with a different name to avoid confusion.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| user_id | [string](#string) |  | The user ID of the attendee. |
| username | [string](#string) | optional | The username of the attendee. |
| avatar | [MediaReference](#rellm-MediaReference) | optional | The attendee&#39;s user avatar. |
| real_name | [string](#string) | optional |  |
| permissions | [Permission](#rellm-Permission) | repeated |  |





 


<a name="rellm-EventListingType"></a>

### EventListingType
The listing type, e.g. `ALL_ACCESSIBLE_EVENTS`, `FOLLOWING_EVENTS`, `MY_GROUPS_EVENTS`, `DIRECT_EVENTS`, `GROUP_EVENTS`, `GROUP_EVENTS_PENDING_MODERATION`.

Events returned are ordered by start time unless otherwise specified (specifically, `NEWLY_ADDED_EVENTS`).

| Name | Number | Description |
| ---- | ------ | ----------- |
| ALL_ACCESSIBLE_EVENTS | 0 | Gets `SERVER_PUBLIC` and `GLOBAL_PUBLIC` events depending on whether the user is logged in, `LIMITED` events from authors the user is following, and `PRIVATE` events owned by, or directly addressed to, the current user. |
| FOLLOWING_EVENTS | 1 | Returns events from users the user is following. |
| MY_GROUPS_EVENTS | 2 | Returns events from any group the user is a member of. |
| DIRECT_EVENTS | 3 | Returns `DIRECT` events that are directly addressed to the user. |
| EVENTS_PENDING_MODERATION | 4 | Returns events pending moderation by the server-level mods/admins. |
| EVENT_TEXT_SEARCH | 5 | Returns posts matching the full-text `search_text` query, scoped the same way ALL_ACCESSIBLE_POSTS is (plus author_user_id, if provided). Requires search_text parameter. |
| GROUP_EVENTS | 10 | Returns events from a specific group. Requires group_id parameterRequires group_id parameter |
| GROUP_EVENTS_PENDING_MODERATION | 11 | Returns pending_moderation events from a specific group. Requires group_id parameter and user must have group (or server) admin permissions. |
| NEWLY_ADDED_EVENTS | 20 | Returns events from either `ALL_ACCESSIBLE_EVENTS` or a specific author (with optional author_user_id parameter). Returned Occasions will be ordered by creation time rather than start time. |



<a name="rellm-RsvpStatus"></a>

### RsvpStatus
Occasion RSVP statuses. State transitions may generally happen
in any direction, but:
* `REQUESTED` can only be selected if another user invited the user whose RSVP is being described.
* `GOING` and `NOT_GOING` cannot be selected if the Occasion has ended (end time is in the past).
* `WENT` and `DID_NOT_GO` cannot be selected if the Occasion has not started (start time is in the future).
`INTERESTED` and `REQUESTED` can apply regardless of whether an event has started or ended.

| Name | Number | Description |
| ---- | ------ | ----------- |
| INTERESTED | 0 | The user is (or was) interested in attending. This is the default status. |
| REQUESTED | 1 | Another user has invited the user to the event. |
| GOING | 2 | The user plans to go to the event, or went to the event. |
| NOT_GOING | 3 | The user does not plan to go to the event, or did not go to the event. |


 

 

 



<a name="groups-proto"></a>
<p align="right"><a href="#top">Top</a></p>

## groups.proto



<a name="rellm-GetGroupsRequest"></a>

### GetGroupsRequest
Request to get a group or groups by name or ID.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| group_id | [string](#string) | optional | The ID of the group to get. |
| group_name | [string](#string) | optional | The name of the group to get. |
| group_shortname | [string](#string) | optional | The shortname of the group to get. Group shortname search is case-insensitive. |
| listing_type | [GroupListingType](#rellm-GroupListingType) |  | The group listing type. |
| page | [int32](#int32) | optional | The page of results to get. |






<a name="rellm-GetGroupsResponse"></a>

### GetGroupsResponse
Response to a GetGroupsRequest.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| groups | [Group](#rellm-Group) | repeated | The groups that matched the request. |
| has_next_page | [bool](#bool) | optional | Whether another page of groups follows (the next `page` number). Unset by a server that predates it. |






<a name="rellm-GetMembersRequest"></a>

### GetMembersRequest
Request to get members of a group.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| group_id | [string](#string) |  | The ID of the group to get members of. |
| username | [string](#string) | optional | The username of the members to search for. |
| group_moderation | [Moderation](#rellm-Moderation) | optional | The membership status to filter members by. If not specified, all members are returned. |
| page | [int32](#int32) | optional | The page of results to get. |






<a name="rellm-GetMembersResponse"></a>

### GetMembersResponse
Response to a GetMembersRequest.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| members | [Member](#rellm-Member) | repeated | The members that matched the request. |
| has_next_page | [bool](#bool) | optional | Whether another page of members follows (the next `page` number). Unset by a server that predates it. |






<a name="rellm-Group"></a>

### Group
`Group`s are a way to organize users and posts (and thus events). They can be used for many purposes,


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| id | [string](#string) |  | The group&#39;s unique ID. |
| name | [string](#string) |  | Mutable name of the group. Must be unique, such that the derived `shortname` is also unique. |
| shortname | [string](#string) |  | Immutable shortname of the group. Derived from changes to `name` when the [`Group`](#rellm-Group) is updated. |
| description | [string](#string) |  | A description of the group. |
| avatar | [MediaReference](#rellm-MediaReference) | optional | An avatar for the group. |
| default_membership_permissions | [Permission](#rellm-Permission) | repeated | The default permissions for new members of the group. |
| default_membership_moderation | [Moderation](#rellm-Moderation) |  | The default moderation for new members of the group. Valid values are PENDING (requires a moderator to let you join) and UNMODERATED. |
| default_post_moderation | [Moderation](#rellm-Moderation) |  | The default moderation for new posts in the group. |
| default_event_moderation | [Moderation](#rellm-Moderation) |  | The default moderation for new events in the group. |
| visibility | [Visibility](#rellm-Visibility) |  | LIMITED visibility groups are only visible to members. PRIVATE groups are only visibile to users with the ADMIN group permission. |
| member_count | [uint32](#uint32) |  | The number of members in the group. |
| post_count | [uint32](#uint32) |  | The number of posts in the group. |
| event_count | [uint32](#uint32) |  | The number of events in the group. |
| non_member_permissions | [Permission](#rellm-Permission) | repeated | The permissions given to non-members of the group. |
| current_user_membership | [Membership](#rellm-Membership) | optional | The membership for the current user, if any. |
| created_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) |  | The time the group was created. |
| updated_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) | optional | The time the group was last updated. |






<a name="rellm-Member"></a>

### Member
Used when fetching group members using the [`GetMembers`](#grpc-api-GetMembers) RPC.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| user | [User](#rellm-User) |  | The user. |
| membership | [Membership](#rellm-Membership) |  | The user&#39;s membership (or join request, or invitation, or both) in the group. |





 


<a name="rellm-GroupListingType"></a>

### GroupListingType
The type of group listing to get.

| Name | Number | Description |
| ---- | ------ | ----------- |
| ALL_GROUPS | 0 | Get all groups (visible to the current user). |
| MY_GROUPS | 1 | Get groups the current user is a member of. |
| REQUESTED_GROUPS | 2 | Get groups the current user has requested to join. |
| INVITED_GROUPS | 3 | Get groups the current user has been invited to. |


 

 

 



<a name="server_configuration-proto"></a>
<p align="right"><a href="#top">Top</a></p>

## server_configuration.proto



<a name="rellm-ApnsConfig"></a>

### ApnsConfig
The Apple Push Notification service (APNs) provider keys this server pushes to the native iOS/macOS app with. Create a
*Push Notification key* under Certificates, Identifiers &amp; Profiles &gt; Keys (a &#34;Sandbox &amp; Production&#34; key serves both Apple
environments; one Apple scoped to a single environment serves only that one), then copy its Key ID, your Team ID and the
downloaded `.p8` private key. Only the team that owns an app&#39;s bundle ID can push to it, so a server only needs this when its
operator ships (or shares a team with) the app. Nothing here is used except to sign requests to Apple&#39;s push servers.

Saving any slot replaces the server&#39;s `APNS_*` environment variables entirely (they are the fallback while nothing is
saved). On `ConfigureServer`, a slot left unset stays as it is, a slot sent with every field blank is removed, and a blank
`private_key` keeps the stored one.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| shared | [ApnsKey](#rellm-ApnsKey) | optional | One key for both Apple environments -- or, with only a team ID, the team the per-environment keys share. |
| production | [ApnsKey](#rellm-ApnsKey) | optional | A key just for production devices (TestFlight and App Store builds). Takes the place of `shared` there. |
| sandbox | [ApnsKey](#rellm-ApnsKey) | optional | A key just for sandbox devices (builds run from Xcode). Takes the place of `shared` there. |
| using_environment | [bool](#bool) |  | Output only (ignored by `ConfigureServer`): nothing is saved here and the server&#39;s own `APNS_*` environment variables are in use, so a client can say so. |






<a name="rellm-ApnsKey"></a>

### ApnsKey



| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| team_id | [string](#string) |  | The developer team&#39;s 10-character ID. A per-environment slot may leave it blank to use the shared slot&#39;s. |
| key_id | [string](#string) |  | The key&#39;s 10-character ID. |
| private_key | [string](#string) |  | The contents of the `.p8` file (a PKCS#8 PEM, `-----BEGIN PRIVATE KEY-----`...). Never serialized once written (write-only; a blank value on `ConfigureServer` means &#34;leave what&#39;s stored alone&#34;). |
| private_key_set | [bool](#bool) |  | Output only: a private key is stored (ignored by `ConfigureServer`), so a client can show &#34;saved&#34; without the key. |






<a name="rellm-AppStoreConnectConfig"></a>

### AppStoreConnectConfig
Credentials for the App Store Connect API (https://developer.apple.com/documentation/appstoreconnectapi), which lets
this server connect itself to its app, create its products there and price them (`SetUpAppStore`, `CreateAppleProduct`,
`SyncApplePrice`) instead of the admin doing so by hand in App Store Connect. Create a *Team Key* under App Store Connect &gt; Users and Access &gt; Integrations &gt; App Store Connect API
(role: App Manager or Admin), then copy its Issuer ID, its Key ID and the downloaded `.p8` private key. Nothing here is
ever used except to call that API, and all three are needed.

A key saved here replaces the server&#39;s `APP_STORE_CONNECT_*` environment variables entirely (they are the fallback while
nothing is saved; `rellm deploy app_store_connect_key` sets them).


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| connect_issuer_id | [string](#string) |  | The team&#39;s Issuer ID (a UUID shown above the keys list). |
| connect_key_id | [string](#string) |  | The key&#39;s ID (10 characters, e.g. `2X9R4HXF34`). |
| connect_private_key | [string](#string) |  | The contents of the `.p8` file (a PKCS#8 PEM, `-----BEGIN PRIVATE KEY-----`...). Never serialized once written (write-only; a blank value on `ConfigureServer` means &#34;leave what&#39;s stored alone&#34;). |
| connect_private_key_set | [bool](#bool) |  | Output only: a private key is stored (ignored by `ConfigureServer`), so a client can show &#34;saved&#34; without the key. |
| using_environment | [bool](#bool) |  | Output only: nothing is saved here and the server&#39;s own `APP_STORE_CONNECT_*` environment variables are in use (the other fields are then blank), so a client can say so. A configuration echoed back to `ConfigureServer` like this, with every other field blank, changes nothing. |






<a name="rellm-AppleConfig"></a>

### AppleConfig
What the server needs to accept App Store purchases for the Marketplace (`market.proto`). No secrets: transactions and
server notifications are signed by Apple, and are checked against Apple&#39;s own root certificate (built into the
server), so nothing here has to be kept private. `SetUpAppStore` fills this in and points the app&#39;s *App Store Server
Notifications (version 2)* at `/webhooks/apple` on this server, so renewals, cancellations and refunds reach it, and
`CreateAppleProduct` creates each product; both can be done by hand in App Store Connect instead.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| apple_enabled | [bool](#bool) |  |  |
| apple_bundle_id | [string](#string) |  | The native app&#39;s bundle identifier (e.g. `org.rellm.app`). A signed transaction for any other app is refused. |
| apple_allow_sandbox | [bool](#bool) |  | Whether transactions and notifications from Apple&#39;s *sandbox* (TestFlight, App Review, development builds) are accepted too. Off by default: anyone can make free sandbox purchases, so on a production server this must only be on while testing. |
| apple_app_id | [string](#string) |  | Apple&#39;s numeric ID of that app, for links into App Store Connect. Set by `SetUpAppStore`; not a secret (it is in the app&#39;s App Store address). Dropped when `apple_bundle_id` changes without it. |






<a name="rellm-BirdConfig"></a>

### BirdConfig
Bird (https://bird.com, formerly MessageBird) Config -- an alternative SMS verification
provider to [`TwilioConfig`](#rellm-TwilioConfig), with a simpler single-API-key auth model. See
`docs/contact_integrations.md` for full setup steps.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| bird_enabled | [bool](#bool) |  |  |
| bird_access_key | [string](#string) |  | The Bird workspace&#39;s API access key. Never serialized once written. |
| bird_from | [string](#string) |  | The originator for outbound verification SMS -- an owned number, alphanumeric sender ID (3-11 chars), or short code, as configured in the Bird workspace. Not secret. |
| bird_region | [string](#string) |  | Which Bird API region to call (&#34;us1&#34; or &#34;eu1&#34;, per Bird&#39;s own regional API hosts). Not secret. Empty defaults to &#34;us1&#34;. |
| bird_webhook_signing_key | [string](#string) |  | The Standard Webhooks signing secret (starts with `whsec_`) for the SMS channel subscription delivering to `/contact_integrations/bird/receive`, used to verify the `webhook-id`/`webhook-timestamp`/`webhook-signature` headers on inbound deliveries (HMAC-SHA256; see https://www.standardwebhooks.com and `docs/contact_integrations.md`). Write-only, same &#34;always blanked to `&#34;&#34;` once written&#34; treatment as every other credential here -- see `TwilioConfig.twilio_webhook_signing_key`&#39;s own doc for the full reasoning, including why storing a key here doesn&#39;t by itself turn verification on. |
| use_bird_webhook_signing_key | [bool](#bool) |  | Whether `bird_webhook_signing_key` above is actually used to verify inbound deliveries -- same &#34;explicit opt-in, defaults to `false`&#34; reasoning as [`TwilioConfig.use_twilio_webhook_signing_key`](#rellm-TwilioConfig). |






<a name="rellm-ClusterConductorState"></a>

### ClusterConductorState
The conductor&#39;s live view of currently-held locks - one `ClusterResourceLock` per distinct
holder (a given namespace can appear at most once here - `LockClusterResources` never grants a
`ClusterResource` it&#39;s already granted that same `namespace_id`, and folds any additional
resources into that namespace&#39;s existing entry rather than creating a second one - see that
RPC&#39;s own doc). With a `limits` entry above `1` (see `ClusterResourceLimit`&#39;s own doc), more than
one distinct namespace can hold the *same* `ClusterResource` at once, so there can be more
entries here than there are `ClusterResource` values.
See `ClusterResources.conductor_state`.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| locks | [ClusterResourceLock](#rellm-ClusterResourceLock) | repeated | Locks currently held by the conductor. Mutations are only made by `FreeClusterResource` and `LockClusterResource`, not `ConfigureServer`. Changes to locks do *not* produce a new ServerConfiguration version. |
| limits | [ClusterResourceLimit](#rellm-ClusterResourceLimit) | repeated | How many distinct namespaces may concurrently hold each `ClusterResource`&#39;s lock - e.g. only one headless browser (or embedding run) at a time, but a handful of `ffmpeg`/ImageMagick conversions in parallel across the cluster, since those are far lighter-weight. Any `ClusterResource` not present here - including on a cluster that&#39;s never had `ConfigureServer` touch `limits` at all - defaults to `1` (see `ClusterTab.elm`&#39;s matching client-side default, shown/edited there as &#34;Browser Instance Limit&#34;/&#34;FFMPEG Process Limit&#34;/&#34;ImageMagick Process Limit&#34;). These are changed by `ConfigureServer` (gated on `EDIT_CLUSTER_SETTINGS`, like the rest of `cluster_resources`) and create a new ServerConfiguration version, unlike `locks` above. |






<a name="rellm-ClusterResourceLimit"></a>

### ClusterResourceLimit
One `ClusterResource`&#39;s configured concurrency limit - a single `resource`/`limit` pairing per
message (both fields are singleton lists in practice; see `ClusterConductorState.limits`&#39;s own
doc for why a `ClusterResource` missing from every `ClusterResourceLimit` here defaults to `1`
rather than `0`).


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| resource | [ClusterResource](#rellm-ClusterResource) | repeated |  |
| limit | [uint32](#uint32) | repeated | The number of distinct namespaces that may concurrently hold a lock on `resource`. |






<a name="rellm-ClusterResourceLock"></a>

### ClusterResourceLock
One namespace&#39;s currently-held lock on one or more `ClusterResource`s, and when it acquired
them - shown in `ClusterTab`&#39;s Elm UI so an admin can tell a genuinely stuck lock (acquired
long ago, its holder&#39;s job surely long dead) from one just in normal, brief use, and reach for
`free_all_cluster_resources` (a `bin/` admin tool - see its own doc) accordingly.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| lock_holder_namespace_id | [string](#string) |  | The `namespace_id` (see `ClusterResources.namespace_id`) holding this lock. |
| resources | [ClusterResource](#rellm-ClusterResource) | repeated | Which resources this lock covers. |
| acquired_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) |  | When `LockClusterResources` granted this lock. |






<a name="rellm-ClusterResources"></a>

### ClusterResources
Coordinates a small piece of shared, cluster-wide state across multiple independent Rellm
server instances that are otherwise fully isolated from each other (separate databases, separate
[`FederationInfo`](#rellm-FederationInfo), etc.) but happen to run on shared underlying
infrastructure (e.g. several Kubernetes namespaces sharing one small node pool). Currently used
for exactly one thing: making sure only one instance has a headless Chrome/Brave browser open at
any given moment (for generating link preview images), since launching several at once can
exhaust a shared node&#39;s CPU/memory. One participating instance is designated the &#34;conductor&#34; (see
`conductor_host`) and brokers locks via
[`LockClusterResources`](#grpc-api-LockClusterResources)/
[`FreeClusterResources`](#grpc-api-FreeClusterResources); every instance in the cluster --
including the conductor itself - sets its own `ClusterResources` pointing at whichever host
that is.

See `ServerConfiguration.cluster_resources`&#39;s own doc for who can see/edit this.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| namespace_id | [string](#string) |  | Identifies this instance to the conductor - e.g. its Kubernetes namespace. Passed as `LockClusterResourcesRequest.namespace_id`/`FreeClusterResourcesRequest.namespace_id` so the conductor knows who&#39;s asking, and echoed back as `ClusterResourceLock.lock_holder_namespace_id` while this instance holds a lock. By convention (not enforced - see `cluster_shared_secret`&#39;s own doc), the conductor sets its own `namespace_id` equal to its own `conductor_host`; clients (e.g. the Elm `ClusterTab`) use that convention purely for display, to tell &#34;this instance is the conductor&#34; from &#34;some other instance is.&#34; |
| conductor_host | [string](#string) |  | DNS hostname of whichever instance in the cluster is the &#34;conductor&#34; - the single instance that actually brokers [`LockClusterResources`](#grpc-api-LockClusterResources)/ [`FreeClusterResources`](#grpc-api-FreeClusterResources) calls for every other instance (including, by convention, itself - see `conductor_state`). Every instance in the cluster points this at the same host.<br><br>Note: callers should resolve this the same way any other cross-server Rellm call does -- via [`GET {conductor_host}/backend_host`](#http-based-client-host-negotiation-for-external-cdns-get-backend_host) first, falling back to `conductor_host` itself - rather than connecting to it directly, in case the conductor sits behind an [`ExternalCDNConfig`](#rellm-ExternalCDNConfig). |
| cluster_shared_secret | [string](#string) |  | Shared secret proving a `LockClusterResources`/`FreeClusterResources` caller is a legitimate member of this cluster, passed as the `cluster-shared-secret` gRPC metadata header (not a request field - there&#39;s no per-user auth involved in these calls at all, just this secret). The receiving server checks it against its own stored `cluster_shared_secret` - that&#39;s the *entire* authorization check: knowing the secret is what makes a caller entitled to treat that server as the conductor, regardless of what that server&#39;s own `namespace_id`/`conductor_host` happen to say (see `namespace_id`&#39;s own doc on that being a display-only convention). Write-only, like [`FacebookAuthConfig.app_secret`](#rellm-FacebookAuthConfig)/ [`WebPushConfig.private_vapid_key`](#rellm-WebPushConfig) - `GetServerConfiguration` never sends the real value back to *any* client (not even an admin), and an empty incoming value on `ConfigureServer` means &#34;leave the stored secret alone,&#34; not &#34;clear it.&#34; Should never be transmitted over a non-TLS connection. |
| conductor_state | [ClusterConductorState](#rellm-ClusterConductorState) | optional | The conductor&#39;s live view of who currently holds each `ClusterResource`&#39;s lock. Only ever populated on whichever instance actually receives (and grants) `LockClusterResources` calls -- in a correctly configured cluster, that&#39;s the one instance every participant points `conductor_host` at (see that field&#39;s own doc), but nothing server-side enforces that; every other instance simply never gets asked to hold this state. Reflects the database directly, updated in place by `LockClusterResources`/`FreeClusterResources` - unlike the rest of `ServerConfiguration`, [`ConfigureServer`](#grpc-api-ConfigureServer) never lets a caller change this, and it isn&#39;t versioned the way other `ConfigureServer` changes are. |






<a name="rellm-CustomCSSConfiguration"></a>

### CustomCSSConfiguration
Custom CSS for a Rellm server&#39;s Elm SPA, plus the appearance settings that go with it. Stored alongside the
[`ServerConfiguration`](#rellm-ServerConfiguration) (so it is versioned the same way, with each
[`ConfigureServer`](#grpc-api-ConfigureServer) or [`ConfigureCustomCSS`](#grpc-api-ConfigureCustomCSS) creating a
new configuration version) and served to browsers as a stylesheet at `/custom_css.css`.

The stylesheet always starts with a `:root` block defining CSS variables for custom CSS to use: `--primary-color`
and `--nav-color` (the server&#39;s configured `ServerColors.primary` and `ServerColors.navigation`, as `#rrggbb`),
and `--custom-media-1`, `--custom-media-2`, ... (see `media_ids`).

The potentially large `custom_css` text is only ever returned by [`GetCustomCSS`](#grpc-api-GetCustomCSS) and
[`ConfigureCustomCSS`](#grpc-api-ConfigureCustomCSS): [`GetServerConfiguration`](#grpc-api-GetServerConfiguration)
includes this message as `ServerConfiguration.custom_css_configuration` but with `custom_css` unset, and never
reads it from the database. [`ConfigureServer`](#grpc-api-ConfigureServer) ignores any
`custom_css_configuration` it is sent, always leaving the stored one unchanged.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| media_ids | [string](#string) | repeated | These media IDs will be converted to the CSS vars `--custom-media-1`, `--custom-media-2`, etc., in the order they are listed (each a `url(&#34;...&#34;)`, so `background: var(--custom-media-1)` works as is). The vars `--primary-color` and `--nav-color` are always available too -- see above. Each must be `GLOBAL_PUBLIC` Media, so anonymous visitors can load it. At most 32. |
| custom_css | [string](#string) | optional | Custom CSS applied to the Elm SPA client. This is appended to the default CSS, so it can override any default styles. At most 64 KiB. Unset in `GetServerConfiguration`&#39;s copy of this message; in a `ConfigureCustomCSS` request, unset means &#34;leave the stored CSS as it is&#34; (so the other fields can be changed without sending it), while an empty string clears it. |
| force_light_theme | [bool](#bool) |  | Force the Elm SPA into its light theme for everyone, whatever their own Auto/Light/Dark setting or system preference -- the theme toggles are disabled. For stylesheets (such as a &#34;paper&#34; or &#34;polaroid&#34; look) that only work on a light background. At most one of `force_light_theme` and `force_dark_theme` may be set. |
| force_dark_theme | [bool](#bool) |  | Same as `force_light_theme`, for the dark theme. |






<a name="rellm-CustomHomePage"></a>

### CustomHomePage
Overrides the app&#39;s default `/` page (the combined Events&#43;Posts feed). Unlike a regular
`CustomNavigationTab`, this has no `path` (it&#39;s always `/`) and no `icon`/`title` (the server&#39;s
own name/logo are always shown for the Home tab in the nav, regardless of what it links to).


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| tab | [NavigationTab](#rellm-NavigationTab) |  | What `/` renders. Only `HOME_TAB` (the default, combined Events&#43;Posts feed), `EVENTS_TAB`, or `POSTS_TAB` are valid here - never `PEOPLE_TAB`/`ABOUT_TAB`. |
| post_id | [string](#string) |  | Renders a specific Post at `/` instead (e.g. for a custom business site&#39;s landing page). |
| pinned_post_ids | [string](#string) | repeated | Posts pinned to the top of the home page, above its normal content. Loaded the same way `StarredPanel` loads its own starred posts (i.e., conditionally fetching each pinned post&#39;s backing Event alongside it, for posts that are actually about an Event). |
| show_events_strip | [bool](#bool) |  | Shows the Events strip (the same horizontal upcoming-events row the default `HOME_TAB` always shows above its Posts feed) above `target`&#39;s own content. Only meaningful when `target` is `post_id` (pins an Events strip above that single Post); has no effect when `target` is unset/`HOME_TAB` (the strip is already shown) or `POSTS_TAB` (equivalent to just leaving `target` unset). |
| default_events_strip_to_row | [bool](#bool) |  | Whenever an Events strip is shown above other content - `show_events_strip` is set, or `target` is unset/`HOME_TAB` (whose strip is always shown) - whether it defaults to its row/list layout instead of a calendar. Unset defaults to the calendar layout. |
| default_events_strip_calendar_display_mode | [CalendarDisplayMode](#rellm-CalendarDisplayMode) |  | Whenever an Events strip is shown above other content (see `default_events_strip_to_row`&#39;s own doc) and defaults to the calendar layout (`default_events_strip_to_row` is unset), which granularity it opens to. Defaults to `CALENDAR_DISPLAY_WEEK`. |






<a name="rellm-CustomNavigationTab"></a>

### CustomNavigationTab
Either one of the app&#39;s predefined tabs, a Post, or a user profile - reachable at `path`.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| tab | [NavigationTab](#rellm-NavigationTab) |  | Links to one of the app&#39;s predefined tabs/pages. |
| post_id | [string](#string) |  | Links to a specific Post (e.g. for a custom business site&#39;s page). |
| is_profile | [bool](#bool) |  | Indicates the custom tab is for an actual user profile - `path` is that user&#39;s username. Ultimately this isn&#39;t very &#34;custom&#34; in terms of the URL scheme, just it being a navigation tab. |
| emoji_icon | [string](#string) |  | Emoji shown as the tab&#39;s icon (e.g. &#34;🎪&#34;). |
| icon_media_id | [string](#string) |  | Media ID (see [`Media`](#rellm-Media) APIs) of an image shown as the tab&#39;s icon. |
| title | [string](#string) | optional | Title shown for the tab. Defaults to the predefined tab&#39;s/Post&#39;s title if unset. |
| path | [string](#string) |  | The path this tab is reachable at, e.g. `gigs` for a band&#39;s `/gigs` link to the Events page, or `weddings` for a Post about wedding offerings. Must be distinct across every entry in `CustomNavigationTabSet.tabs`. Note: `events`, `posts`, `people`, `about`, `media`, `video`, `videos`, `audio`, and `images` are reserved -- each may only be used to (redundantly) point back at its own matching predefined tab, never remapped to a different tab or a Post. `/` itself is never reachable this way - it&#39;s overridden via `CustomNavigationTabSet.home` instead. |






<a name="rellm-CustomNavigationTabSet"></a>

### CustomNavigationTabSet
If set, overrides the default tab set for the Elm navigation on a Rellm instance.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| home | [CustomHomePage](#rellm-CustomHomePage) | optional | Overrides the default `/` page. If unset, the default combined Events&#43;Posts feed is used. |
| tabs | [CustomNavigationTab](#rellm-CustomNavigationTab) | repeated | Overrides the default tab set (`EVENTS_TAB`, `POSTS_TAB`, `PEOPLE_TAB`, `ABOUT_TAB`) entirely. Note: existing `/events`, `/posts`, `/people`, and `/about` paths are reserved for their matching predefined tab - see [`CustomNavigationTab`](#rellm-CustomNavigationTab).path&#39;s own doc. `/` itself is overridden via `home` above instead. |
| tab_style | [NavigationTabStyle](#rellm-NavigationTabStyle) |  | How every tab (Home excluded - it always shows the server&#39;s own logo/name) is laid out in the Elm nav. Purely cosmetic: it changes nothing about which tabs exist, their order, or where they link - see `NavigationTabStyle` below. Defaults to `NAVIGATION_TAB_ICON_ONLY` (proto enum value 0) both when `CustomNavigationTabSet` itself is unset and for any config saved before this field existed. |






<a name="rellm-EmbeddingModel"></a>

### EmbeddingModel
One embedding model a server can run for semantic search. See `SearchSettings.embedding_model`.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| id | [string](#string) |  | Stable identifier, e.g. `multilingual-e5-small`. |
| name | [string](#string) |  | Display name. |
| description | [string](#string) |  | What it&#39;s good at and what it costs, for the picker. |
| dimensions | [uint32](#uint32) |  | Vector size. |
| download_megabytes | [uint32](#uint32) |  | Approximate one-time model download, in MB (binary, 1024-based, like the rest of the UI). |
| multilingual | [bool](#bool) |  | Whether it understands languages other than English. |
| memory_megabytes | [uint32](#uint32) |  | Approximate resident memory with the model loaded, in MB -- the server holds one copy and the `generate_embeddings` job another while it runs. The number to check on small hardware. |






<a name="rellm-EventSettings"></a>

### EventSettings
Specific settings for Events.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| visible | [bool](#bool) |  | Hide the Events tab from the user with this flag. |
| default_moderation | [Moderation](#rellm-Moderation) |  | Only `UNMODERATED` and `PENDING` are valid. When `UNMODERATED`, user reports may transition status to `PENDING`. When `PENDING`, users&#39; SERVER_PUBLIC or `GLOBAL_PUBLIC` posts will not be visible until a moderator approves them. `LIMITED` visiblity posts are always visible to targeted users (who have not blocked the author) regardless of default_moderation. |
| default_visibility | [Visibility](#rellm-Visibility) |  | Only `SERVER_PUBLIC` and `GLOBAL_PUBLIC` are valid. `GLOBAL_PUBLIC` is only valid if default_user_permissions contains `GLOBALLY_PUBLISH_[USERS|GROUPS|POSTS|EVENTS]` as appropriate. |
| alias_singular | [string](#string) | optional | Can be used to rename, e.g., &#34;Event&#34; to &#34;Gig&#34; or &#34;Performance&#34; |
| alias_plural | [string](#string) | optional | Can be used to rename, e.g. &#34;Events&#34; to &#34;Show,&#34; &#34;Game,&#34; &#34;Competition&#34; |
| enable_replies | [bool](#bool) | optional | Works the same as for Posts. |
| calendar_lookback_days | [uint32](#uint32) | optional | How far to look back for the &#34;Upcoming Events&#34; tab in the server&#39;s UI. Defaults to `14`. Servers with fewer events may want to set to a higher value. |
| default_calendar_display_mode | [CalendarDisplayMode](#rellm-CalendarDisplayMode) |  | What the Events Calendar&#39;s default UI mode will be. Defaults to `CALENDAR_DISPLAY_WEEK`. Servers with fewer events may want to set `CALENDAR_DISPLAY_MONTH`, or with more to `CALENDAR_DISPLAY_DAY`. |
| show_started_or_long_events_by_default | [bool](#bool) |  | Affects the Elm UI &#34;▽&#34; button on EventsPages (embedded or no). When this is false, that filter defaults to &#34;on.&#34; When true, that filter defaults to &#34;off.&#34;<br><br>For a band site (where you want to show your &#34;true calendar&#34;), this is best set to `true`. For a site where you have lots of event postings, it&#39;s best set to `false`. |






<a name="rellm-ExternalCDNConfig"></a>

### ExternalCDNConfig
Useful for setting your Rellm instance up to run underneath a CDN.
By default, the web client uses `window.location.hostname` to determine the backend server.
If set, the web client will use this value instead.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| frontend_host | [string](#string) |  | The domain where the frontend is hosted. For example, jonline.io. Typically your CDN (like Cloudflare) should own the DNS for this domain. |
| backend_host | [string](#string) |  | The domain where the backend is hosted. For example, jonline.io.itsj.online. Typically your Kubernetes provider should own DNS for this domain. |
| secure_media | [bool](#bool) |  | (TODO) When set, the HTTP `GET /media/&lt;id&gt;?&lt;authorization&gt;` endpoint will be disabled by default on the HTTP (non-secure) server that sends data to the CDN. Only requests from IPs in `media_ipv4_allowlist` and `media_ipv6_allowlist` will be allowed. |
| media_ipv4_allowlist | [string](#string) | optional | Whitespace- and/or comma- separated list of IPv4 addresses/ranges to whom media data may be served. Only applicable if `secure_media` is `true`. For reference, Cloudflare&#39;s are at https://www.cloudflare.com/ips-v4. |
| media_ipv6_allowlist | [string](#string) | optional | Whitespace- and/or comma- separated list of IPv6 addresses/ranges to whom media data may be served. Only applicable if `secure_media` is `true`. For reference, Cloudflare&#39;s are at https://www.cloudflare.com/ips-v6. |
| cdn_grpc | [bool](#bool) |  | When set, clients send their gRPC calls through the CDN as well: `GET /backend_host` answers with the host it was asked at (the frontend&#39;s) rather than `backend_host`. The CDN has to pass gRPC(-Web) on to port 443, where the server answers it beside the website. This lets Rellm leverage Cloudflare&#39;s DDOS protection and performance on gRPC as well as HTTP. It changes nothing about which ports the server itself listens on. |






<a name="rellm-FcmConfig"></a>

### FcmConfig
The Firebase Cloud Messaging (FCM) service account this server pushes to the native Android app with. In the Firebase console
open the project the Android apps are registered in (Project settings &gt; Service accounts) and choose *Generate new private key*;
paste the downloaded JSON file&#39;s contents. The account needs permission to send messages (the &#34;Firebase Cloud Messaging API
Admin&#34; or &#34;Firebase Admin SDK Administrator&#34; role). One project&#39;s key serves every brand&#39;s app registered in it, so a server only
needs this when its operator ships (or shares a Firebase project with) the app. Nothing here is used except to sign requests to
Google&#39;s push servers.

On `ConfigureServer`: leaving the whole message unset leaves what is saved alone; a non-blank `service_account_json` replaces
the saved key (after checking it can sign); a blank one *keeps* the saved key (so a settings save that echoes the configuration
as an admin read it never erases it); `clear_service_account` removes it. Saving a key replaces the server&#39;s
`FCM_SERVICE_ACCOUNT_JSON` environment variable entirely (the variable is the fallback while nothing is saved).


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| service_account_json | [string](#string) |  | The contents of the service account&#39;s `.json` key file. Never serialized once written (write-only). |
| clear_service_account | [bool](#bool) |  | Input only: remove the saved service account (the server falls back to `FCM_SERVICE_ACCOUNT_JSON`, if set). |
| service_account_set | [bool](#bool) |  | Output only (ignored by `ConfigureServer`): a service account is saved, so a client can show &#34;saved&#34; without the key. |
| project_id | [string](#string) |  | Output only: the Firebase project the saved (or environment) service account belongs to (not a secret). |
| client_email | [string](#string) |  | Output only: the service account&#39;s email address (not a secret). |
| using_environment | [bool](#bool) |  | Output only: nothing is saved here and the server&#39;s own `FCM_SERVICE_ACCOUNT_JSON` environment variable is in use, so a client can say so. |






<a name="rellm-FeatureSettings"></a>

### FeatureSettings
Settings for a feature (e.g. People, Groups, Posts, Events, Media).
Encompasses both the feature&#39;s visibility and moderation settings.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| visible | [bool](#bool) |  | Hide the Posts or Events tab from the user with this flag. |
| default_moderation | [Moderation](#rellm-Moderation) |  | Only `UNMODERATED` and `PENDING` are valid. When `UNMODERATED`, user reports may transition status to `PENDING`. When `PENDING`, users&#39; SERVER_PUBLIC or `GLOBAL_PUBLIC` posts will not be visible until a moderator approves them. `LIMITED` visiblity posts are always visible to targeted users (who have not blocked the author) regardless of default_moderation. |
| default_visibility | [Visibility](#rellm-Visibility) |  | Only `SERVER_PUBLIC` and `GLOBAL_PUBLIC` are valid. `GLOBAL_PUBLIC` is only valid if default_user_permissions contains `GLOBALLY_PUBLISH_[USERS|GROUPS|POSTS|EVENTS]` as appropriate. |
| alias_singular | [string](#string) | optional | Can be used to rename, e.g., &#34;Person&#34; to &#34;Contributor&#34; or &#34;Group&#34; to &#34;Community&#34; |
| alias_plural | [string](#string) | optional | Can be used to rename, e.g. &#34;Groups&#34; to &#34;Subtwaddits&#34; or &#34;People&#34; to &#34;Folks&#34; |






<a name="rellm-FreeClusterResourcesRequest"></a>

### FreeClusterResourcesRequest
Releases resources this `namespace_id` previously locked via
[`LockClusterResources`](#grpc-api-LockClusterResources). A no-op (not an error) for any
resource `namespace_id` doesn&#39;t currently hold - e.g. safe to call unconditionally during
cleanup even if the matching lock attempt itself failed or was never confirmed.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| namespace_id | [string](#string) |  | This instance&#39;s own `ClusterResources.namespace_id` - must match whichever `namespace_id` is recorded as the current holder for a resource to actually be released. |
| resources | [ClusterResource](#rellm-ClusterResource) | repeated | Which resources to release. |






<a name="rellm-GetServerFailuresRequest"></a>

### GetServerFailuresRequest
Request for `GetServerFailures`.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| limit | [uint32](#uint32) | optional | At most how many failures to return. Default 100; at most 500. |






<a name="rellm-GetServerFailuresResponse"></a>

### GetServerFailuresResponse
Response for `GetServerFailures`.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| failures | [ServerFailure](#rellm-ServerFailure) | repeated | Most recently seen first. |
| has_more | [bool](#bool) |  | Whether more were recorded than `limit` allowed (the ones seen longest ago are left out). |






<a name="rellm-LockClusterResourcesRequest"></a>

### LockClusterResourcesRequest
See [`LockClusterResources`](#grpc-api-LockClusterResources).


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| namespace_id | [string](#string) |  | This instance&#39;s own `ClusterResources.namespace_id`. |
| resources | [ClusterResource](#rellm-ClusterResource) | repeated | Which resources to lock - see the `ClusterResource` enum for what exists. |






<a name="rellm-LockClusterResourcesResponse"></a>

### LockClusterResourcesResponse
See [`LockClusterResources`](#grpc-api-LockClusterResources).


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| granted | [bool](#bool) |  | Whether every requested resource was successfully locked for `namespace_id`. `false` means none were locked (never a partial grant) - at least one of them is already held, by namespaces other than this one, by as many distinct holders as its configured `ClusterResourceLimit` allows (see that message&#39;s own doc); see `holder`. There&#39;s no server-side wait/queueing: a caller that gets `false` should back off and call `LockClusterResources` again later. |
| holder | [string](#string) | optional | Set only when `granted` is `false`: one of the namespaces already holding a requested (and therefore denied) resource. |






<a name="rellm-MailgunConfig"></a>

### MailgunConfig
Mailgun (https://mailgun.com) Config -- sent via the Messages API
(`POST /v3/{domain}/messages`). Setup: add and verify a sending domain, and create a (domain)
sending key or use your account&#39;s private API key.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| mailgun_enabled | [bool](#bool) |  |  |
| mailgun_api_key | [string](#string) |  | The API key, used as Basic auth (`api:{key}`). Write-only. |
| mailgun_domain | [string](#string) |  | The Mailgun sending domain, e.g. `mg.example.com`. |
| mailgun_region | [string](#string) |  | `us` (default, `api.mailgun.net`) or `eu` (`api.eu.mailgun.net`). |
| mailgun_from_address | [string](#string) |  | The `From` address; should belong to `mailgun_domain`. |
| mailgun_from_name | [string](#string) |  | Optional display name for the `From` header. |






<a name="rellm-MarketSettings"></a>

### MarketSettings
Whether this server&#39;s `/market` is open -- an explicit, admin-set toggle independent of
`StripeConfig.stripe_enabled` (an admin can configure Stripe credentials without opening the
storefront yet, or temporarily close it without touching those credentials). See
`ServerConfiguration.market_settings`&#39;s own doc on why this lives outside `StripeConfig`: it&#39;s
the one bit that has to stay visible to non-admins for federated multi-server Market browsing to
work at all.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| enabled | [bool](#bool) |  |  |
| stripe_configured | [bool](#bool) |  | Whether Stripe is actually usable right now -- `stripe_config.stripe_enabled` is true AND a `stripe_secret_key` is on file. Computed live on every `GetServerConfiguration` (never read back from whatever was last saved to `market_settings` itself), and -- like `enabled` above -- deliberately never stripped for non-admins: it&#39;s the public &#34;can I actually buy something here&#34; signal a buyer needs (e.g. to grey out `/market/product/:id`&#39;s &#34;Buy&#34; button with a &#34;Stripe is not configured&#34; message) without ever exposing `StripeConfig` itself, which stays admin-only. |
| apple_configured | [bool](#bool) |  | Whether the App Store can be used to buy right now (`apple_config.apple_enabled` with a bundle identifier). Computed live, public, for the same reason as `stripe_configured`: the native app greys out buying without ever seeing `AppleConfig`. |
| apple_config | [AppleConfig](#rellm-AppleConfig) | optional | App Store (in-app purchase) settings, used by the native iOS/macOS app. Kept here -- not as a top-level `ServerConfiguration` field like `stripe_config` -- because it holds nothing secret (see `AppleConfig`), so it is public like the rest of `MarketSettings`. A `ConfigureServer` that leaves it unset keeps what is stored. |






<a name="rellm-MediaSettings"></a>

### MediaSettings
Media is a special type and less customizable than &#34;Features.&#34;


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| visible | [bool](#bool) |  | Hide the Posts or Events tab from the user with this flag. |
| default_moderation | [Moderation](#rellm-Moderation) |  | Only `UNMODERATED` and `PENDING` are valid. When `UNMODERATED`, user reports may transition status to `PENDING`. When `PENDING`, users&#39; SERVER_PUBLIC or `GLOBAL_PUBLIC` posts will not be visible until a moderator approves them. `LIMITED` visiblity posts are always visible to targeted users (who have not blocked the author) regardless of default_moderation. |
| default_visibility | [Visibility](#rellm-Visibility) |  | Only `SERVER_PUBLIC` and `GLOBAL_PUBLIC` are valid. `GLOBAL_PUBLIC` is only valid if default_user_permissions contains `GLOBALLY_PUBLISH_[USERS|GROUPS|POSTS|EVENTS]` as appropriate. |
| default_user_media_allocation_bytes | [uint64](#uint64) |  | Default media storage allocation for newly created users. Defaults to 15MB. |
| block_cors_anonymous_media_access | [bool](#bool) |  | &#34;Block CORS Anonymous Media Access&#34;. When set, `GET /media/{id}` responses to *unauthenticated* requests omit CORS `Access-Control-Allow-*` headers even for `GLOBAL_PUBLIC` media, so browsers block other sites&#39; scripts from reading them (plain `&lt;img&gt;`/`&lt;video&gt;` embeds still work). Authenticated requests are unaffected. |
| licensed_media_visible_globally | [bool](#bool) |  | Whether `LICENSED` media (see `Visibility.LICENSED`) is discoverable by *unauthenticated* users: listed by `GetMedia` and its preview/thumbnails served by `GET /media/{id}`. When unset (the default), `LICENSED` media is only visible to logged-in users -- like `SERVER_PUBLIC` -- plus its owner and admins. Either way, its full-quality bytes still require an active License. |
| hls_streaming_enabled | [bool](#bool) |  | &#34;HLS Streaming&#34;. When set, converted videos can also be streamed as HLS from `/media/hls/{id}/master.m3u8` (see the README&#39;s &#34;HLS video streaming&#34;). Off by default, since it costs more than the stored size conversions do: the first request for a rendition runs an `ffmpeg` stream-copy pass over the whole file inside the server process (rather than once, in the `convert_media_sizes` background job), and the segments are then cached on the server&#39;s local disk -- per replica, on top of the cached copy of the MP4 itself. When unset, every `/media/hls/...` URL is a `404` and videos are served from `/media/{id}` only. |
| server_media_allocation_bytes | [uint64](#uint64) |  | Default is 5GB (applied whenever this is `0`, same read-time-fallback convention as `default_user_media_allocation_bytes` above). API/server-enforced limit for total of all Media usage (`server_media_usage_bytes` below) -- `CreateMedia` rejects an upload that would push the server over this cap the same way it already rejects one that would push a user over their own `User.media_storage_limit_bytes`. Editing this requires [`EDIT_SERVER_MEDIA_ALLOCATION`](#rellm-Permission) via [`ConfigureServer`](#grpc-api-ConfigureServer) -- see that permission&#39;s own doc. |
| server_media_usage_bytes | [uint64](#uint64) |  | (Read-only) Amount of storage used by user-stored Media, according to its sizing data. Adjusted (by a cheap incremental delta, not a full recompute) on CreateMedia calls, deletes, and size conversions, and also fully recomputed every 3 minutes by the `calculate_server_media_usage` background job (correcting any drift the incremental call sites missed). |
| server_media_usage_calculated_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) |  | When `server_media_usage_bytes` was last written -- by either an incremental adjustment or a full recompute (see that field&#39;s own doc); not limited to just the periodic job&#39;s runs. |
| server_object_storage_usage_bytes | [uint64](#uint64) |  | (Read-only) Amount of storage used by S3 (or compatible) object storage. Periodically computed via list&#43;sum from object storage itself, by the `calculate_server_object_storage_usage` background job (every 4h) -- this is a drift check against `server_media_usage_bytes` above (which is derived from the `media` table, not object storage itself), so unlike that field this is never incrementally adjusted between runs. |
| server_object_storage_usage_calculated_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) |  |  |
| disable_link_preview_images | [bool](#bool) |  | Turns off the `generate_link_preview_images` background job&#39;s generation of a preview image (the page&#39;s main image, or failing that a screenshot of it) for posts with links. Off by default (i.e. generation is *on*), including for servers configured before this field existed. Doesn&#39;t affect previews that already exist -- see [`DeleteLinkPreviewImages`](#grpc-api-DeleteLinkPreviewImages) for that. Editable by anyone who can `ConfigureServer` (`ADMIN`). |
| prefer_metadata_for_link_preview_images | [bool](#bool) |  | Whether link preview generation first tries the page&#39;s own metadata image (`og:image`/`twitter:image`), found by simply fetching the page&#39;s HTML -- no browser needed, so it&#39;s much cheaper -- and only falls back to loading the page in a browser if there isn&#39;t one (or it&#39;s under 1KB, e.g. a tracking pixel). Off by default, in which case every link goes straight to the browser: its main-image detection (the largest visible content image, else the metadata image), else a screenshot. Either way a post gets exactly one generated preview. Metadata images are what the page *declares* as its preview, which for some sites is a generic site-wide logo rather than anything about the linked page -- hence opt-in. Has no effect while `disable_link_preview_images` is set, nor on existing previews (see [`DeleteLinkPreviewImages`](#grpc-api-DeleteLinkPreviewImages) to regenerate those). |






<a name="rellm-PostSettings"></a>

### PostSettings
Specific settings for Posts.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| visible | [bool](#bool) |  | Hide the Posts tab from the user with this flag. |
| default_moderation | [Moderation](#rellm-Moderation) |  | Only `UNMODERATED` and `PENDING` are valid. When `UNMODERATED`, user reports may transition status to `PENDING`. When `PENDING`, users&#39; SERVER_PUBLIC or `GLOBAL_PUBLIC` posts will not be visible until a moderator approves them. `LIMITED` visiblity posts are always visible to targeted users (who have not blocked the author) regardless of default_moderation. |
| default_visibility | [Visibility](#rellm-Visibility) |  | Only `SERVER_PUBLIC` and `GLOBAL_PUBLIC` are valid. `GLOBAL_PUBLIC` is only valid if default_user_permissions contains `GLOBALLY_PUBLISH_[USERS|GROUPS|POSTS|EVENTS]` as appropriate. |
| alias_singular | [string](#string) | optional | Can be used to rename, e.g., &#34;Post&#34; &#34;Highlight&#34; or &#34;Squirt&#34; |
| alias_plural | [string](#string) | optional | Can be used to rename, e.g. &#34;Posts&#34; to &#34;Splurts&#34; or &#34;Memories&#34; |
| enable_replies | [bool](#bool) | optional | Controls whether replies are shown in the UI. Note that users&#39; ability to reply is controlled by the `REPLY_TO_POSTS` permission. |
| default_sort | [DefaultPostsSort](#rellm-DefaultPostsSort) |  | Which feed the unscoped Posts feed -- the standalone Posts page and the one on the home page, both with a Recent/Popular/Following dropdown -- shows when a visitor hasn&#39;t chosen one with it (or the `sort` URL query parameter). Feeds scoped to a user&#39;s profile stay on Recent. Users can override this in their own preferences. Defaults to `DEFAULT_POSTS_SORT_RECENT`. |
| unauthenticated_star_counts_enabled | [bool](#bool) | optional | Whether stars given by people who aren&#39;t signed in count. Applies to events (and their dates) as well as posts. Unset means `true`. While `false`, an unauthenticated [`StarPost`](#grpc-api-StarPost)/[`UnstarPost`](#grpc-api-UnstarPost) succeeds but changes nothing, `Post.unauthenticated_star_count` is `0` everywhere, and popularity ranking leaves unauthenticated stars out. What was counted before is kept, and shows again when this is turned back on. |






<a name="rellm-PostmarkConfig"></a>

### PostmarkConfig
Postmark (https://postmarkapp.com) Config -- transactional email, sent via Postmark&#39;s Email API
(`POST /email`). Setup: create a *Server*, verify a Sender Signature or (better, for DKIM/SPF
alignment) a whole sending Domain, and copy the Server API Token. Optionally also provide the
Account API Token, which lets the Sign In &amp; Contact tab show the domain&#39;s DKIM/Return-Path
verification state and the Server&#39;s own delivery statistics.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| postmark_enabled | [bool](#bool) |  |  |
| postmark_server_token | [string](#string) |  | The Server API Token, sent as `X-Postmark-Server-Token`. Never serialized once written (write-only; a blank value on `ConfigureServer` means &#34;leave what&#39;s stored alone&#34;). |
| postmark_account_token | [string](#string) |  | The Account API Token (`X-Postmark-Account-Token`) -- optional, only used to *read* domain verification status (`GET /domains`). Write-only, same as the server token. |
| postmark_from_address | [string](#string) |  | The `From` address; must belong to a verified Sender Signature or Domain. |
| postmark_from_name | [string](#string) |  | Optional display name for the `From` header, e.g. &#34;My Rellm Server&#34;. |
| postmark_message_stream | [string](#string) |  | The Message Stream to send through; empty means `outbound` (Postmark&#39;s default transactional stream). |






<a name="rellm-SearchSettings"></a>

### SearchSettings
Search settings for a server. Edited on the Server Information page&#39;s Settings tab.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| semantic_search_enabled | [bool](#bool) |  | Whether this server builds and uses text embeddings for search. Defaults to `true`.<br><br>When enabled (and the cluster&#39;s embedding service is deployed -- see `embedding_service_available`): - the `generate_embeddings` background job asks the cluster&#39;s embedding service to embed Posts (`post_embeddings`), Events (`event_embeddings` -- the Event&#39;s Post plus its Occasions&#39; times/places), Media (`media_embeddings`) and User profiles (`user_profile_embeddings`). Every embedding is made from the very same text Postgres full-text search indexes. - `TEXT_SEARCH`-style listings in `GetPosts`, `GetEvents`, `GetMedia` and `GetUsers` also consider semantically similar results (not just prefix matches) and rerank by fusing the full-text rank with embedding similarity.<br><br>Servers and jobs never load an embedding model themselves. When disabled, or when no embedding service is reachable, the job does nothing and search is plain Postgres full-text search. Existing embeddings are kept (re-enabling resumes where it left off). |
| embedding_model | [string](#string) |  | The `EmbeddingModel.id` the cluster&#39;s embedding service runs (empty if it can&#39;t be reached or is not deployed). Read-only: never a setting, ignored by `ConfigureServer`. Switching models means redeploying the service; every server then re-embeds in the background, and until a row has been redone it simply isn&#39;t a semantic candidate (full-text search still finds it). |
| available_models | [EmbeddingModel](#rellm-EmbeddingModel) | repeated | The model in use, described (empty when none). Read-only; ignored by `ConfigureServer`. |
| model_chosen_by_cluster | [bool](#bool) |  | Always true now (kept for older clients): the model is chosen by the cluster&#39;s embedding service. |
| embedding_service_available | [bool](#bool) |  | Whether an embedding service is configured for this server (`RELLM_EMBEDDING_SERVICE_URL`). When false, semantic search can&#39;t work no matter what `semantic_search_enabled` says. Read-only. |






<a name="rellm-SendgridConfig"></a>

### SendgridConfig
SendGrid (https://sendgrid.com) Config -- sent via the v3 Mail Send API (`POST /v3/mail/send`).
Setup: create an API key with at least &#34;Mail Send&#34; (plus &#34;Domain Authentication read&#34;/&#34;Stats
read&#34; if you want the Sign In &amp; Contact tab to show domain-authentication and delivery
statistics), and authenticate your sending domain (Settings -&gt; Sender Authentication).


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| sendgrid_enabled | [bool](#bool) |  |  |
| sendgrid_api_key | [string](#string) |  | The API key (starts with `SG.`), used as Bearer auth. Write-only. |
| sendgrid_from_address | [string](#string) |  | The `From` address; must be a verified Single Sender or belong to an authenticated domain. |
| sendgrid_from_name | [string](#string) |  | Optional display name for the `From` header. |
| sendgrid_region | [string](#string) |  | Optional: set to `eu` to use SendGrid&#39;s EU regional API host (`api.eu.sendgrid.com`) -- required for EU-regional subusers/accounts. Empty (default) uses `api.sendgrid.com`. |






<a name="rellm-ServerColors"></a>

### ServerColors
Color in ARGB hex format (i.e `0xAARRGGBB`).


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| primary | [uint32](#uint32) | optional | App Bar/primary accent color. |
| navigation | [uint32](#uint32) | optional | Nav/secondary accent color. |
| author | [uint32](#uint32) | optional | Color used on author of a post in discussion threads for it. |
| admin | [uint32](#uint32) | optional | Color used on author for admin posts. |
| moderator | [uint32](#uint32) | optional | Color used on author for moderator posts. |






<a name="rellm-ServerConfiguration"></a>

### ServerConfiguration
Configuration for a Rellm server instance.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| server_info | [ServerInfo](#rellm-ServerInfo) | optional | The name, description, logo, color scheme, etc. of the server. |
| federation_info | [FederationInfo](#rellm-FederationInfo) | optional | The federation configuration for the server. |
| anonymous_user_permissions | [Permission](#rellm-Permission) | repeated | Permissions for a user who isn&#39;t logged in to the server. Allows admins to disable certain features for anonymous users. Valid values are `VIEW_USERS`, `VIEW_GROUPS`, `VIEW_POSTS`, and `VIEW_EVENTS`. |
| default_user_permissions | [Permission](#rellm-Permission) | repeated | Default user permissions given to a new user. Users with `MODERATE_USERS` permission can also grant/revoke these permissions for others. Valid values are `VIEW_USERS`, `PUBLISH_USERS_LOCALLY`, `PUBLISH_USERS_GLOBALLY`, `VIEW_GROUPS`, `CREATE_GROUPS`, `PUBLISH_GROUPS_LOCALLY`, `PUBLISH_GROUPS_GLOBALLY`, `JOIN_GROUPS`, `VIEW_POSTS`, `CREATE_POSTS`, `PUBLISH_POSTS_LOCALLY`, `PUBLISH_POSTS_GLOBALLY`, `VIEW_EVENTS`, `CREATE_EVENTS`, `PUBLISH_EVENTS_LOCALLY`, and `PUBLISH_EVENTS_GLOBALLY`. |
| basic_user_permissions | [Permission](#rellm-Permission) | repeated | Permissions grantable by a user with the `GRANT_BASIC_PERMISSIONS` permission. Valid values are `VIEW_USERS`, `PUBLISH_USERS_LOCALLY`, `PUBLISH_USERS_GLOBALLY`, `VIEW_GROUPS`, `CREATE_GROUPS`, `PUBLISH_GROUPS_LOCALLY`, `PUBLISH_GROUPS_GLOBALLY`, `JOIN_GROUPS`, `VIEW_POSTS`, `CREATE_POSTS`, `PUBLISH_POSTS_LOCALLY`, `PUBLISH_POSTS_GLOBALLY`, `VIEW_EVENTS`, `CREATE_EVENTS`, `PUBLISH_EVENTS_LOCALLY`, and `PUBLISH_EVENTS_GLOBALLY`. |
| custom_tabs | [CustomNavigationTabSet](#rellm-CustomNavigationTabSet) | optional |  |
| people_settings | [FeatureSettings](#rellm-FeatureSettings) |  | Configuration for users on the server. If default visibility is `GLOBAL_PUBLIC`, default_user_permissions *must* contain `PUBLISH_USERS_GLOBALLY`. |
| group_settings | [FeatureSettings](#rellm-FeatureSettings) |  | Configuration for groups on the server. If default visibility is `GLOBAL_PUBLIC`, default_user_permissions *must* contain `PUBLISH_GROUPS_GLOBALLY`. |
| post_settings | [PostSettings](#rellm-PostSettings) |  | Configuration for posts on the server. If default visibility is `GLOBAL_PUBLIC`, default_user_permissions *must* contain `PUBLISH_POSTS_GLOBALLY`. |
| event_settings | [EventSettings](#rellm-EventSettings) |  | Configuration for events on the server. If default visibility is `GLOBAL_PUBLIC`, default_user_permissions *must* contain `PUBLISH_EVENTS_GLOBALLY`. |
| media_settings | [MediaSettings](#rellm-MediaSettings) |  | Configuration for media on the server. If default visibility is `GLOBAL_PUBLIC`, default_user_permissions *must* contain `PUBLISH_MEDIA_GLOBALLY`. |
| market_settings | [MarketSettings](#rellm-MarketSettings) |  | Public, non-secret &#34;is this server&#39;s Market open&#34; signal -- unlike `stripe_config` (which holds real credentials and is Admin-only, see that field&#39;s own doc), this is never stripped for a non-admin/unauthenticated caller. Lets a client decide whether to show this server&#39;s Market section at all (e.g. when browsing a federated list of servers) without needing to be an admin here just to check -- see `rellm.proto`&#39;s own &#34;Federated Markets&#34; doc section. |
| search_settings | [SearchSettings](#rellm-SearchSettings) |  | Search behavior across Posts, Events, Media and People/profiles -- see [`SearchSettings`](#rellm-SearchSettings). Publicly readable (clients can tell whether a search on this server is semantically ranked). Unset on read never happens: servers that predate this field report the default (`semantic_search_enabled: true`). |
| external_cdn_config | [ExternalCDNConfig](#rellm-ExternalCDNConfig) | optional | If set, enables External CDN support for the server. This means that the non-secure HTTP server (on port 80) will *not* redirect to the secure server, and instead serve up the web client directly. This allows you to point Cloudflare&#39;s &#34;CNAME HTTPS Proxy&#34; feature at your Rellm server to serve up HTML/CS/JS and Media files with caching from Cloudflare&#39;s CDN. See ExternalCDNConfig for more details on securing this setup. |
| cluster_resources | [ClusterResources](#rellm-ClusterResources) | optional | Cluster-internal coordination state - see `ClusterResources`&#39;s own doc. Visible to any logged-in admin (unlike most fields here, this describes infrastructure topology rather than anything end users need, so it&#39;s stripped entirely from [`GetServerConfiguration`](#grpc-api-GetServerConfiguration) for non-admins/anonymous callers); editing it via [`ConfigureServer`](#grpc-api-ConfigureServer) additionally requires the [`EDIT_CLUSTER_SETTINGS`](#rellm-Permission) permission. |
| private_user_strategy | [PrivateUserStrategy](#rellm-PrivateUserStrategy) |  | Strategy when a user sets their visibility to `PRIVATE`. Defaults to `ACCOUNT_IS_FROZEN`. |
| authentication_features | [AuthenticationFeature](#rellm-AuthenticationFeature) | repeated | Which ways of creating accounts and logging in the server allows. The `*_WITH_SMS`/ `*_WITH_EMAIL` values are enforced (they require the matching `ContactProtocol` to be supported -- see `supported_contact_protocols` -- and change how [`CreateAccount`](#grpc-api-CreateAccount)/[`Login`](#grpc-api-Login) behave); the `*_WITH_PASSWORD` values are not enforced yet (password creation/login always work). Eventually, external auth too hopefully! |
| web_push_config | [WebPushConfig](#rellm-WebPushConfig) | optional | Web Push (VAPID) configuration for the server. |
| supported_contact_protocols | [ContactProtocol](#rellm-ContactProtocol) | repeated | Which [`ContactProtocol`](#rellm-ContactProtocol)s (`tel:`/`mailto:`) this server currently accepts -- drives [`ContactMethod.supported_by_server`](#rellm-ContactMethod) (`users.proto`, which can&#39;t reference this message directly -- see that field&#39;s own doc for why). Settable via [`ConfigureServer`](#grpc-api-ConfigureServer), which *errors* rather than silently dropping an invalid entry: `CONTACT_PROTOCOL_TEL` requires an enabled [`TwilioConfig`](#rellm-TwilioConfig)/[`BirdConfig`](#rellm-BirdConfig)/ [`TelnyxConfig`](#rellm-TelnyxConfig) in that same request, and `CONTACT_PROTOCOL_MAILTO` requires an enabled [`StalwartConfig`](#rellm-StalwartConfig) (with sending enabled)/ [`PostmarkConfig`](#rellm-PostmarkConfig)/[`SendgridConfig`](#rellm-SendgridConfig)/ [`MailgunConfig`](#rellm-MailgunConfig). Edited via the &#34;Enable SMS Sending&#34;/&#34;Enable Email Sending&#34; toggles on the Sign In &amp; Contact tab&#39;s &#34;SMS Configuration&#34;/&#34;Email Configuration&#34; sections (`SignInAndContactTab.smsConfigurationSection`/ `emailConfigurationSection`) -- see `docs/contact_integrations.md`. |
| preferred_verification_apis | [ContactVerificationAPI](#rellm-ContactVerificationAPI) | repeated | A server-preferred order of [`ContactVerificationAPI`](#rellm-ContactVerificationAPI) providers to try first when more than one of `twilio_config`/`bird_config`/`telnyx_config` below is enabled -- see `contact_verification::available_verification_apis` for the full preference-then-fallback ordering this feeds into [`ServerConfiguration.available_verification_apis`](#rellm-ServerConfiguration) below. Even when this is blank, an enabled provider is still tried (in the fixed default order Telnyx/Bird/Twilio) -- this field only matters when more than one is enabled and the admin wants a specific one tried first. Only serialized for admin users. |
| available_verification_apis | [ContactVerificationAPI](#rellm-ContactVerificationAPI) | repeated | Derived from whether [`TwilioConfig`](#rellm-TwilioConfig).twilio_enabled/ [`BirdConfig`](#rellm-BirdConfig).bird_enabled/ [`TelnyxConfig`](#rellm-TelnyxConfig).telnyx_enabled is true, ordered per `preferred_verification_apis` above. Serialized to every caller (not admin-only, unlike `preferred_verification_apis`/`twilio_config`/`bird_config`/`telnyx_config`) -- this is what a non-admin client should check to decide whether to show verification UI at all, without exposing any provider configuration. Independent of `supported_contact_protocols` above -- that&#39;s the admin&#39;s own on/off toggle (can disable `tel:` contact even while a provider stays enabled/configured), this is purely &#34;is at least one provider actually configured.&#34; |
| twilio_config | [TwilioConfig](#rellm-TwilioConfig) | optional | Twilio Config -- see [`TwilioConfig`](#rellm-TwilioConfig). Only serialized for admin users. |
| bird_config | [BirdConfig](#rellm-BirdConfig) | optional | Bird (bird.com, formerly MessageBird) Config -- a cheaper alternative to [`TwilioConfig`](#rellm-TwilioConfig) for SMS verification; see [`BirdConfig`](#rellm-BirdConfig)&#39;s own doc. Only serialized for admin users. |
| stripe_config | [StripeConfig](#rellm-StripeConfig) | optional | Stripe Config, backing the Marketplace (`market.proto`). Only serialized for admin users. |
| telnyx_config | [TelnyxConfig](#rellm-TelnyxConfig) | optional | Telnyx Config -- another alternative SMS verification provider to [`TwilioConfig`](#rellm-TwilioConfig) (see [`TelnyxConfig`](#rellm-TelnyxConfig)&#39;s own doc). Only serialized for admin users. |
| stalwart_config | [StalwartConfig](#rellm-StalwartConfig) | optional | Unlike the other configs, at least at the moment, the integration with Stalwart is designed to be *in-cluster*, not over the web. It relies on unsecured /email endpoint on port 27705 to receive mail from a Stalwart deployed within the same Kubernetes cluster, and can send mail (verification codes) through the same Stalwart&#39;s SMTP submission port. Only serialized for admin users. |
| custom_css_configuration | [CustomCSSConfiguration](#rellm-CustomCSSConfiguration) | optional | The server&#39;s [`CustomCSSConfiguration`](#rellm-CustomCSSConfiguration): which media its custom stylesheet uses and whether it forces the light or dark theme. Publicly readable. `custom_css` itself is always unset here -- fetch it with [`GetCustomCSS`](#grpc-api-GetCustomCSS), which is the only way to read the (potentially large) stylesheet text. Ignored by [`ConfigureServer`](#grpc-api-ConfigureServer); write it with [`ConfigureCustomCSS`](#grpc-api-ConfigureCustomCSS). |
| preferred_email_apis | [EmailVerificationAPI](#rellm-EmailVerificationAPI) | repeated | Email sending, parallel to the SMS providers above. A server-preferred order of [`EmailVerificationAPI`](#rellm-EmailVerificationAPI) providers to try first when more than one of `stalwart_config` (sending)/`postmark_config`/`sendgrid_config`/`mailgun_config` is enabled; same preference-then-fallback ordering as `preferred_verification_apis` (fallback order: Postmark, SendGrid, Mailgun, Stalwart). Only serialized for admin users. |
| available_email_apis | [EmailVerificationAPI](#rellm-EmailVerificationAPI) | repeated | The email providers that are enabled and configured, in the order they&#39;d be tried -- the email counterpart of `available_verification_apis`, serialized to every caller. |
| postmark_config | [PostmarkConfig](#rellm-PostmarkConfig) | optional | Postmark Config -- see [`PostmarkConfig`](#rellm-PostmarkConfig). Only serialized for admin users. |
| sendgrid_config | [SendgridConfig](#rellm-SendgridConfig) | optional | SendGrid Config -- see [`SendgridConfig`](#rellm-SendgridConfig). Only serialized for admin users. |
| mailgun_config | [MailgunConfig](#rellm-MailgunConfig) | optional | Mailgun Config -- see [`MailgunConfig`](#rellm-MailgunConfig). Only serialized for admin users. |
| app_store_connect_config | [AppStoreConnectConfig](#rellm-AppStoreConnectConfig) | optional | App Store Connect API credentials, used to set a Market product&#39;s App Store price from this server (`SyncApplePrice`). See [`AppStoreConnectConfig`](#rellm-AppStoreConnectConfig). Only serialized for admin users. (With none saved, the server&#39;s `APP_STORE_CONNECT_*` environment variables are used instead.) |
| apns_config | [ApnsConfig](#rellm-ApnsConfig) | optional | Apple Push Notification service keys, used to push Messages and fulfillment notes to the native app&#39;s devices. See [`ApnsConfig`](#rellm-ApnsConfig). Only serialized for admin users. (With none saved, the server&#39;s `APNS_*` environment variables are used instead.) |
| fcm_config | [FcmConfig](#rellm-FcmConfig) | optional | The Firebase Cloud Messaging service account, used to push Messages and fulfillment notes to the native Android app&#39;s devices. See [`FcmConfig`](#rellm-FcmConfig). Only serialized for admin users. (With none saved, the server&#39;s `FCM_SERVICE_ACCOUNT_JSON` environment variable is used instead.) |
| subdomain_settings | [SubdomainSettings](#rellm-SubdomainSettings) | optional | Set *only* on the virtual configuration a server returns to requests addressed to a user&#39;s Rellm Subdomain (`jon.bullcity.social` for `bullcity.social/jon` -- see [`SubdomainSettings`](#rellm-SubdomainSettings)). Never stored on a real `ServerConfiguration` and ignored by [`ConfigureServer`](#grpc-api-ConfigureServer): it is derived from the owner&#39;s [`UserSubdomain`](#rellm-UserSubdomain) (stored on the user), and edited through [`SaveSubdomainSettings`](#grpc-api-SaveSubdomainSettings). Clients tell a subdomain from a full server by checking `subdomain_settings?.subdomain_of`. |






<a name="rellm-ServerFailure"></a>

### ServerFailure
A panic or error of this server, as often as it happened: failures of the same kind, source, component and location are one.
It says what the code was doing, never for whom: no user, address or request is recorded, and what might be personal data is
left out of the message.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| id | [string](#string) |  |  |
| kind | [ServerFailureKind](#rellm-ServerFailureKind) |  |  |
| source | [ServerFailureSource](#rellm-ServerFailureSource) |  |  |
| component | [string](#string) |  | What failed, by `source`: the RPC (`GetPosts`), the route (`GET /media/&lt;id&gt;`), the job (`sync_sources`), or the task or module. May be empty. |
| location | [string](#string) |  | Where in the server&#39;s code, as `file:line`. Empty when not known. |
| message | [string](#string) |  | The latest one&#39;s message. |
| server_version | [string](#string) |  | The version of the server the latest one happened in (see `GetServiceVersion`). |
| occurrences | [uint64](#uint64) |  | How many times it happened since `first_at`. |
| first_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) |  |  |
| last_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) |  |  |






<a name="rellm-ServerInfo"></a>

### ServerInfo
User-facing information about the server displayed on the &#34;about&#34; page.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| name | [string](#string) | optional | Name of the server. |
| short_name | [string](#string) | optional | Short name of the server. Used in URLs, etc. (Currently unused.) |
| description | [string](#string) | optional | Description of the server. |
| privacy_policy | [string](#string) | optional | The server&#39;s privacy policy. Will be displayed during account creation and on the `/about` page. |
| logo | [ServerLogo](#rellm-ServerLogo) | optional | Multi-size logo data for the server. |
| web_user_interface | [WebUserInterface](#rellm-WebUserInterface) | optional | **Deprecated.** The web UI to use. Deprecated: the Elm SPA is the only web UI, so this no longer has any effect -- stored values (including the retired `REACT_TAMAGUI` and `FLUTTER_WEB`) are ignored. |
| colors | [ServerColors](#rellm-ServerColors) | optional | The color scheme for the server. |
| media_policy | [string](#string) | optional | The media policy for the server. Will be displayed during account creation and on the `/about` page. |
| disable_countabilibar | [bool](#bool) | optional | If set, the Elm SPA&#39;s &#34;Countabilibar&#34; -- the row under the breadcrumbs counting the posts and events a page shows per server/user, with checkboxes to hide them -- is not shown. (Field 9 was formerly `repeated string recommended_server_hosts`, replaced by `FederationInfo.servers`; stored configurations may still carry that old value, which is ignored.) |
| privacy_policy_updated_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) | optional | When `privacy_policy` was last changed. Set only by the server, when `ConfigureServer` actually changes the text (ignoring line endings and surrounding whitespace); whatever a client sends is ignored. Unset if it hasn&#39;t changed since the server started recording this. It is also the policy&#39;s *version*: what a user accepts, see `User.pending_policies` and `AcceptPolicies`. |
| media_policy_updated_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) | optional | The same for `media_policy`. |






<a name="rellm-ServerLogo"></a>

### ServerLogo
Logo data for the server. Built atop Rellm [`Media` APIs](#rellm-Media).


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| squareMediaId | [string](#string) | optional | The media ID for the square logo. |
| squareMediaIdDark | [string](#string) | optional | The media ID for the square logo in dark mode. |
| wideMediaId | [string](#string) | optional | The media ID for the wide logo. |
| wideMediaIdDark | [string](#string) | optional | The media ID for the wide logo in dark mode. |






<a name="rellm-StalwartConfig"></a>

### StalwartConfig
Stalwart is an extablished, open-source Rust email/contact/calendar server (think an Outlook or Google Workspace competitor).
Rellm can *receive* emails from Stalwart (via its MTA Hook webhook) and *send* email through
Stalwart&#39;s SMTP submission port -- both are designed to be in-cluster, see `deploys/email`.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| stalwart_receiving_enabled | [bool](#bool) |  | Enables receiving emails from the private, unsecured cluster-facing HTTP server at :27705/email. |
| stalwart_sending_enabled | [bool](#bool) |  | Enables sending email (verification codes, ...) through Stalwart&#39;s SMTP submission service. Requires `stalwart_smtp_host` and `stalwart_from_address`. |
| stalwart_smtp_host | [string](#string) |  | Host (usually the in-cluster Service name, e.g. `stalwart.email.svc.cluster.local`) of Stalwart&#39;s SMTP submission listener. |
| stalwart_smtp_port | [int32](#int32) |  | Submission port; 0 means 587 (STARTTLS submission). 465 means implicit TLS. |
| stalwart_smtp_username | [string](#string) |  | Credentials of the Stalwart account/app-password to authenticate (SMTP AUTH) as. |
| stalwart_smtp_password | [string](#string) |  | Write-only, like every other credential. |
| stalwart_from_address | [string](#string) |  | The `From` address -- must be one Stalwart accepts from `stalwart_smtp_username` and a domain Stalwart DKIM-signs for. |
| stalwart_from_name | [string](#string) |  | Optional display name for the `From` header. |
| stalwart_management_url | [string](#string) |  | Base URL of Stalwart&#39;s management HTTP API (e.g. `http://stalwart.email.svc.cluster.local:8080`), used *read-only* by the Sign In &amp; Contact tab to show queue depth, DNS records and received DMARC reports. Optional. |
| stalwart_management_token | [string](#string) |  | API key/bearer token for the management API (Stalwart &#34;API key&#34; principal). Write-only. |






<a name="rellm-StripeConfig"></a>

### StripeConfig
Stripe credentials backing the Marketplace (`market.proto`). Used both to create Checkout
Sessions/off-session renewal PaymentIntents (`stripe_secret_key`) and to verify incoming
webhook deliveries (`stripe_webhook_signing_secret`).


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| stripe_enabled | [bool](#bool) |  |  |
| stripe_secret_key | [string](#string) |  | Stripe Secret Key (starts with `sk_`), used as Bearer auth for all Stripe API calls made by this server (Checkout Session creation, off-session renewal charges). Never serialized once written -- same write-only treatment as `TwilioConfig.twilio_api_key_secret`. |
| stripe_publishable_key | [string](#string) |  | Stripe Publishable Key (starts with `pk_`). Not secret -- kept here (rather than derived from `stripe_secret_key`) so a future client-side Stripe Elements integration has what it needs, even though the current Checkout-based flow doesn&#39;t use it server-side at all. |
| stripe_webhook_signing_secret | [string](#string) |  | Signing secret (starts with `whsec_`) for the `/webhooks/stripe` endpoint, used to verify the `Stripe-Signature` header on incoming webhook deliveries. Never serialized once written -- same write-only treatment as `stripe_secret_key` above. |






<a name="rellm-SubdomainSettings"></a>

### SubdomainSettings
A user&#39;s Rellm Subdomain settings (stored on the user -- see [`UserSubdomain`](#rellm-UserSubdomain)).
A server answers requests whose `Host` is `&lt;subdomain&gt;.&lt;its frontend_host&gt;` (`ExternalCDNConfig.frontend_host`) over
both gRPC and HTTP, as a &#34;virtual server&#34; that shares everything with its parent (CDN configuration, contact
integrations, media, login) except that it is scoped to one user: `GetPosts`/`GetEvents` only return that user&#39;s
content (plus whatever the `share_content_from_*` toggles add), and `GetServerConfiguration` describes the user
(see `subdomain_of`) rather than the whole server. The owner edits these settings with
[`SaveSubdomainSettings`](#grpc-api-SaveSubdomainSettings); the subdomain exists while the owner has a
`PURCHASE_TYPE_SUBDOMAIN` subscription in force or an `ADMIN` enabled it for them.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| subdomain_of | [string](#string) |  | The user ID of the subdomain&#39;s owner -- the user whose profile the subdomain&#39;s About tab shows and whose content it is scoped to. Server-assigned; ignored on `SaveSubdomainSettings`. |
| subdomain | [string](#string) |  | The subdomain&#39;s DNS label (`jon` for `jon.bullcity.social`), lower case. Set to the owner&#39;s username when the subdomain is first enabled. Server-assigned; ignored on `SaveSubdomainSettings`. |
| share_content_from_followers | [bool](#bool) |  | Also show posts/events by users who *follow* the owner (an accepted `Follow` of the owner). |
| share_content_from_following | [bool](#bool) |  | Also show posts/events by users the owner *follows* (an accepted `Follow` by the owner). |
| share_content_from_friends | [bool](#bool) |  | Also show posts/events by the owner&#39;s *friends* -- users who follow the owner and whom the owner follows back. |
| custom_css_configuration | [CustomCSSConfiguration](#rellm-CustomCSSConfiguration) | optional | The subdomain&#39;s own custom stylesheet, edited in the Theme tab and served at `/custom_css.css` on the subdomain. Same validation as [`ConfigureCustomCSS`](#grpc-api-ConfigureCustomCSS) (`media_ids` must be `GLOBAL_PUBLIC`). `custom_css` is never carried in `User.subdomain` or in `GetServerConfiguration`&#39;s copy -- read the text with `GetCustomCSS` on the subdomain&#39;s host, same as `ServerConfiguration.custom_css_configuration`. On `SaveSubdomainSettings`, an unset `custom_css` keeps the stored stylesheet. |
| custom_frontend_host | [string](#string) | optional | A domain the owner points at this server to serve the subdomain from -- e.g. `usersite.com` as the frontend for `jon.bullcity.social`, whose gRPC backend stays `jon.&lt;ExternalCDNConfig.backend_host&gt;`. The owner owns the DNS/CDN for it, like the server&#39;s own `ExternalCDNConfig.frontend_host`. A request whose `Host` is this domain resolves to the subdomain exactly like `&lt;subdomain&gt;.&lt;frontend_host&gt;` does, and the subdomain&#39;s virtual `ServerConfiguration.external_cdn_config.frontend_host` is this domain instead, so pages adopt it as the site&#39;s identity -- which makes `&lt;subdomain&gt;.&lt;frontend_host&gt;` itself a non-primary address (it still answers, but a page loaded there would turn into this domain). Lower case, a hostname with at least one dot: no scheme, port or path, not an IP address, and not the server&#39;s own `frontend_host`/`backend_host` or anything beneath them. Unique among users; a domain held by a user whose subdomain is no longer enabled is free for another to take. On `SaveSubdomainSettings`: unset keeps the stored value, an empty string clears it. Unset in a `GetServerConfiguration` reply when there is none.<br><br>**The domain must be proven to be the owner&#39;s** before it serves anything: a newly set domain is *pending* (stored, shown to its owner in `User.subdomain`, but not resolved, and not the virtual `ExternalCDNConfig.frontend_host`) until the owner publishes the DNS `TXT` record `custom_frontend_host_challenge` describes (at `_rellm-challenge.&lt;the domain&gt;`) and the server sees it. The server looks whenever `SaveSubdomainSettings` is sent the *same* `custom_frontend_host` the user already has while it is still pending (there is no other &#34;verify&#34; call), and a response that now has `custom_frontend_host_verified` is the answer. A pending domain does not keep anyone else from claiming it (the new claim replaces it); a verified one does, while its owner&#39;s subdomain is enabled (`frontend_host_taken`). In a `GetServerConfiguration` reply (everyone&#39;s view) `custom_frontend_host` is only ever set when verified. |
| site_name | [string](#string) | optional | The site&#39;s own name, shown in place of the owner&#39;s display name (their real name, else their username) in the nav, the About tab, the browser title, link previews and the web app manifest (`ServerInfo.name` of the virtual `ServerConfiguration`). Public by the owner&#39;s own choice, so it is shown even when their profile isn&#39;t. Trimmed, at most 100 characters, no control characters. Here -- in `User.subdomain`, `GetServerConfiguration`&#39;s `subdomain_settings` -- it is the *stored override*: unset when the owner never set one, in which case the virtual `ServerInfo.name` is the owner&#39;s display name. On `SaveSubdomainSettings`: unset keeps the stored value, an empty string clears it (back to the owner&#39;s display name). |
| site_short_name | [string](#string) | optional | The site&#39;s short name (`ServerInfo.short_name` of the virtual `ServerConfiguration`): the web app manifest&#39;s `short_name`, and what link previews call the site. Defaults to the owner&#39;s username. Trimmed, at most 30 characters, no control characters. Same unset / empty-string rules as `site_name`. |
| site_description | [string](#string) | optional | The site&#39;s description, Markdown (`ServerInfo.description` of the virtual `ServerConfiguration`): shown on the About tab, in link previews and in the web app manifest. Defaults to the owner&#39;s bio -- which is only shown when their profile is visible to the reader; an explicit description is always shown. At most 10,000 characters. Same unset / empty-string rules as `site_name`. |
| custom_tabs | [CustomNavigationTabSet](#rellm-CustomNavigationTabSet) | optional | The site&#39;s own navigation: which tabs it shows (and where), what its home page is, and how the tabs are laid out -- the subdomain&#39;s counterpart of `ServerConfiguration.custom_tabs`, with the same validation (distinct paths, reserved paths only for their own tab, ...) plus what a one-user site allows: * tab targets are limited to the pages a subdomain has -- `EVENTS_TAB`, `POSTS_TAB`, `MEDIA_TAB`, `VIDEO_TAB`, `AUDIO_TAB`, `IMAGES_TAB`, `ABOUT_TAB` -- or a `post_id`; never People/Market/Home, nor `is_profile` (the About tab is the owner&#39;s profile); * every `post_id` (a tab&#39;s, the home page&#39;s, and the home page&#39;s `pinned_post_ids`) must be a post the owner wrote (`subdomain_tab_post_not_owned`, `subdomain_tab_post_not_found`); * every `icon_media_id` must be an existing `GLOBAL_PUBLIC` media item (anything less would not load for the site&#39;s visitors), like a stylesheet&#39;s `media_ids`; * at most 12 tabs, titles at most 40 characters. Here it is the stored value -- unset when the owner never customized the navigation, in which case the virtual `ServerConfiguration.custom_tabs` is the default subdomain tab set (Events, Posts, Media, Video, Audio, About). On `SaveSubdomainSettings`: unset keeps the stored value; a set with no `home`, no `tabs` and the default `tab_style` resets the navigation to the default; `tabs` left empty with a `home` or `tab_style` customizes only those, keeping the default tabs. |
| site_logo | [ServerLogo](#rellm-ServerLogo) | optional | The site&#39;s own logo (`ServerInfo.logo` of the virtual `ServerConfiguration`): the square one is the site&#39;s favicon (`/favicon.ico`, `/favicon.png`), the web app manifest&#39;s icon and its link previews&#39; `og:image`; the wide ones are the nav&#39;s wordmark where a frontend has one. Every media id must be an existing `GLOBAL_PUBLIC` media item (`subdomain_logo_media_not_found`, `subdomain_logo_media_must_be_global_public`). The parent server&#39;s logo is never shown on a subdomain: with none set here the site has the generic Rellm favicon and no preview image. On `SaveSubdomainSettings`: unset keeps the stored logo; a `ServerLogo` with no media id at all clears it. |
| site_colors | [ServerColors](#rellm-ServerColors) | optional | The site&#39;s colors (`ServerInfo.colors` of the virtual `ServerConfiguration`): `primary` also becomes the web app manifest&#39;s theme/background color and the `--primary-color` of `/custom_css.css`, `navigation` the nav&#39;s. Each is an ARGB `uint32` like the server&#39;s own. The parent&#39;s colors are never shown on a subdomain. On `SaveSubdomainSettings`: unset keeps the stored colors; a `ServerColors` with no color at all clears them. |
| site_privacy_policy | [string](#string) | optional | The site&#39;s own privacy policy (Markdown). It does not replace the server&#39;s -- accounts live on the server and are governed by its policy -- but is shown after it, under a rule, in the virtual `ServerInfo.privacy_policy` (so on the About tab and during account creation). At most 20,000 characters. Same unset / empty-string rules as `site_name`. |
| site_media_policy | [string](#string) | optional | The site&#39;s own media policy: like `site_privacy_policy`, appended to the server&#39;s `ServerInfo.media_policy`. |
| disable_countabilibar | [bool](#bool) | optional | Overrides `ServerInfo.disable_countabilibar` for this site: `true` hides the Countabilibar, `false` shows it even if the server hides it. Unset in a stored value = follow the server. On `SaveSubdomainSettings`: unset keeps the stored value (there is no way back to &#34;follow the server&#34; -- send the server&#39;s own value instead). |
| custom_frontend_host_verified | [bool](#bool) | optional | Whether `custom_frontend_host` has been proven to be the owner&#39;s (see there). Unset when there is no custom domain, and in `GetServerConfiguration` replies (where a domain is only listed once verified). |
| custom_frontend_host_challenge | [string](#string) | optional | While `custom_frontend_host` is pending: the value of the DNS `TXT` record to publish at `_rellm-challenge.&lt;custom_frontend_host&gt;` to prove it -- `rellm-site-verification=&lt;random token&gt;`. The token is specific to this claim (a new claim, even of the same domain, has a new one). Unset once verified, when there is no custom domain, and in `GetServerConfiguration` replies. |






<a name="rellm-TelnyxConfig"></a>

### TelnyxConfig
Telnyx (https://telnyx.com) Config -- an alternative SMS verification provider to
[`TwilioConfig`](#rellm-TwilioConfig), with a simpler single-API-key auth model like
[`BirdConfig`](#rellm-BirdConfig)&#39;s. See `docs/contact_integrations.md` for full setup steps.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| telnyx_enabled | [bool](#bool) |  |  |
| telnyx_api_key | [string](#string) |  | The Telnyx v2 API Key (starts with `KEY`), used as Bearer auth for Telnyx&#39;s Messaging API (`POST /v2/messages`). Never serialized once written -- same write-only treatment as [`TwilioConfig.twilio_api_key_secret`](#rellm-TwilioConfig)/ [`BirdConfig.bird_access_key`](#rellm-BirdConfig). |
| telnyx_from_number | [string](#string) |  | The Telnyx-provisioned sending number for outbound verification SMS (E.164, e.g. a toll-free number). Not secret. |
| telnyx_messaging_profile_id | [string](#string) |  | The Telnyx Messaging Profile ID that `telnyx_from_number` is assigned to -- required by Telnyx&#39;s Messaging API to actually send (`messaging_profile_id` on `POST /v2/messages`). Not secret. |
| telnyx_webhook_signing_key | [string](#string) |  | Telnyx&#39;s account-level public key (Mission Control Portal -&gt; Keys &amp; Credentials -&gt; Public Key), used to verify the `telnyx-signature-ed25519`/`telnyx-timestamp` headers on inbound deliveries to `/contact_integrations/telnyx/receive` (Ed25519; see https://developers.telnyx.com/docs/messaging/messages/receiving-webhooks and `docs/contact_integrations.md`). Actually a public key, not a secret, but kept write-only (always blanked to `&#34;&#34;` once written) for the same &#34;don&#39;t echo config back&#34; treatment as every other credential here -- see `TwilioConfig.twilio_webhook_signing_key`&#39;s own doc for the full reasoning, including why storing a key here doesn&#39;t by itself turn verification on. |
| use_telnyx_webhook_signing_key | [bool](#bool) |  | Whether `telnyx_webhook_signing_key` above is actually used to verify inbound deliveries -- same &#34;explicit opt-in, defaults to `false`&#34; reasoning as [`TwilioConfig.use_twilio_webhook_signing_key`](#rellm-TwilioConfig). |






<a name="rellm-TwilioConfig"></a>

### TwilioConfig
Twilio credentials, authenticated via a Twilio **API Key** (`twilio_api_key_sid`/
`twilio_api_key_secret`) -- deliberately *not* the account&#39;s own Auth Token. A server&#39;s Auth
Token is a single unscoped, unrevocable-without-rotating-everything credential with full access
to the whole Twilio account; an API Key is its own separate, individually-revocable credential
pair meant for exactly this kind of integration. `twilio_account_sid` is still required (Twilio
resource URLs are always addressed by the actual Account SID), but it is *not* used to
authenticate -- only the API Key SID/Secret pair is. See
https://www.twilio.com/docs/iam/api-keys/restricted-api-keys for the recommended
permission when creating one: `/twilio/messaging/messages/create` (nothing else is needed just
to send verification SMS). See `docs/contact_integrations.md` for full setup steps (API key
creation, inbound webhook registration), and [`ContactMethod`](#rellm-ContactMethod)
(`users.proto`) for how a verified `tel:` contact method surfaces this provider.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| twilio_enabled | [bool](#bool) |  |  |
| twilio_account_sid | [string](#string) |  | The Twilio Account SID (starts with `AC`). Used only in the API&#39;s URL path -- *never* as an authentication credential. Public (among admins) -- freely serialized. |
| twilio_api_key_sid | [string](#string) |  | The Twilio API Key&#39;s SID (starts with `SK`), used as the Basic Auth username. Public (among admins) -- freely serialized; it&#39;s useless without the Secret below, same as a username alone. |
| twilio_api_key_secret | [string](#string) |  | The Twilio API Key&#39;s Secret, used as the Basic Auth password. Never serialized once written. |
| twilio_from_number | [string](#string) |  | The Twilio-provisioned sending number for outbound verification SMS. Not secret. |
| twilio_webhook_signing_key | [string](#string) |  | The Twilio Account&#39;s Auth Token, used *only* to verify the `X-Twilio-Signature` header on inbound deliveries to `/contact_integrations/twilio/receive` (see https://www.twilio.com/docs/usage/webhooks/webhooks-security and `docs/contact_integrations.md`). Never used to authenticate outbound API calls -- this message&#39;s own doc explains why the Auth Token is deliberately excluded from that role; this is the one narrow exception, since signature verification is the one thing only the Auth Token (not an API Key) can do. Write-only like every other credential here -- always blanked to `&#34;&#34;` once written, so a client can never read the real value back. Sending an empty value back on `ConfigureServer` means &#34;leave whatever&#39;s already stored alone,&#34; same as every other write-only field&#39;s blank-means-no-op rule. Whether this key is actually *used* to verify inbound deliveries is controlled independently by `use_twilio_webhook_signing_key` below -- storing a key here doesn&#39;t by itself turn verification on. |
| use_twilio_webhook_signing_key | [bool](#bool) |  | Whether `twilio_webhook_signing_key` above is actually used to verify inbound `/contact_integrations/twilio/receive` deliveries. Defaults to `false` (unverified) even once a key is stored -- an admin must explicitly opt in, same &#34;explicit switch, not implicit from presence&#34; reasoning `SignInAndContactTab`&#39;s own &#34;Use Webhook Signing Key&#34; toggle exists for. `false` while this is `false` means inbound deliveries are accepted without signature verification, same fail-safe-direction reasoning as before (see this message&#39;s own doc and `docs/contact_integrations.md`) -- the only effect an unauthenticated/spoofed delivery can have either way is *revoking* consent, never granting it. |






<a name="rellm-WebPushConfig"></a>

### WebPushConfig
Web Push (VAPID) configuration for the server.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| public_vapid_key | [string](#string) |  | Public VAPID key for the server. |
| private_vapid_key | [string](#string) |  | Private VAPID key for the server. *Never serialized to the client.* Admins: Edit this in the database&#39;s JSONB column directly. |





 


<a name="rellm-AuthenticationFeature"></a>

### AuthenticationFeature
Authentication features that can be enabled/disabled by the server admin.

| Name | Number | Description |
| ---- | ------ | ----------- |
| AUTHENTICATION_FEATURE_UNKNOWN | 0 | An authentication feature that is not known to the server. (Likely, the client and server use different versions of the Rellm protocol.) |
| CREATE_ACCOUNT_WITH_PASSWORD | 1 | Users can sign up for an account. |
| CREATE_ACCOUNT_WITH_SMS | 2 | Users can sign up for an account via SMS. |
| CREATE_ACCOUNT_WITH_EMAIL | 3 | Users can sign up for an account via email. |
| LOGIN_WITH_PASSWORD | 11 | Users can sign in with an existing account. |
| LOGIN_WITH_SMS | 12 | Users can sign in with an existing account via SMS. |
| LOGIN_WITH_EMAIL | 13 | Users can sign in with an existing account via email. |



<a name="rellm-CalendarDisplayMode"></a>

### CalendarDisplayMode
The Events Calendar&#39;s default UI granularity.

| Name | Number | Description |
| ---- | ------ | ----------- |
| CALENDAR_DISPLAY_WEEK | 0 | Shows a 7-day week at a time. Good default for most servers. |
| CALENDAR_DISPLAY_MONTH | 1 | Shows a full month at a time. Better for servers with fewer events. |
| CALENDAR_DISPLAY_DAY | 3 | Shows a single day at a time. Better for servers with many events. |



<a name="rellm-ClusterResource"></a>

### ClusterResource
A resource `ClusterResources.conductor_host` can hand out an exclusive, cluster-wide lock on
via [`LockClusterResources`](#grpc-api-LockClusterResources)/
[`FreeClusterResources`](#grpc-api-FreeClusterResources).

| Name | Number | Description |
| ---- | ------ | ----------- |
| CLUSTER_RESOURCE_BROWSER | 0 | The ability to launch a headless Chrome/Brave browser - see `ClusterResources`&#39;s own doc for why more than one running at once across a cluster&#39;s instances can be a problem. |
| CLUSTER_RESOURCE_FFMPEG | 1 |  |
| CLUSTER_RESOURCE_IMAGEMAGICK | 2 |  |



<a name="rellm-ContactProtocol"></a>

### ContactProtocol
The two contact schemes [`ContactMethod.value`](#rellm-ContactMethod) (`users.proto`) may take --
see [`ServerConfiguration.supported_contact_protocols`](#rellm-ServerConfiguration) for the
server-wide setting keyed off this enum, and `docs/contact_integrations.md` for the full picture.

| Name | Number | Description |
| ---- | ------ | ----------- |
| CONTACT_PROTOCOL_TEL | 0 | `tel:` (phone/SMS) contact. Requires an enabled [`TwilioConfig`](#rellm-TwilioConfig)/ [`BirdConfig`](#rellm-BirdConfig)/[`TelnyxConfig`](#rellm-TelnyxConfig). |
| CONTACT_PROTOCOL_MAILTO | 1 | `mailto:` (email) contact. Requires an enabled, configured email provider: [`StalwartConfig`](#rellm-StalwartConfig) (with `stalwart_sending_enabled`), [`PostmarkConfig`](#rellm-PostmarkConfig), [`SendgridConfig`](#rellm-SendgridConfig) or [`MailgunConfig`](#rellm-MailgunConfig). |



<a name="rellm-ContactVerificationAPI"></a>

### ContactVerificationAPI
The SMS providers [`ServerConfiguration.preferred_verification_apis`](#rellm-ServerConfiguration)/
[`available_verification_apis`](#rellm-ServerConfiguration) order between --
[`TwilioConfig`](#rellm-TwilioConfig), [`BirdConfig`](#rellm-BirdConfig), and
[`TelnyxConfig`](#rellm-TelnyxConfig). See `contact_verification.rs`&#39;s own module doc for the
preference-then-fallback logic these values drive.

| Name | Number | Description |
| ---- | ------ | ----------- |
| CONTACT_VERIFICATION_API_TWILIO | 0 |  |
| CONTACT_VERIFICATION_API_BIRD | 1 |  |
| CONTACT_VERIFICATION_API_TELNYX | 2 |  |



<a name="rellm-DefaultPostsSort"></a>

### DefaultPostsSort
The feed the Posts page shows by default. See `PostSettings.default_sort`.

| Name | Number | Description |
| ---- | ------ | ----------- |
| DEFAULT_POSTS_SORT_RECENT | 0 | &#34;Recent Posts&#34; -- newest first. |
| DEFAULT_POSTS_SORT_POPULAR | 1 | &#34;Recently Popular Posts&#34; -- stars and responses, decayed by age. |
| DEFAULT_POSTS_SORT_FOLLOWING | 2 | &#34;Following Posts&#34; -- only what the signed-in accounts follow. Visitors who aren&#39;t signed in anywhere (and so aren&#39;t offered that option) get `RECENT` instead. |



<a name="rellm-EmailVerificationAPI"></a>

### EmailVerificationAPI
The email providers [`ServerConfiguration.preferred_email_apis`](#rellm-ServerConfiguration)/
[`available_email_apis`](#rellm-ServerConfiguration) order between -- the email counterpart of
[`ContactVerificationAPI`](#rellm-ContactVerificationAPI).

| Name | Number | Description |
| ---- | ------ | ----------- |
| EMAIL_VERIFICATION_API_POSTMARK | 0 |  |
| EMAIL_VERIFICATION_API_SENDGRID | 1 |  |
| EMAIL_VERIFICATION_API_MAILGUN | 2 |  |
| EMAIL_VERIFICATION_API_STALWART | 3 |  |



<a name="rellm-NavigationTab"></a>

### NavigationTab
The default navigation tabs in Rellm&#39;s Elm UI.

| Name | Number | Description |
| ---- | ------ | ----------- |
| HOME_TAB | 0 | The home/landing tab. |
| EVENTS_TAB | 10 | The Events tab. |
| POSTS_TAB | 11 | The Posts tab. |
| PEOPLE_TAB | 12 | The People tab. |
| ABOUT_TAB | 15 | The About tab. |
| MARKET_TAB | 16 | The Market tab. |
| MEDIA_TAB | 17 | The Media tab: Video, Audio, Images and (when logged in) My Media sub-tabs. Reserved path: `media`. |
| VIDEO_TAB | 18 | The Video tab (a YouTube-alike over `GetMedia` with `content_type: &#34;video/*&#34;`). Reserved paths: `video`, `videos`. |
| AUDIO_TAB | 19 | The Audio tab (a Spotify-alike over `GetMedia` with `content_type: &#34;audio/*&#34;`). Reserved path: `audio`. |
| IMAGES_TAB | 20 | The Images tab (a photo-gallery view over `GetMedia` with `content_type: &#34;image/*&#34;`). Reserved path: `images`. |



<a name="rellm-NavigationTabStyle"></a>

### NavigationTabStyle
How a nav tab&#39;s icon and title are shown together, if at all. Applies uniformly to every tab
(`tabs` above, or the predefined `EVENTS_TAB`/`POSTS_TAB`/`PEOPLE_TAB`/`ABOUT_TAB` set when `tabs`
itself is unset) - there&#39;s no per-tab override.

| Name | Number | Description |
| ---- | ------ | ----------- |
| NAVIGATION_TAB_ICON_ONLY | 0 | Just the icon/emoji, no visible title (Rellm&#39;s original, still-default look). |
| NAVIGATION_TAB_TEXT_ONLY | 1 | Just the title text, no visible icon. |
| NAVIGATION_TAB_ICON_AND_TEXT_BELOW | 2 | Icon above, title below, stacked in one tab. |
| NAVIGATION_TAB_ICON_AND_TEXT_RIGHT | 3 | Icon and title side by side, icon first. |



<a name="rellm-PrivateUserStrategy"></a>

### PrivateUserStrategy
Strategy when a user sets their visibility to `PRIVATE`.

| Name | Number | Description |
| ---- | ------ | ----------- |
| ACCOUNT_IS_FROZEN | 0 | `PRIVATE` Users can&#39;t see other Users (only `PUBLIC_GLOBAL` Visilibity Users/Posts/Events). Other users can&#39;t see them. |
| LIMITED_CREEPINESS | 1 | Users can see other users they follow, but only `PUBLIC_GLOBAL` Visilibity Posts/Events. Other users can&#39;t see them. |
| LET_ME_CREEP_ON_PPL | 2 | Users can see other users they follow, including their `PUBLIC_SERVER` Posts/Events. Other users can&#39;t see them. |



<a name="rellm-ServerFailureKind"></a>

### ServerFailureKind
How one of the server&#39;s processes failed.

| Name | Number | Description |
| ---- | ------ | ----------- |
| SERVER_FAILURE_KIND_UNKNOWN | 0 | A kind this version of the protocol doesn&#39;t know. |
| SERVER_FAILURE_PANIC | 1 | The code panicked: a bug, or something it relies on (say, the database) was missing. What it was doing was abandoned. |
| SERVER_FAILURE_ERROR | 2 | The code noticed that something went wrong, and logged it as an error or answered with one. |



<a name="rellm-ServerFailureSource"></a>

### ServerFailureSource
Which part of the server failed.

| Name | Number | Description |
| ---- | ------ | ----------- |
| SERVER_FAILURE_SOURCE_UNKNOWN | 0 | A source this version of the protocol doesn&#39;t know. |
| SERVER_FAILURE_RPC | 1 | An RPC of this API (served by Tonic). |
| SERVER_FAILURE_WEB | 2 | A page, media file, feed or webhook of the website (served by Rocket). |
| SERVER_FAILURE_BACKGROUND_JOB | 3 | A background job, or another process of its own such as the embedding service. |
| SERVER_FAILURE_SERVER_TASK | 4 | Something the server process does by itself, outside any request: following the inbox, sending push notifications, ... |



<a name="rellm-WebUserInterface"></a>

### WebUserInterface
Formerly offered a choice of web UIs. Deprecated along with `ServerInfo.web_user_interface`: the Elm SPA is the only
web UI Rellm servers have, and serves every path, so no value of this enum changes anything anymore. (The
React/Tamagui and Flutter Web apps were removed; the server redirects `/tamagui/...` and `/flutter/...` to Elm.)

| Name | Number | Description |
| ---- | ------ | ----------- |
| FLUTTER_WEB | 0 | Flutter Web, loaded from /app. Removed; ignored. |
| HANDLEBARS_TEMPLATES | 1 | Handlebars templates. Removed long ago; ignored. |
| REACT_TAMAGUI | 2 | React UI using Tamagui (a React Native UI library). Removed; ignored. |
| ELM_SPA | 3 | The Elm SPA client. Loaded from /. The only web UI. |


 

 

 



<a name="federation-proto"></a>
<p align="right"><a href="#top">Top</a></p>

## federation.proto



<a name="rellm-BlueskyServer"></a>

### BlueskyServer
A Bluesky/AT Protocol AppView clients may read public posts from anonymously. See `FederationInfo.bluesky_servers`.

AT Protocol splits &#34;a server&#34; into several roles: a Personal Data Server (PDS) stores an account&#39;s
data and handles its login, while an AppView serves the read side (feeds, threads, profiles). Every
AppView indexes the same global network, so an anonymous &#34;Bluesky server&#34; in Rellm&#39;s UI is really an
AppView - the public one run by Bluesky PBC is `public.api.bsky.app`, which allows unauthenticated
reads (with CORS) of public data. A connected *account* is separate: it logs in at its own PDS
(not necessarily `bsky.social`), which proxies reads to an AppView on the account&#39;s behalf.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| host | [string](#string) |  | The AppView&#39;s API hostname, e.g. &#34;public.api.bsky.app&#34; (shown to users as &#34;bsky.app&#34;). |
| configured_by_default | [bool](#bool) | optional | Indicates to UI clients that they should add the indicated AppView to the user&#39;s browsed Bluesky sources by default (switched off unless also `pinned_by_default`). |
| pinned_by_default | [bool](#bool) | optional | Indicates to UI clients that they should add *and enable* the indicated AppView by default (showing its public feed alongside the &#34;main&#34; server). Only one Bluesky source (an AppView or a connected account) is shown at a time, so clients should ignore all but the first of these. |
| logo_url | [string](#string) | optional | URL of an image to show as this AppView&#39;s logo in clients&#39; server lists (an `https://` URL; clients ignore anything else). Unlike a Mastodon instance (`GET /api/v1/instance` has a `thumbnail`) or a Rellm server (which carries its own `ServerLogo`), an AppView has no way to describe itself, so there is nothing to discover one from - it has to be provided here. Clients show a built-in logo for Bluesky&#39;s own public AppView (`public.api.bsky.app`) when this is unset, and a plain placeholder for any other AppView. |






<a name="rellm-ExchangeMastodonCodeRequest"></a>

### ExchangeMastodonCodeRequest
Request of `ExchangeMastodonCode`: finishes a sign-in to a Mastodon instance through the app this server&#39;s admin
registered there (`MastodonServer`).


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| instance_host | [string](#string) |  | The instance signed in to, as in `MastodonServer.domain`. Must be one of this server&#39;s `mastodon_servers`. |
| code | [string](#string) |  | The authorization code the instance&#39;s `/oauth/authorize` page handed back. |
| code_verifier | [string](#string) |  | The PKCE verifier whose challenge was sent to `/oauth/authorize`. |
| redirect_uri | [string](#string) |  | The redirect URI that was sent to `/oauth/authorize`, exactly. |






<a name="rellm-ExchangeMastodonCodeResponse"></a>

### ExchangeMastodonCodeResponse
Response of `ExchangeMastodonCode`. The server keeps neither token.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| access_token | [string](#string) |  | The user&#39;s access token at the instance. |
| refresh_token | [string](#string) | optional | Unset when the instance issued none (as Mastodon&#39;s own tokens don&#39;t expire, it normally doesn&#39;t). |






<a name="rellm-FacebookAuthConfig"></a>

### FacebookAuthConfig
Facebook authentication configuration for the server.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| app_id | [string](#string) |  | The Facebook App ID for the server. |
| app_secret | [string](#string) |  | The Facebook App Secret for the server. *Never serialized to the client.* Admins: Edit this in the database&#39;s JSONB column directly. |






<a name="rellm-FederatedAccount"></a>

### FederatedAccount
Some user on a Rellm server.
Most commonly a different server than the one serving up FederatedAccount data,
but users may also federate multiple accounts on the same server.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| host | [string](#string) |  | The DNS hostname of the server that this user is on. |
| user_id | [string](#string) |  | The user ID of the user on the server. |






<a name="rellm-FederatedServer"></a>

### FederatedServer
A server that this server will federate with.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| host | [string](#string) |  | The DNS hostname of the server to federate with. |
| configured_by_default | [bool](#bool) | optional | Indicates to UI clients that they should enable/configure the indicated server by default. |
| pinned_by_default | [bool](#bool) | optional | Indicates to UI clients that they should pin the indicated server by default (showing its Events and Posts alongside the &#34;main&#34; server). |






<a name="rellm-FederationInfo"></a>

### FederationInfo
The federation configuration for a Rellm server.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| servers | [FederatedServer](#rellm-FederatedServer) | repeated | A list of servers that this server will federate with. |
| unsecure_localhost_federated_auth_enabled | [bool](#bool) | optional | If true, this server permits cross-server (&#34;Sign in from...&#34;) federated auth to hand tokens to a plaintext `http://localhost` frontend, for local development. Frontends should otherwise refuse to send/receive federated auth tokens for `localhost`, and should show a warning to the user whenever they do proceed. Unset (including on servers predating this field) means false.<br><br>Note this is only a frontend-enforced measure: the backend can&#39;t stop a modified client from moving its own tokens wherever it likes. |
| facebook_auth_config | [FacebookAuthConfig](#rellm-FacebookAuthConfig) | optional | Facebook authentication configuration for the server. If set, allows users to create Facebook (and Instagram) SyncDestinations for their Posts and Occasions. |
| x_twitter_auth_config | [XTwitterAuthConfig](#rellm-XTwitterAuthConfig) | optional | X (Twitter) authentication configuration for the server. If set, allows users to create X (Twitter) SyncDestinations for their Posts and Occasions - an admin registers one X Developer App here, and every user on the server connects their own X account through it via OAuth, the same relationship `facebook_auth_config` has to individual Facebook Pages. Until set, [`XTwitterAccount`](#rellm-XTwitterAccount) SyncDestinations always fail with `x_twitter_app_not_configured`. |
| mastodon_servers | [MastodonServer](#rellm-MastodonServer) | repeated | Mastodon instances this server has a registered OAuth app on, letting users connect/read their own account on that instance. Unlike Facebook/X, Mastodon has no single central platform to register an app against - every instance is its own separate OAuth authority, so an admin has to register an app on each instance individually before users on it can connect. If a user&#39;s instance isn&#39;t listed here, clients should surface a &#34;not configured&#34; alert rather than attempting to open an OAuth popup with no app to authorize against. (A client could instead dynamically self-register a throwaway app with the instance directly, via Mastodon&#39;s own `POST /api/v1/apps`, and skip this entirely - Mastodon itself supports that. But that&#39;s a client-side choice the Rellm protocol doesn&#39;t get involved in either way: this field only covers the admin-pre-registered path, which is what lets an app ID be shown/reused consistently across every client on this server rather than each one self-registering its own.) |
| bluesky_servers | [BlueskyServer](#rellm-BlueskyServer) | repeated | Bluesky/AT Protocol AppViews clients may read public posts from without any account - see [`BlueskyServer`](#rellm-BlueskyServer). Unlike `mastodon_servers`, there are no secrets here: AT Protocol has no per-client app registration, so this list is purely a &#34;which AppViews should clients browse by default&#34; recommendation, mirroring `servers`&#39; `configured_by_default`/ `pinned_by_default`. |






<a name="rellm-GetServiceVersionResponse"></a>

### GetServiceVersionResponse
Version information for the Rellm server.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| version | [string](#string) |  | The version of the Rellm server. May be suffixed with the GitHub SHA of the commit that generated the binary for the server. |






<a name="rellm-MastodonServer"></a>

### MastodonServer
A Mastodon instance this server has a registered OAuth app on. See `FederationInfo.mastodon_servers`.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| domain | [string](#string) |  | The Mastodon instance&#39;s hostname, e.g. &#34;mastodon.social&#34;. |
| app_id | [string](#string) |  | The registered app&#39;s Client ID for this instance. Safe to serialize to clients - used directly to build the instance&#39;s `/oauth/authorize` URL, the same way `FacebookAuthConfig.app_id`/ `XTwitterAuthConfig.client_id` are. |
| app_secret | [string](#string) |  | The registered app&#39;s Client Secret for this instance. *Never serialized to the client.* Write-only: admins set it with `ConfigureServer` (a blank one keeps what is stored). Used server-side to exchange an authorization code for an access token once a user completes the OAuth popup - see `ExchangeMastodonCode`, which can&#39;t work without it. |
| configured_by_default | [bool](#bool) | optional | Indicates to UI clients that they should browse the indicated instance&#39;s public timeline by default (added to it with no OAuth/account needed at all - see this message&#39;s own doc on the difference between browsing and connecting). |
| pinned_by_default | [bool](#bool) | optional | Indicates to UI clients that they should pin the indicated instance by default (showing its Posts alongside the &#34;main&#34; server). Currently has the same effect as `configured_by_default` - as of this writing, clients have no &#34;added but not shown&#34; state for a browsed instance the way `FederatedServer.pinned_by_default`&#39;s `Server.enabled` does, so there&#39;s nothing for this to mean *in addition to* `configured_by_default`. Kept as its own field for symmetry with `FederatedServer`, and in case that changes. |






<a name="rellm-XTwitterAuthConfig"></a>

### XTwitterAuthConfig
X (Twitter) authentication configuration for the server. See `FederationInfo.x_twitter_auth_config`.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| client_id | [string](#string) |  | The X Developer App&#39;s Client ID for the server. |
| client_secret | [string](#string) |  | The X Developer App&#39;s Client Secret for the server. *Never serialized to the client.* Admins: Edit this in the database&#39;s JSONB column directly. |





 

 

 

 



<a name="sync-proto"></a>
<p align="right"><a href="#top">Top</a></p>

## sync.proto



<a name="rellm-BlueskyAccount"></a>

### BlueskyAccount
A Bluesky (AT Protocol) account connected as a [`SyncDestination`](#rellm-SyncDestination) via an &#34;App Password&#34;
(generated at Settings &gt; App Passwords - not the account&#39;s main password), rather than an
OAuth popup.

Media limitation: only attached *images* on a synced Post/Occasion are posted (up to 4,
downloaded and re-uploaded as Bluesky blobs) - video is silently dropped entirely. Bluesky
video embeds need a separate, more complex upload-and-processing flow not yet built.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| handle | [string](#string) |  | The account&#39;s handle, e.g. &#34;jon.bsky.social&#34;. |
| did | [string](#string) |  | The account&#39;s DID (decentralized identifier), populated by the server when the connection is made. |
| app_password | [string](#string) | optional | Only used (and required) on [`CreateSyncDestination`](#grpc-api-CreateSyncDestination)/[`UpdateSyncDestination`](#grpc-api-UpdateSyncDestination): the user&#39;s own App Password. Never populated in responses. Sessions are created fresh per post rather than stored/refreshed, since App Passwords don&#39;t expire. |






<a name="rellm-DeleteSyncDestinationRequest"></a>

### DeleteSyncDestinationRequest
Request to delete a SyncDestination.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| destination | [SyncDestination](#rellm-SyncDestination) |  | The destination to be deleted. |
| delete_synced_posts | [bool](#bool) |  | Whether to also delete posts already made on the destination (e.g. the Facebook Page posts). |






<a name="rellm-DeleteSyncSourceRequest"></a>

### DeleteSyncSourceRequest
Request to delete a SyncSource.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| source | [SyncSource](#rellm-SyncSource) |  | The source to be deleted. |
| delete_synced_events | [bool](#bool) |  | Whether to delete synced events. |






<a name="rellm-FacebookPage"></a>

### FacebookPage
A Facebook Page connected as a [`SyncDestination`](#rellm-SyncDestination) - **never a personal profile**. Facebook
deprecated the `publish_actions` permission in 2018, which was the only way any third-party app
could ever post to a personal timeline; there&#39;s no Graph API call today, for any app, that can
post anything (feed post, photo, or otherwise) to a personal profile on a user&#39;s behalf. A Page
is the only kind of Facebook entity a self-hosted server like this can post to at all - this
isn&#39;t a Rellm design choice to work around, it&#39;s a hard platform restriction. (Unrelated to
this: Facebook *Events* specifically are also unreachable, even for Pages - see
`docs/facebook_and_x_twitter_federation.md`&#39;s &#34;It posts to the Page&#39;s feed, not a real Facebook
Event&#34; for that separate, independent 2018-era lockdown.)

Media limitation: a synced Post/Occasion&#39;s attached video and images are mutually
exclusive on Facebook - if both are present, the video is posted and any images are silently
dropped (Facebook Pages can&#39;t attach both to a single feed post).


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| page_id | [string](#string) |  | The Facebook Page&#39;s ID. |
| page_name | [string](#string) |  | The Facebook Page&#39;s name, populated by the server when the connection is made. |
| short_lived_user_access_token | [string](#string) | optional | Only used (and required) on [`CreateSyncDestination`](#grpc-api-CreateSyncDestination): a short-lived user access token from client-side Facebook Login, exchanged server-side for a long-lived Page access token. Never populated in responses. |






<a name="rellm-GetSyncDestinationsResponse"></a>

### GetSyncDestinationsResponse
Response to a request for the current user&#39;s [`SyncDestination`](#rellm-SyncDestination)s.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| destinations | [SyncDestination](#rellm-SyncDestination) | repeated | The current user&#39;s SyncDestinations. |






<a name="rellm-GetSyncSourcesResponse"></a>

### GetSyncSourcesResponse



| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| sources | [SyncSource](#rellm-SyncSource) | repeated |  |






<a name="rellm-InstagramAccount"></a>

### InstagramAccount
An Instagram Business/Creator account connected as a [`SyncDestination`](#rellm-SyncDestination) - **never a personal
Instagram account**. Unlike [`FacebookPage`](#rellm-FacebookPage)&#39;s restriction (a *deprecated* permission that used to let
apps post to a personal timeline), this one was never possible in the first place: Instagram&#39;s
Content Publishing API was built from the start only for professional (Business/Creator)
accounts, so a personal Instagram account simply has no API surface to post to at all,
regardless of what this server does. Posting to Instagram also requires the professional account
to be linked to a Facebook Page, so this reuses the same Facebook Login popup and app credentials
as [`FacebookPage`](#rellm-FacebookPage) - the server exchanges the token for the Page&#39;s access token, then looks up
that Page&#39;s linked Instagram Business account.

Media limitation: only the *first* attached image/video on a synced Post/Occasion is
posted - no carousel/multi-image support yet. A post with no media at all is rejected
(`instagram_requires_media`) - Instagram&#39;s Graph API has no text-only post type.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| instagram_business_account_id | [string](#string) |  | The Instagram Business/Creator account&#39;s ID, used for all Graph API posting calls. |
| username | [string](#string) |  | The Instagram account&#39;s @username, populated by the server when the connection is made. |
| page_id | [string](#string) |  | The linked Facebook Page&#39;s ID, kept for reference/reconnect. |
| short_lived_user_access_token | [string](#string) | optional | Only used (and required) on [`CreateSyncDestination`](#grpc-api-CreateSyncDestination): a short-lived user access token from client-side Facebook Login (same flow as [`FacebookPage`](#rellm-FacebookPage)), exchanged server-side for a long-lived Page access token, which is also used to post to the linked Instagram account. Never populated in responses. |






<a name="rellm-MastodonAccount"></a>

### MastodonAccount
A Mastodon account connected as a [`SyncDestination`](#rellm-SyncDestination) via a user-supplied Personal Access Token
(generated on the user&#39;s own instance, under Preferences &gt; Development), rather than an OAuth
popup - Mastodon instances are user-chosen arbitrary domains, so there&#39;s no single app to
register ahead of time the way Facebook/Instagram have one.

Media: up to 4 attached images/videos on a synced Post/Occasion are downloaded and
re-uploaded as real Mastodon media attachments (any mix of image/video types); a failed
individual upload is skipped rather than failing the whole post.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| instance_host | [string](#string) |  | The Mastodon instance&#39;s hostname, e.g. &#34;mastodon.social&#34;. |
| username | [string](#string) |  | The account&#39;s username on that instance, populated by the server when the connection is made. |
| access_token | [string](#string) | optional | Only used (and required) on [`CreateSyncDestination`](#grpc-api-CreateSyncDestination)/[`UpdateSyncDestination`](#grpc-api-UpdateSyncDestination): the user&#39;s own Personal Access Token for `instance_host`. Never populated in responses. |






<a name="rellm-SyncDestination"></a>

### SyncDestination
A user-owned destination to sync (cross-post) content out to. Mirrors [`SyncSource`](#rellm-SyncSource),
but for pushing content out rather than pulling content in. Originally Event-specific
(as `EventSyncDestination`), now shared by both [`Occasion`](#rellm-Occasion)s (see `events.proto`&#39;s
[`SyncOccasionRequest`](#rellm-SyncOccasionRequest)) and [`Post`](#rellm-Post)s (see `posts.proto`&#39;s [`SyncPostRequest`](#rellm-SyncPostRequest)).


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| id | [string](#string) |  | Unique ID for the destination. |
| owner | [Author](#rellm-Author) |  | The user information for the owner of this destination. |
| created_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) |  | The time the SyncDestination was created. |
| updated_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) | optional | The time the SyncDestination was last updated. |
| synced_occasion_count | [uint64](#uint64) | optional | The number of Occasions synced to this destination so far. Computed with a `COUNT` at request time (unlike [`SyncSource`](#rellm-SyncSource)&#39;s `event_count`/`occasion_count`, which are recomputed-and-stored on each sync) since destinations are pushed to on demand, not synced in bulk on an interval. |
| synced_post_count | [uint64](#uint64) | optional | The number of Posts synced to this destination so far. Computed the same way as `synced_occasion_count`, just against Posts instead of Occasions. |
| facebook_page | [FacebookPage](#rellm-FacebookPage) |  | A connected Facebook Page to post Occasions/Posts to. |
| instagram_account | [InstagramAccount](#rellm-InstagramAccount) |  | A connected Instagram Business/Creator account to post Occasions/Posts to. |
| mastodon_account | [MastodonAccount](#rellm-MastodonAccount) |  | A connected Mastodon account to post Occasions/Posts to. |
| bluesky_account | [BlueskyAccount](#rellm-BlueskyAccount) |  | A connected Bluesky account to post Occasions/Posts to. |
| x_twitter_account | [XTwitterAccount](#rellm-XTwitterAccount) |  | A connected X (Twitter) account to post Occasions/Posts to. |
| threads_account | [ThreadsAccount](#rellm-ThreadsAccount) |  | A connected Threads account to post Occasions/Posts to. |






<a name="rellm-SyncDestinationStatus"></a>

### SyncDestinationStatus
The status of a single piece of content&#39;s (an [`Occasion`](#rellm-Occasion) or [`Post`](#rellm-Post)) sync (cross-post) to
one [`SyncDestination`](#rellm-SyncDestination). Shared/generic so both `Occasion.sync_destinations` and
`Post.sync_destinations` can reuse it.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| sync_destination_id | [string](#string) |  | The SyncDestination this status is for. |
| destination_instance_id | [string](#string) | optional | The ID of the resulting post on the destination (e.g. a Facebook Post ID). |
| destination_url | [string](#string) | optional | A link to the resulting post on the destination, if available. |
| synced_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) | optional | The time this content was last successfully synced to the destination. |






<a name="rellm-SyncSource"></a>

### SyncSource
A user-owned source to sync events from.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| id | [string](#string) |  | Unique ID for the synchronization. |
| owner | [Author](#rellm-Author) |  | The user information for the owner of this sync source. |
| sync_interval_seconds | [uint64](#uint64) |  | How frequently the sync should happen in seconds. |
| created_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) |  | The time the SyncSource was created. |
| updated_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) | optional | The time the SyncSource was last updated. |
| last_synced_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) | optional | The time the SyncSource was last synced. |
| event_count | [uint64](#uint64) |  | The number of events total associated with this SyncSource. Recomputed on each sync. |
| occasion_count | [uint64](#uint64) |  | The number of occasions total associated with this SyncSource. Recomputed on each sync. |
| post_count | [uint64](#uint64) |  | The number of posts total associated with this SyncSource. Populated for an RSS/Atom source (recomputed on each sync, like `event_count`/`occasion_count` are for an ICS or StellarWP source); always 0 for an ICS/StellarWP source, which syncs Events/Occasions instead. |
| user_agent | [SyncSourceUserAgent](#rellm-SyncSourceUserAgent) | optional | The `User-Agent` this source&#39;s fetches send. Unset on create means `NO_USER_AGENT`; unset on update leaves the current value alone. Always set in responses. |
| ics_subscription_url | [string](#string) |  | The iCal subscription URL for the calendar sync. Creates/updates Events/Occasions. |
| stellarwp_ics_subscription_url | [string](#string) |  | The iCal export URL of a site running [The Events Calendar](https://theeventscalendar.com/) (a StellarWP WordPress plugin; the URL is the plugin&#39;s &#34;Export&#34; link, e.g. `https://example.com/?post_type=tribe_events&amp;ical=1&amp;eventDisplay=list`). Creates/updates Events/Occasions, like `ics_subscription_url`, but each sync follows the plugin&#39;s `paged=N` pagination to fetch as many pages as it can -- the plugin caps a single iCal response at its &#34;events per page&#34; setting (30 on many sites), so a plain `ics_subscription_url` only ever sees the next couple of weeks of events on a busy calendar. The plugin&#39;s list only shows *upcoming* events, so unlike `ics_subscription_url` an event dropping out of the feed doesn&#39;t mean it was removed: events that have already ended are kept, not pruned. |
| rss_subscription_url | [string](#string) |  | The RSS subscription URL for the feed sync. Creates/updates plain Posts. |
| atom_subscription_url | [string](#string) |  | The Atom subscription URL for the feed sync. Creates/updates plain Posts. |






<a name="rellm-ThreadsAccount"></a>

### ThreadsAccount
A connected Threads account - **a genuinely personal account works fine here**, unlike
[`FacebookPage`](#rellm-FacebookPage)/[`InstagramAccount`](#rellm-InstagramAccount): the Threads API (a separate product from Instagram&#39;s,
launched 2024) has no Page-linkage or Business/Creator-account requirement at all - Threads
OAuth directly authorizes whatever single Threads account the user logs in with, personal or
not. It&#39;s still a product added to this server&#39;s existing Meta App (see [`FacebookAuthConfig`](#rellm-FacebookAuthConfig))
rather than a separately-registered app, so no separate auth config is needed. Unlike
[`FacebookPage`](#rellm-FacebookPage)/[`InstagramAccount`](#rellm-InstagramAccount), connecting one is a `response_type=code` OAuth flow at
threads.net (not facebook.com) with no &#34;choose a Page&#34; step - the code is exchanged server-side
for a short-lived token, then a long-lived one (~60 day expiry, refreshable via
`grant_type=th_refresh_token` - not yet implemented; a connected destination will need
reconnecting after ~60 days until a refresh job exists).

Media limitation: only the *first* attached image/video on a synced Post/Occasion is
posted - no carousel/multi-image support yet. Unlike [`InstagramAccount`](#rellm-InstagramAccount), a text-only post
(no media at all) is valid.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| threads_user_id | [string](#string) |  | The account&#39;s Threads user ID, used for all posting calls. |
| username | [string](#string) |  | The account&#39;s @username, populated by the server when the connection is made. |
| authorization_code | [string](#string) | optional | Only used (and required) on [`CreateSyncDestination`](#grpc-api-CreateSyncDestination): the OAuth authorization code from the Threads login popup. Never populated in responses. |






<a name="rellm-XTwitterAccount"></a>

### XTwitterAccount
An X (Twitter) account connected as a [`SyncDestination`](#rellm-SyncDestination), via an OAuth 2.0 Authorization Code &#43;
PKCE flow at x.com. Requires this server to have a registered X Developer App configured (see
`FederationInfo.x_twitter_auth_config`) - every RPC touching an `XTwitterAccount` destination
fails with `x_twitter_app_not_configured` until an admin sets one, mirroring
[`FacebookAuthConfig`](#rellm-FacebookAuthConfig)/`facebook_app_not_configured`. Unlike Facebook/Instagram/Threads (which reuse one
Meta App), an admin registers this app once and every user on the server connects their own X
account through it - no per-user API keys needed.

Media limitation: up to 4 attached *images* on a synced Post/Occasion are downloaded and
re-uploaded via X&#39;s media upload endpoint. Video is not yet supported - X&#39;s video upload
requires a chunked upload-and-processing flow (mirroring Bluesky&#39;s own documented video gap)
not yet built; a video attachment is silently skipped.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| username | [string](#string) |  | The account&#39;s @username, populated by the server when the connection is made. |
| x_user_id | [string](#string) |  | The account&#39;s numeric X user ID, populated by the server when the connection is made. |
| authorization_code | [string](#string) | optional | Only used (and required) on [`CreateSyncDestination`](#grpc-api-CreateSyncDestination): the OAuth authorization code from the X login popup. Never populated in responses. |
| code_verifier | [string](#string) | optional | Only used (and required, alongside `authorization_code`) on [`CreateSyncDestination`](#grpc-api-CreateSyncDestination): the PKCE code verifier the popup generated before sending its paired `code_challenge` to X&#39;s authorize endpoint. X mandates PKCE (unlike Threads/Facebook&#39;s plain code exchange), so the server needs this to complete the token exchange. Never populated in responses. |





 


<a name="rellm-SyncSourceUserAgent"></a>

### SyncSourceUserAgent
The HTTP `User-Agent` a [`SyncSource`](#rellm-SyncSource) sends when fetching its feed. Some feeds
sit behind bot protection that only admits certain clients (e.g. raleighnc.gov&#39;s Cloudflare rules let
`curl/*` through and challenge everything else, including a request with no `User-Agent` at all).

| Name | Number | Description |
| ---- | ------ | ----------- |
| NO_USER_AGENT | 0 | Send no `User-Agent` header at all. What every source did before this setting existed. |
| RELLM | 1 | Identify as Rellm: `Rellm-SyncSource/1.0 (&#43;https://rellm.org)`. |
| CURL | 2 | Identify as `curl/8.7.1`. |


 

 

 



<a name="ai_providers-proto"></a>
<p align="right"><a href="#top">Top</a></p>

## ai_providers.proto



<a name="rellm-AIModel"></a>

### AIModel
One specific model a user may call right now, and how - via an [`AIProvider`](#rellm-AIProvider)
they own outright (`grant` unset), or via an [`AIProviderGrant`](#rellm-AIProviderGrant) someone else
granted them (`grant` set). Only ever defined relative to a user - see
[`User.ai_models`](#rellm-User)/[`GetAIProvidersResponse.ai_models`](#rellm-GetAIProvidersResponse).
One `AIModel` exists per (provider, model) pair: an owner gets one row per model their
provider supports (see the server&#39;s own model catalog per provider type); a grantee gets one row
per model their grant actually covers - expanded from `AIProviderGrant.model_names`, or
every model the provider supports if that list is empty.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| model_name | [string](#string) |  | The exact model name to use when calling the provider (e.g. `&#34;gemini-3.1-flash-image&#34;`). |
| capabilities | [AIModelCapability](#rellm-AIModelCapability) | repeated | What this model can actually do - from the server&#39;s own hardcoded catalog for `provider.provider`&#39;s variant (see [`AIModelCapability`](#rellm-AIModelCapability)), not anything reported by the provider&#39;s API itself. Feature gating keys off this rather than `model_name` directly, so e.g. [`GenerateMedia`](#grpc-api-GenerateMedia) (which needs `AI_MODEL_CAPABILITY_IMAGE_EDITING` whenever `GenerateMediaRequest.media_ids` is non-empty, or just `AI_MODEL_CAPABILITY_IMAGE_GENERATION` when it&#39;s empty) doesn&#39;t need its own hardcoded list of model names. |
| grant | [AIProviderGrant](#rellm-AIProviderGrant) | optional | The grant that allows this access, when the current user isn&#39;t `provider.owner` themselves. Unset when the current user owns `provider` outright (full, ungated access - no grant needed). |
| provider | [AIProvider](#rellm-AIProvider) |  | The provider this model belongs to. Its own `grants` list is only populated when the current user is `provider.owner` (or an Admin) - see [`GetAIProviders`](#grpc-api-GetAIProviders)&#39;s own doc; a mere grantee never sees who else has been granted access to a provider they don&#39;t own. |






<a name="rellm-AIProvider"></a>

### AIProvider
An AIProvider is a user-owned connection to an external AI model API (e.g. a Gemini API
key), which its owner can grant other users of this server metered, budgeted access to. Mirrors
[`SyncDestination`](#rellm-SyncDestination)/[`SyncSource`](#rellm-SyncSource) (also user-owned integrations
with an [`Author`](#rellm-Author) `owner` and a `oneof` naming which external system is configured), but where
those push/pull content, an AIProvider is metered *access* to a third-party LLM API - shared out to
other users via [`AIProviderGrant`](#rellm-AIProviderGrant)s rather than posted-to/subscribed-from.

Providers are managed via [`GetAIProviders`](#grpc-api-GetAIProviders),
[`CreateAIProvider`](#grpc-api-CreateAIProvider) (requires `CREATE_AI_PROVIDERS`, or Admin),
[`UpdateAIProvider`](#grpc-api-UpdateAIProvider) (owner, or Admin for any user&#39;s), and
[`DeleteAIProvider`](#grpc-api-DeleteAIProvider) (owner, or Admin) - the same self-or-Admin shape as
[`SyncDestination`](#rellm-SyncDestination)&#39;s RPCs. Access to a provider is granted/revoked to other users via
[`GrantAIProvider`](#grpc-api-GrantAIProvider)/[`RevokeAIProvider`](#grpc-api-RevokeAIProvider) which,
unlike every other RPC pair here, are **owner-only with no Admin override**: an Admin can manage the provider
record itself (rename it, rotate its key, delete it), but handing out access to *someone else&#39;s* API budget is a
call only its owner should be able to make.

[`GeminiCredentials`](#rellm-GeminiCredentials)/[`OpenAICredentials`](#rellm-OpenAICredentials)/
[`DigitalOceanCredentials`](#rellm-DigitalOceanCredentials) all have a working connection flow (Gemini&#39;s
Interactions API, OpenAI&#39;s Images API, DigitalOcean&#39;s Serverless Inference API - the last of which is also
OpenAI-Images-API-shaped, just a different base URL/key and generation-only, no editing endpoint);
[`AnthropicCredentials`](#rellm-AnthropicCredentials) is defined for forward compatibility but is not yet
accepted by [`CreateAIProvider`](#grpc-api-CreateAIProvider) (Anthropic doesn&#39;t offer image generation).


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| id | [string](#string) |  | Unique ID for the AIProvider. |
| owner | [Author](#rellm-Author) |  | The user information for the owner of this AIProvider - the only user (besides Admins) who may rename it or change its credentials/provider, and the *only* user (not even Admins) who may grant/revoke other users&#39; access to it. |
| name | [string](#string) |  | A display name for the provider, chosen by its owner (e.g. &#34;My Gemini Key&#34;, &#34;Team OpenAI Account&#34;). Purely cosmetic - has no effect on behavior. |
| gemini_credentials | [GeminiCredentials](#rellm-GeminiCredentials) |  | A [Google Gemini API](https://ai.google.dev/gemini-api) connection, used for image generation/editing (e.g. generating Event posters) via its [Interactions API](https://ai.google.dev/gemini-api/docs/image-generation). |
| openai_credentials | [OpenAICredentials](#rellm-OpenAICredentials) |  | An [OpenAI API](https://platform.openai.com/docs/api-reference) connection, used for image generation/editing via its [Images API](https://platform.openai.com/docs/guides/image-generation) (GPT Image models). |
| anthropic_credentials | [AnthropicCredentials](#rellm-AnthropicCredentials) |  | An [Anthropic API](https://docs.anthropic.com) connection. *Not yet creatable* - Anthropic doesn&#39;t offer an image generation API. |
| digitalocean_credentials | [DigitalOceanCredentials](#rellm-DigitalOceanCredentials) |  | A [DigitalOcean Gradient AI Platform](https://docs.digitalocean.com/products/gradient-ai-platform/) / Serverless Inference connection, used for image generation (no editing - DigitalOcean&#39;s [Serverless Inference API](https://docs.digitalocean.com/products/gradient-ai-platform/reference/api/serverless-inference/) has no `/v1/images/edits`-equivalent endpoint) via its OpenAI-Images-API-shaped `/v1/images/generations` endpoint (GPT Image and Stable Diffusion models, re-hosted under DigitalOcean&#39;s own billing). |
| grants | [AIProviderGrant](#rellm-AIProviderGrant) | repeated | Other users this provider&#39;s owner has granted metered access to, via [`GrantAIProvider`](#grpc-api-GrantAIProvider). Only ever populated for the owner (or an Admin) -- see [`GetAIProviders`](#grpc-api-GetAIProviders). |
| created_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) |  | The time the provider was created. |
| updated_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) | optional | The time the provider was last updated (renamed, or had its provider/credentials changed). |






<a name="rellm-AIProviderGrant"></a>

### AIProviderGrant
A grant of metered access to someone else&#39;s [`AIProvider`](#rellm-AIProvider), created/reset via
[`GrantAIProvider`](#grpc-api-GrantAIProvider) and removed via
[`RevokeAIProvider`](#grpc-api-RevokeAIProvider). Upserted on the unique
`(ai_provider_id, ai_model_grantee)` pair - calling [`GrantAIProvider`](#grpc-api-GrantAIProvider)
again for a user who already has a grant *resets* `tokens_remaining` to the newly-requested amount, it does not
add to it.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| ai_provider_id | [string](#string) |  | The ID of the [`AIProvider`](#rellm-AIProvider) this grant is for. |
| ai_model_grantee | [Author](#rellm-Author) |  | The user this access was granted to. |
| model_names | [string](#string) | repeated | The model name (that will be used to call the provider) that the grantee is allowed to use by this grant. If blank, allows access to any models the provider supports. If non-blank, the grantee is only allowed to use the model(s) specified here. Allows granters to set per-model (or per-model-group) token budgets, e.g. &#34;gpt-4&#34; vs &#34;gpt-3.5-turbo&#34;. |
| tokens_remaining | [uint64](#uint64) |  | The number of tokens the grantee may still spend against this provider. Set (and reset) by the owner via [`GrantAIProvider`](#grpc-api-GrantAIProvider). Once this reaches 0, [`GenerateMedia`](#grpc-api-GenerateMedia) stops working for the grantee entirely, until the owner grants more via [`GrantAIProvider`](#grpc-api-GrantAIProvider) again. |
| overage | [uint64](#uint64) |  | How far a single [`GenerateMedia`](#grpc-api-GenerateMedia) call&#39;s actual token usage overshot `tokens_remaining` the moment it hit 0 - effectively a &#34;negative `tokens_remaining`&#34; (which, being `uint64`, can&#39;t represent a negative value directly), recorded here instead as a positive debt for the owner&#39;s own visibility. E.g. a grantee with 30 tokens left whose next call actually costs 45 ends up with `tokens_remaining = 0` and `overage = 15`. Always 0 immediately after a fresh [`GrantAIProvider`](#grpc-api-GrantAIProvider) call (any prior debt is cleared, not carried forward) - see that RPC&#39;s own doc. |
| created_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) |  | The time the grant was first created. |
| updated_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) | optional | The time the grant was last updated (i.e. last reset by another [`GrantAIProvider`](#grpc-api-GrantAIProvider) call). |






<a name="rellm-AnthropicCredentials"></a>

### AnthropicCredentials
Credentials for an [Anthropic API](https://docs.anthropic.com) connection. *Not yet creatable* - defined for
forward compatibility only.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| anthropic_api_key | [string](#string) | optional | The Anthropic API key. Never populated in responses (see [`GeminiCredentials.gemini_api_key`](#rellm-GeminiCredentials)). |






<a name="rellm-DeleteAIProviderRequest"></a>

### DeleteAIProviderRequest
Request to delete an AIProvider. Also deletes any of its [`AIProviderGrant`](#rellm-AIProviderGrant)s.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| provider | [AIProvider](#rellm-AIProvider) |  | The provider to be deleted. |






<a name="rellm-DigitalOceanCredentials"></a>

### DigitalOceanCredentials
Credentials for a [DigitalOcean Gradient AI Platform](https://docs.digitalocean.com/products/gradient-ai-platform/) /
Serverless Inference connection, accepted by
[`CreateAIProvider`](#grpc-api-CreateAIProvider)/[`UpdateAIProvider`](#grpc-api-UpdateAIProvider).
Used for image *generation only* (no editing - see `AIProvider.provider`&#39;s own doc on this variant) via its
[Serverless Inference API](https://docs.digitalocean.com/products/gradient-ai-platform/reference/api/serverless-inference/)
`/v1/images/generations` endpoint, OpenAI-Images-API-shaped and re-hosting GPT Image and Stable Diffusion models --
see [`GenerateMedia`](#grpc-api-GenerateMedia).


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| digitalocean_api_key | [string](#string) | optional | The DigitalOcean Serverless Inference API token. Required (and only used) on [`CreateAIProvider`](#grpc-api-CreateAIProvider)/[`UpdateAIProvider`](#grpc-api-UpdateAIProvider) -- never populated in responses (see [`GeminiCredentials.gemini_api_key`](#rellm-GeminiCredentials)). |






<a name="rellm-GeminiCredentials"></a>

### GeminiCredentials
Credentials for a [Google Gemini API](https://ai.google.dev/gemini-api) connection - the only
[`AIProvider.provider`](#rellm-AIProvider) variant currently accepted by
[`CreateAIProvider`](#grpc-api-CreateAIProvider)/[`UpdateAIProvider`](#grpc-api-UpdateAIProvider).
Used for image generation/editing via Gemini&#39;s [Interactions API](https://ai.google.dev/gemini-api/docs/image-generation),
e.g. to generate/edit Event posters from an Event&#39;s own content - see [`GenerateMedia`](#grpc-api-GenerateMedia).


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| gemini_api_key | [string](#string) | optional | The Gemini API key. Required (and only used) on [`CreateAIProvider`](#grpc-api-CreateAIProvider)/[`UpdateAIProvider`](#grpc-api-UpdateAIProvider) -- **never populated in responses**, the same write-only convention as e.g. [`MastodonAccount.access_token`](#rellm-MastodonAccount) in `sync.proto`. |






<a name="rellm-GenerateMediaRequest"></a>

### GenerateMediaRequest
Request to generate (or edit) an image via one of the current user&#39;s
[`AIModel`](#rellm-AIModel)s - see [`GenerateMedia`](#grpc-api-GenerateMedia). The resulting
image is stored as a new [`Media`](#rellm-Media) (`generated = true`) owned by the current user, and - if
`target` is set - prepended as the *first* item in that Post&#39;s (or Event&#39;s own Post&#39;s) `media` list.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| model | [AIModel](#rellm-AIModel) |  | Which of the current user&#39;s `AIModel`s to generate with - `model.model_name` selects the actual model, `model.provider.id` identifies whose `AIProvider` (the current user&#39;s own, or one they&#39;ve been granted access to) to call it through. Only `model_name`/`provider.id` are read server-side - any other field sent here (e.g. a spoofed `grant`) is ignored in favor of the caller&#39;s real access, re-derived from `provider.id` and the current user. |
| user_prompt | [string](#string) |  | The user-editable prompt describing what to generate, e.g. &#34;Please generate a square headline poster for the following event.&#34; Combined server-side with `target`&#39;s own formatted content (title/description/date-time range/location - the same formatting [`SyncDestination`](#rellm-SyncDestination)s use) before being sent to the model, so the user never has to paste that context in by hand. |
| media_ids | [string](#string) | repeated | Existing [`Media`](#rellm-Media) to pass to the model alongside `user_prompt`, for image editing/ reference-based generation (e.g. a target Post/Event&#39;s own current photos), in the order given here. Leave empty for plain text-to-image generation instead - `model` must have the matching capability either way (`AI_MODEL_CAPABILITY_IMAGE_EDITING` here, `AI_MODEL_CAPABILITY_IMAGE_GENERATION` if empty - see [`AIModelCapability`](#rellm-AIModelCapability)&#39;s own doc). Every id must be owned by the current user (or the current user must be an Admin). |
| post_id | [string](#string) |  | Attach to (and use the content of) this Post. Caller must be its author, or an Admin. |
| occasion_id | [string](#string) |  | Attach to (and use the content of) this Occasion&#39;s parent Event&#39;s own Post - named by Occasion, not Event, since that&#39;s what a viewer is actually looking at (and what gives the generated prompt its date/time/location context, the same way [`SyncOccasion`](#grpc-api-SyncOccasion) does). Caller must be the Event&#39;s own Post&#39;s author, or hold `MODERATE_POSTS`/`MODERATE_EVENTS`, or be an Admin. |






<a name="rellm-GetAIProvidersResponse"></a>

### GetAIProvidersResponse
Response to a request for a user&#39;s [`AIProvider`](#rellm-AIProvider)s.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| providers | [AIProvider](#rellm-AIProvider) | repeated | The requested user&#39;s own AIProviders (those they own) - exactly the distinct `provider`s in `ai_models` whose `owner` is the requested user, each with its own `grants` populated (who else can use it). A convenience duplicate of data already in `ai_models`, so callers managing a user&#39;s own providers (rename/rekey/delete/grant/ revoke) don&#39;t have to de-duplicate that list themselves. |
| ai_models | [AIModel](#rellm-AIModel) | repeated | Every model the requested user may currently call - their own providers&#39; models, plus any models granted to them on other users&#39; providers. See [`AIModel`](#rellm-AIModel)&#39;s own doc. |






<a name="rellm-GrantAIProviderRequest"></a>

### GrantAIProviderRequest
Request to grant (or reset) another user&#39;s metered access to one of the current user&#39;s
[`AIProvider`](#rellm-AIProvider)s. *Authenticated, owner-only - no Admin override.*


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| user_id | [string](#string) |  | The user to grant access to. |
| ai_provider_id | [string](#string) |  | The AIProvider to grant access to. Must be owned by the caller. |
| tokens | [uint64](#uint64) |  | The number of tokens the grantee may spend. Calling this RPC again for the same (`ai_provider_id`, `user_id`) pair *replaces*, rather than adds to, this value. |
| model_names | [string](#string) | repeated | The models the grantee is allowed to use, mirroring [`AIProviderGrant.model_names`](#rellm-AIProviderGrant) - if empty, allows access to any model the provider supports. Also replaced (not merged) on a repeat call, same as `tokens`. |






<a name="rellm-OpenAICredentials"></a>

### OpenAICredentials
Credentials for an [OpenAI API](https://platform.openai.com/docs/api-reference) connection, accepted by
[`CreateAIProvider`](#grpc-api-CreateAIProvider)/[`UpdateAIProvider`](#grpc-api-UpdateAIProvider).
Used for image generation/editing via OpenAI&#39;s [Images API](https://platform.openai.com/docs/guides/image-generation)
(the GPT Image model family) - same use case as [`GeminiCredentials`](#rellm-GeminiCredentials), see
[`GenerateMedia`](#grpc-api-GenerateMedia).


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| openai_api_key | [string](#string) | optional | The OpenAI API key. Required (and only used) on [`CreateAIProvider`](#grpc-api-CreateAIProvider)/[`UpdateAIProvider`](#grpc-api-UpdateAIProvider) -- never populated in responses (see [`GeminiCredentials.gemini_api_key`](#rellm-GeminiCredentials)). |






<a name="rellm-RevokeAIProviderRequest"></a>

### RevokeAIProviderRequest
Request to revoke another user&#39;s access to one of the current user&#39;s
[`AIProvider`](#rellm-AIProvider)s, the reverse of
[`GrantAIProvider`](#grpc-api-GrantAIProvider). *Authenticated, owner-only - no Admin override.*


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| user_id | [string](#string) |  | The user whose access should be revoked. |
| ai_provider_id | [string](#string) |  | The AIProvider to revoke access to. Must be owned by the caller. |





 


<a name="rellm-AIModelCapability"></a>

### AIModelCapability
What an [`AIModel`](#rellm-AIModel) can actually do - drives feature gating
(e.g. [`GenerateMedia`](#grpc-api-GenerateMedia)&#39;s &#34;Generate Media…&#34; buttons/panel only offer
models carrying `AI_MODEL_CAPABILITY_IMAGE_EDITING`/`AI_MODEL_CAPABILITY_IMAGE_GENERATION`)
without the gated feature needing its own hardcoded list of model names to check against. A
model may carry more than one - e.g. an image-editing model can also usually do plain
text-to-image generation.

| Name | Number | Description |
| ---- | ------ | ----------- |
| AI_MODEL_CAPABILITY_UNKNOWN | 0 | The model&#39;s capabilities are unknown (e.g. the server doesn&#39;t know what this provider supports). |
| AI_MODEL_CAPABILITY_TEXT_GENERATION | 1 | The model can generate new text from a prompt. |
| AI_MODEL_CAPABILITY_IMAGE_GENERATION | 2 | The model can generate a new image from a text prompt alone - what [`GenerateMedia`](#grpc-api-GenerateMedia) requires when `GenerateMediaRequest.media_ids` is empty (no reference images to edit with). |
| AI_MODEL_CAPABILITY_IMAGE_EDITING | 3 | The model can edit an existing image, given a text prompt and one or more reference images -- what [`GenerateMedia`](#grpc-api-GenerateMedia) requires instead, whenever `GenerateMediaRequest.media_ids` is non-empty. Not every model with `AI_MODEL_CAPABILITY_IMAGE_GENERATION` also has this - some (e.g. the cheaper/faster `gemini-3.1-flash-lite-image` tier) only support plain generation. |


 

 

 



<a name="market-proto"></a>
<p align="right"><a href="#top">Top</a></p>

## market.proto



<a name="rellm-AIGrantPurchaseDetails"></a>

### AIGrantPurchaseDetails
`MarketPurchase.details`&#39; `PURCHASE_TYPE_AI_GRANTS` variant -- copied verbatim from the
originating `MarketProduct.details` at the moment this purchase was fulfilled. Field-for-field
identical to `AIGrantSubscriptionDetails` -- see `MediaStoragePurchaseDetails`&#39;s own doc for why
it&#39;s still a separate message.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| ai_provider_id | [string](#string) |  | Which `AIProvider` this grant is against. |
| model_names | [string](#string) | repeated | Which of that provider&#39;s models the grant covers. |
| tokens | [uint64](#uint64) |  | The buyer&#39;s new total token balance for `ai_provider_id`/`model_names`, replacing (not adding to) whatever balance remained -- see `logic::market::market_fulfillment::fulfill_purchase`&#39;s `AiGrants` arm. |






<a name="rellm-AIGrantSubscriptionDetails"></a>

### AIGrantSubscriptionDetails
`MarketProduct.details`/`MarketSubscription.details`&#39; `PURCHASE_TYPE_AI_GRANTS` variant -- what
an AI token product actually grants. Field-for-field identical to `AIGrantPurchaseDetails` --
see that message&#39;s own doc for why it&#39;s still a distinct type.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| ai_provider_id | [string](#string) |  | Which `AIProvider` this grant is against. |
| model_names | [string](#string) | repeated | Which of that provider&#39;s models the grant covers. |
| tokens | [uint64](#uint64) |  | How many tokens this product/subscription grants the buyer each time it&#39;s (re-)fulfilled, replacing (not adding to) whatever balance remained -- see `logic::market::market_fulfillment::fulfill_purchase`&#39;s `AiGrants` arm. |
| fulfillment_status | [FulfillmentStatus](#rellm-FulfillmentStatus) |  | The fulfillment chat for this subscription -- *every* `PurchaseType` has one, not just `PURCHASE_TYPE_RELLM_HOSTING` (see `RellmHostingSubscriptionDetails.fulfillment_status`/`fulfillment_notes`/ `notes_last_read`, whose semantics these three fields share exactly: append-only notes via `UpdateMarketSubscription`, the buyer&#39;s read marker via `MarkFulfillmentNotesRead`, `fulfillment_status` always the last note&#39;s status). Only meaningful on a `MarketSubscription`&#39;s own `details`: on a `MarketProduct.details` they&#39;re always empty/unset. Unlike Rellm hosting, nothing about these types *needs* an admin: the system fulfills them automatically, so `fulfillment_status` is always `FULFILLMENT_STATUS_FULFILLED` (derived on read, and `UpdateMarketSubscription` rejects a note that changes it) -- the chat is just a way for a host admin and the buyer to talk about the subscription. |
| fulfillment_notes | [FulfillmentNote](#rellm-FulfillmentNote) | repeated |  |
| notes_last_read | [google.protobuf.Timestamp](#google-protobuf-Timestamp) | optional |  |






<a name="rellm-AppStoreApp"></a>

### AppStoreApp
An app of the App Store Connect team the API key belongs to.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| app_id | [string](#string) |  | Apple&#39;s numeric ID of the app (part of its App Store Connect addresses). |
| name | [string](#string) |  |  |
| bundle_id | [string](#string) |  |  |
| notification_url | [string](#string) |  | Where the app&#39;s App Store Server Notifications go now (blank = nowhere). |
| sandbox_notification_url | [string](#string) |  |  |






<a name="rellm-AppleProductStatus"></a>

### AppleProductStatus
How a product stands in App Store Connect right now.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| market_product_id | [string](#string) |  |  |
| apple_product_id | [string](#string) |  | The App Store product that was looked up. |
| state | [string](#string) |  | Apple&#39;s own name for where the product is on its way through App Review: `MISSING_METADATA`, `READY_TO_SUBMIT`, `WAITING_FOR_REVIEW`, `IN_REVIEW`, `DEVELOPER_ACTION_NEEDED`, `PENDING_BINARY_APPROVAL`, `APPROVED`, `DEVELOPER_REMOVED_FROM_SALE`, `REMOVED_FROM_SALE`, `REJECTED`, or one Apple has added since. Blank when App Store Connect has no product of this kind (subscription or one-time) with this ID. |
| has_review_screenshot | [bool](#bool) | optional | Whether the screenshot App Review wants is there. Only looked up, and set, while the state is `MISSING_METADATA`. |
| price | [int64](#int64) | optional | What new buyers in the US pay today, in US cents. Unset when no US price has begun. |
| next_price | [int64](#int64) | optional | The next US price that is scheduled, in US cents, and the day it begins (`YYYY-MM-DD`). Both unset when none is. |
| next_price_starts | [string](#string) | optional |  |






<a name="rellm-ApplePurchase"></a>

### ApplePurchase
What a native app needs to buy a product from the App Store, returned in place of a checkout page.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| apple_product_id | [string](#string) |  | The StoreKit product identifier to purchase (`MarketProduct.apple_product_id`). |
| app_account_token | [string](#string) |  | A fresh, single-use UUID naming this purchase attempt on the server -- the app passes it to StoreKit as the purchase&#39;s `appAccountToken`, which Apple then repeats in every transaction of the purchase (renewals included). It is what ties the transaction to the buyer, the product and (for hosting) the details they entered: a signed transaction without one the server issued to the redeeming account is refused. |






<a name="rellm-CreateAppleProductRequest"></a>

### CreateAppleProductRequest
Admin only. Creates a product&#39;s in-app purchase in App Store Connect. See `CreateAppleProduct`.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| market_product_id | [string](#string) |  |  |






<a name="rellm-CreateAppleProductResponse"></a>

### CreateAppleProductResponse



| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| market_product | [MarketProduct](#rellm-MarketProduct) |  | The product, now with its `apple_product_id`. |
| app_id | [string](#string) |  | Apple&#39;s numeric ID of the app it was created in. |
| already_existed | [bool](#bool) |  | App Store Connect already had a product with this ID: only what it was missing was added. |
| price | [int64](#int64) |  | The US price set, in US cents (the lowest App Store price point at or above `apple_amount`). 0 when the product already had one, which is left alone (`SyncApplePrice` changes it). |
| requested_price | [int64](#int64) |  | What the product&#39;s `apple_amount` asked for, in US cents. |
| is_subscription | [bool](#bool) |  | An auto-renewable subscription (true) or a one-time, non-consumable in-app purchase. |






<a name="rellm-FulfillmentNote"></a>

### FulfillmentNote
One entry in a MarketSubscription&#39;s `fulfillment_notes` -- see that field&#39;s own doc. Immutable
once appended: `UpdateMarketSubscription` only ever accepts a `fulfillment_notes` list whose
existing entries are byte-for-byte identical to what&#39;s already stored (see that RPC&#39;s own doc).


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| user_id | [string](#string) |  | Whoever wrote this note -- either the fulfilling admin or the buyer themselves, depending on which side of the conversation this entry is. Must match the id of whoever&#39;s actually making the `UpdateMarketSubscription` request that appends this entry (server-validated -- see that RPC&#39;s own doc); a client can&#39;t author a note on someone else&#39;s behalf. |
| note | [string](#string) |  | The note&#39;s own text -- required (rejected with `fulfillment_note_text_required`) unless this entry also changes `fulfillment_status` from whatever the previous entry (or, for the very first note, the implicit `FULFILLMENT_STATUS_AWAITING_HOST_ADMIN` default) left it at, in which case an admin can record a bare status change with no accompanying text (e.g. the automatic &#34;admin opened this order&#34; transition to `FULFILLMENT_STATUS_IN_PROGRESS` -- see that enum value&#39;s own doc). |
| fulfillment_status | [FulfillmentStatus](#rellm-FulfillmentStatus) |  | What `RellmHostingSubscriptionDetails.fulfillment_status` became as of this note -- unchanged from the previous entry for a plain note, or the new value for an actual status transition (see `note`&#39;s own doc on when text is/isn&#39;t required for each case). This is what makes `fulfillment_notes` a genuine &#34;fulfillment state history,&#34; not just a chat log alongside a separately-tracked current status. |
| created_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) |  | When this note was added. Server-stamped -- `UpdateMarketSubscription` always ignores whatever timestamp the client sends for a newly-appended entry. |






<a name="rellm-GetAppleProductStatusesRequest"></a>

### GetAppleProductStatusesRequest
Admin only. Asks App Store Connect how this server&#39;s products stand there. See `GetAppleProductStatuses`.






<a name="rellm-GetAppleProductStatusesResponse"></a>

### GetAppleProductStatusesResponse



| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| statuses | [AppleProductStatus](#rellm-AppleProductStatus) | repeated | One for every product that has an `apple_product_id`, delisted ones included. |






<a name="rellm-GetMarketProductsRequest"></a>

### GetMarketProductsRequest
Request to get products available for purchase on a Rellm server. *Unauthenticated* --
`GetMarketProducts` never requires a signed-in caller (see that RPC&#39;s own doc), so anyone can
browse a server&#39;s Market without an account, including from another federated server (see
`rellm.proto`&#39;s &#34;Federated Markets&#34; doc). For now, there are few enough products per server that
this has no filtering/paging parameters.






<a name="rellm-GetMarketProductsResponse"></a>

### GetMarketProductsResponse



| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| market_products | [MarketProduct](#rellm-MarketProduct) | repeated | Every non-delisted `MarketProduct`, plus delisted ones too if the caller is a signed-in admin on this server (so admins can still find/relist/edit a delisted product from the same `/market` page everyone else sees). |






<a name="rellm-GetMarketSubscriptionsRequest"></a>

### GetMarketSubscriptionsRequest
Request to get MarketSubscriptions -- self-scoped to the current user&#39;s own
(`GET_MARKET_SUBSCRIPTIONS_REQUEST_FOR_PURCHASE`, the default -- there&#39;s no way to fetch another
user&#39;s own subscriptions this way, even as an admin), or -- for an admin only --
`GET_MARKET_SUBSCRIPTIONS_REQUEST_FOR_FULFILLMENT_ADMIN`, every `PURCHASE_TYPE_RELLM_HOSTING`
subscription across every buyer, for the `/market/fulfillment` admin page.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| request_type | [GetMarketSubscriptionsRequestType](#rellm-GetMarketSubscriptionsRequestType) |  | Which of the two views below to return. Defaults to `GET_MARKET_SUBSCRIPTIONS_REQUEST_FOR_PURCHASE` (proto3&#39;s implicit `0` default), so existing callers that predate this field keep getting their own subscriptions, not the admin view. |






<a name="rellm-GetMarketSubscriptionsResponse"></a>

### GetMarketSubscriptionsResponse



| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| market_subscriptions | [MarketSubscription](#rellm-MarketSubscription) | repeated | For `GET_MARKET_SUBSCRIPTIONS_REQUEST_FOR_PURCHASE`: the caller&#39;s own subscriptions, newest first. For `GET_MARKET_SUBSCRIPTIONS_REQUEST_FOR_FULFILLMENT_ADMIN`: every `PURCHASE_TYPE_RELLM_HOSTING` subscription across every buyer (and for `GET_MARKET_SUBSCRIPTIONS_REQUEST_FOR_ALL_ADMIN`, every subscription of every type), oldest first (so the oldest unfulfilled order surfaces at the top of `/market/fulfillment`). |






<a name="rellm-MakeMarketPurchaseRequest"></a>

### MakeMarketPurchaseRequest
Authenticated*. Buys `market_product_id` for the current user, starting (or continuing) a
Stripe Checkout flow -- see `MakeMarketPurchaseResponse.checkout_url`. No `MarketPurchase`/
`MarketSubscription` is created by this call itself; that only happens once Stripe confirms
payment via webhook, so an abandoned checkout never leaves a half-created purchase behind.
Rejected outright (`market_disabled`) if `market_settings.enabled` is false -- checked first,
ahead of every product-specific precondition (delisted/sold-out/Stripe-not-configured/etc.),
since an admin who&#39;s closed Market entirely shouldn&#39;t have that bypassable by simply knowing a
still-valid product id.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| market_product_id | [string](#string) |  |  |
| rellm_hosting_details | [RellmHostingPurchaseDetails](#rellm-RellmHostingPurchaseDetails) | optional | Only meaningful (and required) for a `PURCHASE_TYPE_RELLM_HOSTING` product -- the buyer&#39;s desired domain/contact info/notes, carried through to Stripe as Checkout Session metadata and copied onto the resulting `MarketPurchase`/`MarketSubscription` once payment completes. |
| payment_provider | [PaymentProvider](#rellm-PaymentProvider) |  | Who the buyer pays: Stripe (the default; the response carries a `checkout_url`) or the App Store (the response carries an `apple_purchase` to hand to StoreKit, and the purchase is only recorded once the signed transaction is sent back with `RedeemAppleTransaction`). Every precondition (Market open, product listed and not sold out, hosting details, a free subdomain label) is checked first either way. |






<a name="rellm-MakeMarketPurchaseResponse"></a>

### MakeMarketPurchaseResponse
A pending Stripe Checkout Session, ready to redirect the buyer&#39;s browser to.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| checkout_url | [string](#string) |  | Redirect the buyer&#39;s browser here (a Stripe-hosted Checkout page) to complete payment. Expires after Stripe&#39;s own Checkout Session timeout if never completed -- since no `MarketPurchase` row is created until the webhook fires (see this message&#39;s own request&#39;s doc), an abandoned/expired checkout leaves no trace at all. |
| resumed_subscription | [MarketSubscription](#rellm-MarketSubscription) | optional | Set *instead of* a checkout (and `checkout_url` is then empty) when the buyer already has a `SUBSCRIPTION_ACTIVE_BUT_CANCELED` subscription to this same product: they&#39;ve already paid for the rest of the period, so buying again just resumes it -- `canceled_at` is cleared, the slot it freed is claimed again (`MarketProduct.sold_count`), and nothing is charged. The returned subscription is the resumed one, now `SUBSCRIPTION_ACTIVE`. Clients must check this before redirecting to `checkout_url`. |
| apple_purchase | [ApplePurchase](#rellm-ApplePurchase) | optional | Set (and `checkout_url` empty) for a `PAYMENT_PROVIDER_APPLE` purchase that needs StoreKit. |






<a name="rellm-MarkFulfillmentNotesReadRequest"></a>

### MarkFulfillmentNotesReadRequest
Request to mark a subscription&#39;s fulfillment notes read -- see
`RellmHostingSubscriptionDetails.notes_last_read`.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| market_subscription_id | [string](#string) |  | The `MarketSubscription.id`. Only its buyer may mark it read -- unless `as_host_admin` is set. |
| as_host_admin | [bool](#bool) |  | Mark the notes read as a host admin instead of as the buyer: moves the calling Admin&#39;s own marker (`MarketSubscription.admin_notes_last_read`), which any Admin may do on any subscription. Requires `ADMIN`. Separate from the buyer&#39;s marker even when the Admin bought the subscription themself (they have the chat from both sides). |






<a name="rellm-MarketPayment"></a>

### MarketPayment
A single successful charge against a `MarketPurchase` -- one row per completed Stripe
`PaymentIntent` (the initial purchase&#39;s, or a later renewal&#39;s). Backed by the same
`market_payments` table as `MarketRefund` (a positive `amount` row marshals to a `MarketPayment`,
a negative one to a `MarketRefund` -- see that message&#39;s own doc), so a `MarketPayment` is never
itself edited or deleted once created; a refund is always its own separate row/message.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| amount | [uint32](#uint32) |  | The amount actually charged, in the same unit `MarketProduct.amount` uses (smallest unit of `currency`, except for a zero-decimal currency like JPY). |
| currency | [uint32](#uint32) |  | The ISO 4217 numeric currency code `amount` is denominated in -- copied from the purchase&#39;s own product at charge time. |
| market_purchase_id | [string](#string) |  |  |
| method | [MarketPaymentMethod](#rellm-MarketPaymentMethod) | optional | The card actually charged, if known/resolvable at the time this MarketPayment was recorded. |
| created_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) |  | When this charge succeeded. |






<a name="rellm-MarketPaymentMethod"></a>

### MarketPaymentMethod
Card details for a MarketPayment, resolved from Stripe at charge time (Stripe&#39;s own
`PaymentMethod.card` object). Unset entirely if the payment wasn&#39;t card-based or details
couldn&#39;t be resolved. Never carries anything more sensitive than what Stripe itself considers
safe to display (brand/last4/expiry) -- never a full card number.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| card_brand | [string](#string) |  | E.g. &#34;visa&#34;, &#34;mastercard&#34;, &#34;amex&#34;. |
| card_last4 | [string](#string) |  | Last 4 digits of the card number. |
| card_exp_month | [uint32](#uint32) |  | 1-12. |
| card_exp_year | [uint32](#uint32) |  | 4-digit year. |
| via_app_store | [bool](#bool) |  | Set instead of the card fields when the payment was made through the App Store (Apple shows the buyer their own payment method; the server never learns it). |






<a name="rellm-MarketProduct"></a>

### MarketProduct
An actual subscribable product listed on, say, https://rellm.org/market -- what an admin creates
via `CreateMarketProduct`/edits via `UpdateMarketProduct`, and what a buyer actually purchases via
`MakeMarketPurchase`. `market_settings.enabled` (see `server_configuration.proto`) gates whether a
server&#39;s Market is browsable/purchasable at all, independent of any individual product&#39;s own
`delisted_at`. Listed/delisted by clients by setting `delisted_at` (though the actual date
supplied by the client is ignored -- see that field&#39;s own doc).


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| id | [string](#string) |  |  |
| type | [PurchaseType](#rellm-PurchaseType) |  | What this product grants once purchased -- see `PurchaseType`&#39;s own doc for what each value does. Never changeable after product creation (`UpdateMarketProduct` silently ignores any change to this field) -- changing what a product *is* after people have already bought it would silently change existing buyers&#39; entitlements out from under them; a product whose type needs to change is delisted and replaced with a new one instead. |
| period | [PurchasePeriod](#rellm-PurchasePeriod) |  | How often this product bills, if at all -- see `PurchasePeriod`&#39;s own doc. Never changeable after product creation, same reasoning as `type` above. |
| amount | [uint32](#uint32) |  | The price, in the smallest unit of `currency` (e.g. cents for USD) -- except for a zero-decimal currency like JPY, where this is already the whole unit (see `logic::stripe_payments::is_zero_decimal_currency`). |
| currency | [uint32](#uint32) |  | The ISO 4217 numeric currency code this product is priced in (e.g. `840` for USD, `392` for JPY) -- see `logic::market::market_summary`&#39;s currency table for the full set of currencies a server actually supports pricing in today. |
| available_count | [uint32](#uint32) |  | Number of subscription &#34;slots&#34; available for this product (admin-set) -- `0` means unlimited. Once `sold_count &gt;= available_count` (and `available_count &gt; 0`), `MakeMarketPurchase` rejects further purchases with `product_sold_out`. |
| sold_count | [uint32](#uint32) |  | Number of subscriptions actually sold, maintained server-side (never client-settable -- `UpdateMarketProduct` silently ignores any client-sent value for this field). Incremented when a purchase&#39;s Stripe Checkout Session completes; decremented when the resulting `MarketSubscription` is actually canceled (`CancelMarketSubscription`), freeing the slot for a new buyer. |
| media_storage_subscription_details | [MediaStorageSubscriptionDetails](#rellm-MediaStorageSubscriptionDetails) |  |  |
| ai_grant_subscription_details | [AIGrantSubscriptionDetails](#rellm-AIGrantSubscriptionDetails) |  |  |
| rellm_hosting_subscription_details | [RellmHostingSubscriptionDetails](#rellm-RellmHostingSubscriptionDetails) |  |  |
| permissions_access_subscription_details | [PermissionsAccessSubscriptionDetails](#rellm-PermissionsAccessSubscriptionDetails) |  |  |
| subdomain_subscription_details | [SubdomainSubscriptionDetails](#rellm-SubdomainSubscriptionDetails) |  |  |
| created_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) |  | When this product was created. Server-stamped -- `CreateMarketProduct` ignores any client-sent value. |
| delisted_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) | optional | If set, the MarketProduct is not purchasable -- still shown to admins (see `GetMarketProductsResponse.market_products`&#39; own doc), but hidden from every other caller and rejected by `MakeMarketPurchase`. Note: clients toggle listings by setting this, but the server will always set it to the time of the request, not the time sent *by* the request. `UpdateMarketProduct` without it leaves the product as it is, delisted or not, so saving an edit from a page that hasn&#39;t heard of a delisting can&#39;t undo it: `relist` is what puts a product back on sale. |
| apple_product_id | [string](#string) |  | The identifier of this product&#39;s in-app purchase in App Store Connect (e.g. `org.rellm.storage_10gb`) -- what the native app asks StoreKit for. Admin-set; blank means the product is not sold through the App Store (the native app then says so instead of offering a purchase). Unique across a server&#39;s products. Create it as a *non-consumable* for `PURCHASE_PERIOD_INDEFINITE`, or an *auto-renewable subscription* of the matching length for `PURCHASE_PERIOD_MONTHLY`/`PURCHASE_PERIOD_ANNUAL`. |
| apple_amount | [uint32](#uint32) |  | Read-only, set by the server whenever `apple_product_id` is: the price (same unit/`currency` as `amount`) the App Store product should be set to in App Store Connect -- `amount` plus 18% (rounded up), which covers Apple&#39;s 15% commission (`amount / (1 - 0.15)` is ~17.6%, rounded up to 18%). It is what an admin should pick there; the buyer is always charged what the App Store itself shows (its price points and storefront currencies decide), which is what the purchase is recorded at. Ignored on any request. |
| relist | [bool](#bool) |  | Request-only, never set in responses: `UpdateMarketProduct` puts the product back on sale (clears `delisted_at`, whatever the request says there). |






<a name="rellm-MarketPurchase"></a>

### MarketPurchase
One completed billing event -- the initial purchase or a later recurring renewal charge -- for a
single product. Created only from `web::stripe_webhook` (the initial purchase, on
`checkout.session.completed`) or `logic::market::market_renewal` (each subsequent recurring charge),
never directly by `MakeMarketPurchase` itself (see that RPC&#39;s own doc). MarketPurchases are
immutable via the API&#43;CLI once created -- there is no `UpdateMarketPurchase` RPC; the payments,
refunds, and (for a subscription) fulfillment information that accumulate against a purchase over
time live in their own separate messages/tables instead of ever rewriting this one.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| id | [string](#string) |  |  |
| buyer | [Author](#rellm-Author) |  | Who bought this. |
| type | [PurchaseType](#rellm-PurchaseType) |  | What this purchase grants -- copied from (and always matching) `market_product.type` at the time of purchase. Denormalized here (rather than requiring a lookup through `market_product`) so a client can branch on `details`&#39; oneof case without needing `market_product` populated. |
| market_product | [MarketProduct](#rellm-MarketProduct) |  | The `MarketProduct` this purchase was made against, as it existed at the time it was fetched -- may since have changed price/details/been delisted; this purchase&#39;s own `amount`-equivalent fields live on whichever `MarketPayment`s are attached, not here. |
| market_subscription | [MarketSubscription](#rellm-MarketSubscription) | optional | The subscription this purchase belongs to -- every purchase gets one, including a `PURCHASE_PERIOD_INDEFINITE` one-time purchase (see `MarketSubscription`&#39;s own doc), so `Optional` here really only means &#34;always unset when this `MarketPurchase` is itself embedded inside a `MarketSubscription.billing_history`&#34; (there&#39;d be no point recursing into the same subscription again). Note: this circular relationship should be handled by the Rust marshaling side. |
| market_payments | [MarketPayment](#rellm-MarketPayment) | repeated | Every payment recorded against this purchase, oldest first -- ordinarily just one, but a failed charge that&#39;s later retried (see `logic::market::market_renewal`) can leave more than one row. |
| market_refunds | [MarketRefund](#rellm-MarketRefund) | repeated | Every refund recorded against this purchase, oldest first -- empty for the common case of a purchase that was never refunded. |
| media_storage_purchase_details | [MediaStoragePurchaseDetails](#rellm-MediaStoragePurchaseDetails) |  |  |
| ai_grant_purchase_details | [AIGrantPurchaseDetails](#rellm-AIGrantPurchaseDetails) |  |  |
| rellm_hosting_purchase_details | [RellmHostingPurchaseDetails](#rellm-RellmHostingPurchaseDetails) |  |  |
| permissions_access_purchase_details | [PermissionsAccessPurchaseDetails](#rellm-PermissionsAccessPurchaseDetails) |  |  |
| subdomain_purchase_details | [SubdomainPurchaseDetails](#rellm-SubdomainPurchaseDetails) |  |  |
| created_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) |  | When this purchase was recorded -- i.e. when the Stripe webhook/renewal job actually processed it, not when the buyer started checkout. |






<a name="rellm-MarketRefund"></a>

### MarketRefund
A single refund issued against a `MarketPurchase`&#39;s payment -- see `MarketPayment`&#39;s own doc for
how this and `MarketPayment` share the same underlying `market_payments` table.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| amount | [uint32](#uint32) |  | The amount refunded, in the same unit the original `MarketPayment.amount` was charged in -- always positive here (the underlying row&#39;s negative `amount` is what distinguishes a refund from a payment; this message itself never exposes the sign). |
| currency | [uint32](#uint32) |  | The ISO 4217 numeric currency code `amount` is denominated in -- always matches the `MarketPayment.currency` being refunded. |
| market_purchase_id | [string](#string) |  |  |
| method | [MarketRefundMethod](#rellm-MarketRefundMethod) | optional | The card the refund was issued back to -- in practice always the same card as the MarketPayment being refunded, since Stripe refunds are only ever issued back to their original payment method. |
| created_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) |  | When this refund was issued. |






<a name="rellm-MarketRefundMethod"></a>

### MarketRefundMethod
Same shape as MarketPaymentMethod -- kept as its own message (rather than reusing
MarketPaymentMethod directly) since a MarketRefund and the MarketPayment it refunds are
otherwise-independent messages, matching the MarketPayment/MarketRefund split itself.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| card_brand | [string](#string) |  | E.g. &#34;visa&#34;, &#34;mastercard&#34;, &#34;amex&#34;. |
| card_last4 | [string](#string) |  | Last 4 digits of the card number. |
| card_exp_month | [uint32](#uint32) |  | 1-12. |
| card_exp_year | [uint32](#uint32) |  | 4-digit year. |
| via_app_store | [bool](#bool) |  | Set instead of the card fields when the refund was made through the App Store, like `MarketPaymentMethod.via_app_store`. |






<a name="rellm-MarketSubscription"></a>

### MarketSubscription
Created for *every* `MarketPurchase`, regardless of `MarketProduct.period` -- a recurring
(`PURCHASE_PERIOD_ANNUAL`/`PURCHASE_PERIOD_MONTHLY`) one gets re-billed and re-fulfilled
automatically every period by `renew_market_subscriptions.rs` until canceled; a
`PURCHASE_PERIOD_INDEFINITE` one-time purchase gets a subscription too (with `renews_at` unset --
see that field&#39;s own doc), purely so it&#39;s still cancelable and still carries the same per-type
fulfillment tracking (e.g. `RellmHostingSubscriptionDetails.fulfillment_status`/`fulfillment_notes`) every
other purchase type gets, even though it never actually bills again.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| id | [string](#string) |  |  |
| buyer | [Author](#rellm-Author) |  | Who owns this subscription (i.e. who&#39;s being billed and who the entitlement applies to). |
| type | [PurchaseType](#rellm-PurchaseType) |  | What this subscription grants -- copied from (and always matching) `market_product.type`. Denormalized here the same way `MarketPurchase.type` is -- see that field&#39;s own doc. |
| period | [PurchasePeriod](#rellm-PurchasePeriod) |  | How often this subscription bills -- copied from `market_product.period` at the time this subscription was created. `PURCHASE_PERIOD_INDEFINITE` is valid here too (see this message&#39;s own doc) -- it just means `renews_at` stays unset and this subscription never actually bills again. |
| amount | [uint32](#uint32) |  | The price charged each renewal, in the same unit `MarketProduct.amount` uses -- copied from `market_product.amount` at the time this subscription was created, so a later price change to the product doesn&#39;t retroactively re-price an existing subscriber. |
| currency | [uint32](#uint32) |  | The ISO 4217 numeric currency code `amount` is denominated in -- copied from `market_product.currency` at the time this subscription was created. |
| market_product | [MarketProduct](#rellm-MarketProduct) |  | The `MarketProduct` this subscription was made against, as it existed at the time it was fetched -- may since have changed price/details/been delisted (delisting an already-subscribed product doesn&#39;t cancel existing subscriptions, only blocks new purchases). Note: marshaling should handle the circular relationship here gracefully. |
| billing_history | [MarketPurchase](#rellm-MarketPurchase) | repeated | Every `MarketPurchase` billed against this subscription so far -- the original purchase plus every successful renewal charge, newest first. Each entry&#39;s own `market_subscription` field is left unset here (see `MarketPurchase.market_subscription`&#39;s own doc) to avoid recursing back into this same subscription. |
| state | [MarketSubscriptionState](#rellm-MarketSubscriptionState) |  | Where this subscription stands right now -- see `MarketSubscriptionState`&#39;s own doc. Server- derived at marshal time from `canceled_at`/`renews_at`/`service_terminated_at`; ignored on any request (a client can&#39;t set it -- cancel via `CancelMarketSubscription`, resume by buying the product again via `MakeMarketPurchase`). |
| media_storage_subscription_details | [MediaStorageSubscriptionDetails](#rellm-MediaStorageSubscriptionDetails) |  |  |
| ai_grant_subscription_details | [AIGrantSubscriptionDetails](#rellm-AIGrantSubscriptionDetails) |  |  |
| rellm_hosting_subscription_details | [RellmHostingSubscriptionDetails](#rellm-RellmHostingSubscriptionDetails) |  |  |
| permissions_access_subscription_details | [PermissionsAccessSubscriptionDetails](#rellm-PermissionsAccessSubscriptionDetails) |  |  |
| subdomain_subscription_details | [SubdomainSubscriptionDetails](#rellm-SubdomainSubscriptionDetails) |  |  |
| created_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) |  | When this subscription was first created (i.e. when the initial `MarketPurchase` was fulfilled). |
| renews_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) | optional | When the next renewal charge is due. Always unset for a `PURCHASE_PERIOD_INDEFINITE` subscription (see this message&#39;s own doc) -- there is no next charge. Otherwise, advanced by one `period` on every successful renewal (`renew_market_subscriptions.rs`); left untouched once `canceled_at` is set, since a canceled subscription never renews again regardless of what this still says. |
| canceled_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) | optional | Set once the subscription will no longer renew -- either the buyer/admin explicitly canceled it (CancelMarketSubscription) or a renewal charge failed. The subscription&#39;s entitlement (media storage quota, granted permissions, etc.) stays active until whichever is later of renews_at/canceled_at, at which point renew_market_subscriptions.rs revokes it and sets service_terminated_at. Also the moment `MarketProduct.sold_count` is decremented, freeing this subscription&#39;s slot for a new buyer (see that field&#39;s own doc). Cleared again (and the slot re-claimed) if the buyer resumes the subscription before it lapses -- see `MarketSubscriptionState.SUBSCRIPTION_ACTIVE_BUT_CANCELED` and `state` above, which is what clients should branch on rather than inspecting this field. |
| service_terminated_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) | optional | The time permissions were removed, media storage quotas reset, etc. -- i.e. when `logic::market::market_fulfillment::terminate_entitlement` actually ran for this subscription. Always unset while `canceled_at` is unset; may remain unset for a while *after* `canceled_at` is set, since the entitlement intentionally stays active until the later of `renews_at`/`canceled_at` (see `canceled_at`&#39;s own doc) -- a buyer who cancels mid-period keeps what they already paid for through the end of that period. |
| admin_notes_last_read | [google.protobuf.Timestamp](#google-protobuf-Timestamp) | optional | The *requesting Admin&#39;s own* read marker on this subscription&#39;s fulfillment chat: when they last opened it, moved by [`MarkFulfillmentNotesRead`](#grpc-api-MarkFulfillmentNotesRead) with `as_host_admin`. Only set on the subscriptions an Admin gets from an admin listing (`GET_MARKET_SUBSCRIPTIONS_REQUEST_FOR_ALL_ADMIN`/`..._FOR_FULFILLMENT_ADMIN`, `Inbox.fulfillment_subscriptions`) and only once they have opened it; unset for everyone else. From an Admin&#39;s point of view a note is *unread* if someone other than themself wrote it and it is newer than this (or this is unset) -- every Admin has their own marker, since Admins share the subscriptions; the buyer&#39;s own marker is `notes_last_read` in `details`. |
| billed_by | [PaymentProvider](#rellm-PaymentProvider) |  | Who bills this subscription. `PAYMENT_PROVIDER_APPLE` ones are billed, renewed, canceled and refunded by Apple, so they can&#39;t be canceled here (`CancelMarketSubscription` answers `manage_in_app_store`: the buyer ends one in their App Store subscription settings, and the server follows once Apple says so) or resumed here (buying the product again from the app does it, through the App Store). |






<a name="rellm-MediaStoragePurchaseDetails"></a>

### MediaStoragePurchaseDetails
`MarketPurchase.details`&#39; `PURCHASE_TYPE_MEDIA_STORAGE` variant -- copied verbatim from the
originating `MarketProduct.details` at the moment this purchase was fulfilled (see
`MarketPurchase.details`&#39; own doc). Field-for-field identical to
`MediaStorageSubscriptionDetails` -- kept as its own message only so the Purchase- and
Subscription-side `oneof`s stay independent Rust types (see
`logic::market::market_fulfillment::terminate_entitlement`&#39;s own doc for why that distinction matters
for `PermissionsAccessPurchaseDetails`/`PermissionsAccessSubscriptionDetails`).


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| allocation_bytes | [uint64](#uint64) |  | The buyer&#39;s new total media storage allocation, replacing (not adding to) whatever quota they already had -- see `logic::market::market_fulfillment::fulfill_purchase`&#39;s `MediaStorage` arm. |






<a name="rellm-MediaStorageSubscriptionDetails"></a>

### MediaStorageSubscriptionDetails
`MarketProduct.details`/`MarketSubscription.details`&#39; `PURCHASE_TYPE_MEDIA_STORAGE` variant --
what a media storage product actually grants. Field-for-field identical to
`MediaStoragePurchaseDetails` -- see that message&#39;s own doc for why it&#39;s still a distinct type.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| allocation_bytes | [uint64](#uint64) |  | How much media storage this product/subscription grants the buyer, replacing (not adding to) whatever quota they already had -- see `logic::market::market_fulfillment::fulfill_purchase`&#39;s `MediaStorage` arm. |
| fulfillment_status | [FulfillmentStatus](#rellm-FulfillmentStatus) |  | The fulfillment chat for this subscription -- *every* `PurchaseType` has one, not just `PURCHASE_TYPE_RELLM_HOSTING` (see `RellmHostingSubscriptionDetails.fulfillment_status`/`fulfillment_notes`/ `notes_last_read`, whose semantics these three fields share exactly: append-only notes via `UpdateMarketSubscription`, the buyer&#39;s read marker via `MarkFulfillmentNotesRead`, `fulfillment_status` always the last note&#39;s status). Only meaningful on a `MarketSubscription`&#39;s own `details`: on a `MarketProduct.details` they&#39;re always empty/unset. Unlike Rellm hosting, nothing about these types *needs* an admin: the system fulfills them automatically, so `fulfillment_status` is always `FULFILLMENT_STATUS_FULFILLED` (derived on read, and `UpdateMarketSubscription` rejects a note that changes it) -- the chat is just a way for a host admin and the buyer to talk about the subscription. |
| fulfillment_notes | [FulfillmentNote](#rellm-FulfillmentNote) | repeated |  |
| notes_last_read | [google.protobuf.Timestamp](#google-protobuf-Timestamp) | optional |  |






<a name="rellm-PermissionsAccessPurchaseDetails"></a>

### PermissionsAccessPurchaseDetails
`MarketPurchase.details`&#39; `PURCHASE_TYPE_PERMISSIONS_ACCESS` variant -- copied verbatim from the
originating `MarketProduct.details` at the moment this purchase was fulfilled. Field-for-field
identical to `PermissionsAccessSubscriptionDetails`, but kept as a genuinely distinct Rust type
(not just documentation) -- see `logic::market::market_fulfillment::terminate_entitlement`&#39;s own doc,
which parses a `MarketSubscription`&#39;s `details` as `PermissionsAccessSubscriptionDetails`
specifically (never this message) when clawing back a lapsed grant.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| permissions | [Permission](#rellm-Permission) | repeated | The permissions this purchase granted -- see `logic::market::market_fulfillment::fulfill_purchase`&#39;s `PermissionsAccess` arm (adds these to the buyer&#39;s `User.permissions`, union-style). |
| name | [string](#string) |  | Admin-authored product name shown for this purchase (e.g. on `/market/fulfillment`&#39;s billing history) -- copied from `PermissionsAccessSubscriptionDetails.name` at the moment this purchase was fulfilled. Unlike the other three purchase-detail messages&#39; implicit, Elm-computed display names, permissions-access products have no fixed bundle of permissions to describe generically, so an admin names/describes each one by hand. |
| description | [string](#string) |  | Admin-authored, Markdown-formatted product description -- copied from `PermissionsAccessSubscriptionDetails.description` the same way `name` above is. |






<a name="rellm-PermissionsAccessSubscriptionDetails"></a>

### PermissionsAccessSubscriptionDetails
`MarketProduct.details`/`MarketSubscription.details`&#39; `PURCHASE_TYPE_PERMISSIONS_ACCESS`
variant -- what a permissions-bundle product actually grants. Field-for-field identical to
`PermissionsAccessPurchaseDetails` -- see that message&#39;s own doc for why it&#39;s still a distinct
type (that distinction is exactly what lets `logic::market::market_fulfillment::terminate_entitlement`
tell &#34;what to claw back&#34; apart from &#34;what was originally billed&#34;).


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| permissions | [Permission](#rellm-Permission) | repeated | Which `Permission`s this product/subscription grants the buyer -- see `logic::market::market_fulfillment::fulfill_purchase`&#39;s `PermissionsAccess` arm (union-added to the buyer&#39;s own `User.permissions`, never replacing what they already had) and `terminate_entitlement`&#39;s own arm (the exact claw-back set on cancellation/expiry). Intentionally excludes permissions dangerous or nonsensical to sell this way -- e.g. &#34;Grant Basic Permissions,&#34; any &#34;Moderate&#34;/&#34;Read All System Messages&#34; permission, &#34;Admin,&#34; &#34;View Private Contact Methods,&#34; and &#34;Edit Cluster Settings&#34; must never appear in a Market product&#39;s own `permissions` list. Enforced server-side on `CreateMarketProduct`/ `UpdateMarketProduct` (rejected with `permission_not_purchasable`) and again on `MakeMarketPurchase` (defense in depth, in case a permission is later removed from the purchasable set after a product granting it already exists) -- see `rpcs::market::create_market_product::PURCHASABLE_PERMISSIONS`. NOTE: that Rust list is an explicit include-list, not an exclude-list -- described here as an exclusion for readability, but implemented as &#34;only these permissions are purchasable&#34; so a newly-added `Permission` is never purchasable by default; it has to be deliberately added to that list. |
| name | [string](#string) |  | Admin-authored product name -- unlike `MediaStorageSubscriptionDetails`/`AIGrantSubscriptionDetails`/ `RellmHostingSubscriptionDetails` (which get an implicit, Elm-computed display name from their own fields, since they each describe one fixed kind of thing), a permissions-access product&#39;s `permissions` list can be any admin-chosen bundle, so there&#39;s no generic way to name it automatically. Required for a purchasable product (`CreateMarketProduct`/`UpdateMarketProduct` reject a `PermissionsAccessSubscriptionDetails` with a blank `name`). On a `MarketSubscription`: copied from the originating `MarketProduct.details.name` at the time the subscription was created, same as every other field on this message. |
| description | [string](#string) |  | Admin-authored, Markdown-formatted product description shown on the product&#39;s own page -- same &#34;no generic implicit description&#34; reasoning as `name` above. On a `MarketSubscription`: copied the same way `name` is. |
| fulfillment_status | [FulfillmentStatus](#rellm-FulfillmentStatus) |  | The fulfillment chat for this subscription -- *every* `PurchaseType` has one, not just `PURCHASE_TYPE_RELLM_HOSTING` (see `RellmHostingSubscriptionDetails.fulfillment_status`/`fulfillment_notes`/ `notes_last_read`, whose semantics these three fields share exactly: append-only notes via `UpdateMarketSubscription`, the buyer&#39;s read marker via `MarkFulfillmentNotesRead`, `fulfillment_status` always the last note&#39;s status). Only meaningful on a `MarketSubscription`&#39;s own `details`: on a `MarketProduct.details` they&#39;re always empty/unset. Unlike Rellm hosting, nothing about these types *needs* an admin: the system fulfills them automatically, so `fulfillment_status` is always `FULFILLMENT_STATUS_FULFILLED` (derived on read, and `UpdateMarketSubscription` rejects a note that changes it) -- the chat is just a way for a host admin and the buyer to talk about the subscription. |
| fulfillment_notes | [FulfillmentNote](#rellm-FulfillmentNote) | repeated |  |
| notes_last_read | [google.protobuf.Timestamp](#google-protobuf-Timestamp) | optional |  |






<a name="rellm-RedeemAppleTransactionRequest"></a>

### RedeemAppleTransactionRequest
Authenticated*. Sends the server a transaction StoreKit completed (its `jwsRepresentation`, the compact JWS Apple
signed) so the purchase it paid for is recorded and fulfilled, or a renewal extended. See `RedeemAppleTransaction`.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| signed_transaction | [string](#string) |  | The transaction&#39;s signed JWS exactly as StoreKit produced it (`VerificationResult.jwsRepresentation`). |






<a name="rellm-RellmHostingPurchaseDetails"></a>

### RellmHostingPurchaseDetails
`MarketPurchase.details`&#39; `PURCHASE_TYPE_RELLM_HOSTING` variant -- unlike the other three
`*PurchaseDetails` messages, NOT copied from the originating `MarketProduct.details`; instead
built fresh at checkout time from the buyer&#39;s own `MakeMarketPurchaseRequest.rellm_hosting_details`
(carried through as Stripe Checkout Session metadata -- see `rpcs::market::make_market_purchase`
and `web::stripe_webhook::handle_checkout_session_completed`). Field-for-field identical to
`RellmHostingSubscriptionDetails` (minus that message&#39;s `fulfillment_status`/`fulfillment_notes`) -- see
`MediaStoragePurchaseDetails`&#39;s own doc for why it&#39;s still a separate message.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| db_size_bytes | [uint64](#uint64) |  | NOTE: as of the current webhook implementation, the buyer never supplies this and the originating `MarketProduct`&#39;s own configured size isn&#39;t carried through Checkout Session metadata either, so this is currently always `0` here -- an admin fulfilling an order today needs to cross-reference the `MarketProduct` itself for the size actually sold. Intended to be the requested PostgreSQL database size in bytes. |
| object_storage_size_bytes | [uint64](#uint64) |  | Same caveat as `db_size_bytes` above -- currently always `0`. Intended to be the requested object storage size in bytes. |
| additional_description | [string](#string) |  | Copied from `RellmHostingSubscriptionDetails.additional_description` at the moment this purchase was fulfilled -- see that field&#39;s own doc. |
| domain | [string](#string) |  | The domain the buyer wants their new Rellm instance reachable at (e.g. &#34;myserver.example.com&#34;). |
| contact_email | [string](#string) |  | Where the fulfilling admin should reach the buyer about this order, separate from whatever email/contact info is on the buyer&#39;s own `User` (which may not be checked as often, or may not exist at all for a server with no email-based signup). |
| additional_information | [string](#string) |  | Free-form notes from the buyer to the fulfilling admin, captured once at purchase time (e.g. special requests, existing-data-migration needs). Immutable after purchase -- see `RellmHostingSubscriptionDetails.additional_information`&#39;s own doc, which carries this same text forward onto the resulting `MarketSubscription`. |






<a name="rellm-RellmHostingSubscriptionDetails"></a>

### RellmHostingSubscriptionDetails
`MarketProduct.details`/`MarketSubscription.details`&#39; `PURCHASE_TYPE_RELLM_HOSTING` variant --
what a dedicated-hosting product actually grants, plus the buyer&#39;s own request details and the
admin&#39;s own fulfillment tracking for it. Field-for-field identical to `RellmHostingPurchaseDetails`
for the first five fields (see that message&#39;s own doc); `fulfillment_status`/`fulfillment_notes` below have
no `*PurchaseDetails` counterpart, since they&#39;re only ever meaningful on the standing
`MarketSubscription`, not on any one individual `MarketPurchase` billing event.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| db_size_bytes | [uint64](#uint64) |  | On a `MarketProduct`: the PostgreSQL database size (in bytes) this product is configured to provision. On a `MarketSubscription`: see `RellmHostingPurchaseDetails.db_size_bytes`&#39;s own doc -- as of the current webhook implementation, this is currently always `0` here too, since the subscription&#39;s `details` is built the same way the purchase&#39;s is. |
| object_storage_size_bytes | [uint64](#uint64) |  | Same caveat as `db_size_bytes` above. On a `MarketProduct`: the object storage size (in bytes) this product is configured to provision. |
| additional_description | [string](#string) |  | Admin-authored, Markdown-formatted extra paragraph appended below the implicit, Elm-computed &#34;1GB DB &#43; 5GB Object Storage&#34;-style canned description shown on the product/subscription&#39;s own page -- e.g. to call out something specific to this hosting tier that the canned text doesn&#39;t cover. Optional; the canned description alone is shown when this is blank. |
| domain | [string](#string) |  | On a `MarketProduct`: unset/meaningless (a product isn&#39;t tied to any one domain). On a `MarketSubscription`: the domain the buyer wants their new Rellm instance reachable at, from `RellmHostingPurchaseDetails.domain`. |
| contact_email | [string](#string) |  | On a `MarketProduct`: unset/meaningless. On a `MarketSubscription`: where the fulfilling admin should reach the buyer about this order, from `RellmHostingPurchaseDetails.contact_email`. |
| additional_information | [string](#string) |  | Immutable after purchase -- the buyer&#39;s own notes to the admin fulfilling this order. Never editable via UpdateMarketSubscription (see that RPC&#39;s own doc); `fulfillment_notes` below is the admin/buyer conversation about fulfilling it. |
| fulfillment_status | [FulfillmentStatus](#rellm-FulfillmentStatus) |  | Where this Rellm hosting order currently stands -- Rellm hosting is deliberately not automated (see `market.proto`&#39;s own top-of-file notes and `logic::market::market_fulfillment::fulfill_purchase`&#39;s `RellmHosting` no-op arm), so this is the one manual &#34;how far along is this order&#34; signal, shown on `/market/fulfillment` (`GET_MARKET_SUBSCRIPTIONS_REQUEST_FOR_FULFILLMENT_ADMIN`). Never independently settable by a client -- always server-derived as whatever `fulfillment_notes`&#39; own last entry&#39;s `fulfillment_status` says (or `FULFILLMENT_STATUS_AWAITING_HOST_ADMIN` if `fulfillment_notes` is empty), so this field can never drift out of sync with the history that explains *why* it&#39;s in that state. |
| fulfillment_notes | [FulfillmentNote](#rellm-FulfillmentNote) | repeated | The admin/buyer conversation about fulfilling this order -- oldest to newest, append-only (see `UpdateMarketSubscription`&#39;s own doc: a new entry can only ever be appended after whatever&#39;s already here, never inserted/reordered/removed, and its `user_id` must match whoever&#39;s actually making the request -- the server stamps `created_at` itself). |
| notes_last_read | [google.protobuf.Timestamp](#google-protobuf-Timestamp) | optional | When the *buyer* last read this order&#39;s `fulfillment_notes` -- set by `MarkFulfillmentNotesRead` (server-stamped, never client-settable via `UpdateMarketSubscription`, which preserves it). Unset until first read. A note is *unread* if it was written by someone other than the buyer (i.e. an admin) and its `created_at` is later than this (or this is unset). Drives the unread counts on the Messages UI&#39;s Fulfillment tab and on subscription listings. Deliberately one marker for the buyer&#39;s side only: admins work orders from `/market/fulfillment`. |






<a name="rellm-SetUpAppStoreRequest"></a>

### SetUpAppStoreRequest
Admin only. Connects this server&#39;s Market to an app in App Store Connect. See `SetUpAppStore`.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| bundle_id | [string](#string) |  | The bundle ID of the app to use. Blank changes nothing: the response just lists the apps the API key can see. |
| replace_notification_url | [bool](#bool) |  | An app has one App Store Server Notifications URL per environment. If the app&#39;s already goes somewhere other than this server, the request is refused (`app_store_notification_url_in_use`) unless this is set, since the server it goes to would stop hearing of its renewals and refunds. |






<a name="rellm-SetUpAppStoreResponse"></a>

### SetUpAppStoreResponse



| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| apps | [AppStoreApp](#rellm-AppStoreApp) | repeated | The apps the API key can see, as they are after this request. |
| notification_url | [string](#string) |  | The address this server takes App Store Server Notifications at. |
| configured_bundle_id | [string](#string) |  | The bundle ID this request set the server up with. Blank when it only listed the apps. |






<a name="rellm-SubdomainPurchaseDetails"></a>

### SubdomainPurchaseDetails
`MarketPurchase.details`&#39; `PURCHASE_TYPE_SUBDOMAIN` variant: which subdomain this purchase paid for.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| subdomain | [string](#string) |  | The DNS label that was (or, on renewal, is being kept) reserved, e.g. `jon`. |






<a name="rellm-SubdomainSubscriptionDetails"></a>

### SubdomainSubscriptionDetails
`MarketProduct.details`/`MarketSubscription.details`&#39; `PURCHASE_TYPE_SUBDOMAIN` variant. A subdomain product has no
parameters (the label comes from the buyer&#39;s username), and the subdomain&#39;s settings are not kept here -- they live
on the user (`User.subdomain`, [`UserSubdomain`](#rellm-UserSubdomain)), so they work the same whether the subdomain
was bought or enabled by an admin.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| fulfillment_status | [FulfillmentStatus](#rellm-FulfillmentStatus) |  | The fulfillment chat -- see `MediaStorageSubscriptionDetails.fulfillment_status`. Always `FULFILLMENT_STATUS_FULFILLED` (the system fulfills this type automatically). |
| fulfillment_notes | [FulfillmentNote](#rellm-FulfillmentNote) | repeated |  |
| notes_last_read | [google.protobuf.Timestamp](#google-protobuf-Timestamp) | optional |  |






<a name="rellm-SyncApplePriceRequest"></a>

### SyncApplePriceRequest
Admin only. Sets the App Store price of a product (the one named by `MarketProduct.apple_product_id`) to the lowest App
Store price point not below `MarketProduct.apple_amount`, through the App Store Connect API
(`ServerConfiguration.app_store_connect_config`). See `SyncApplePrice`.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| market_product_id | [string](#string) |  |  |






<a name="rellm-SyncApplePriceResponse"></a>

### SyncApplePriceResponse
What `SyncApplePrice` set.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| apple_product_id | [string](#string) |  | The App Store product that was priced. |
| price | [int64](#int64) |  | The price now set in the base territory (USA), in US cents: the lowest App Store price point at or above the product&#39;s `apple_amount`, which can be a little over it (Apple only sells fixed price points). |
| requested_price | [int64](#int64) |  | What the product&#39;s `apple_amount` asked for, in US cents. |
| territory | [string](#string) |  | The territory the price was set for. Apple derives the other territories from it for in-app purchases; for a subscription the other territories keep their own prices until set in App Store Connect. |
| is_subscription | [bool](#bool) |  | Whether this was a subscription (true) or a one-time in-app purchase. |
| existing_subscribers_keep_price | [bool](#bool) |  | For a subscription: people already subscribed keep the price they pay now (only new subscribers pay the new price). |





 


<a name="rellm-FulfillmentStatus"></a>

### FulfillmentStatus
Where a subscription stands in the host admins&#39; work queue. Only `PURCHASE_TYPE_RELLM_HOSTING` is fulfilled by
hand, so only it ever moves through these values (via admin-written notes). Every other type is fulfilled
automatically (storage, AI grants and permissions are applied by the system when the purchase is fulfilled):
its `fulfillment_status` is always `FULFILLMENT_STATUS_FULFILLED` -- whatever an older row stored -- and
`UpdateMarketSubscription` rejects a note that tries to change it. See
`RellmHostingSubscriptionDetails.fulfillment_status`&#39;s own doc for how the &#34;current&#34; value is
derived, and `FulfillmentNote.fulfillment_status` for how every transition is recorded as its own
timestamped note (a &#34;fulfillment state history&#34;), not just tracked as a bare current value.

| Name | Number | Description |
| ---- | ------ | ----------- |
| FULFILLMENT_STATUS_AWAITING_HOST_ADMIN | 0 | The starting state for every new subscription -- no admin has looked at it yet. |
| FULFILLMENT_STATUS_FULFILLED | 1 | The subscription is fully stood up / dealt with -- set via &#34;Add and Mark as Fulfilled&#34; on `/market/fulfillment` (`UpdateMarketSubscription`). |
| FULFILLMENT_STATUS_IN_PROGRESS | 2 | An admin has started working the subscription but it isn&#39;t done yet -- set automatically the first time an admin expands this order&#39;s row on `/market/fulfillment` (if it was still `FULFILLMENT_STATUS_AWAITING_HOST_ADMIN`), or explicitly via a note. |



<a name="rellm-GetMarketSubscriptionsRequestType"></a>

### GetMarketSubscriptionsRequestType


| Name | Number | Description |
| ---- | ------ | ----------- |
| GET_MARKET_SUBSCRIPTIONS_REQUEST_FOR_PURCHASE | 0 | The &#34;user facing&#34; view backing /market -- the caller&#39;s own MarketSubscriptions only. |
| GET_MARKET_SUBSCRIPTIONS_REQUEST_FOR_FULFILLMENT_ADMIN | 1 | Admin-only view backing /market/fulfillment -- every PURCHASE_TYPE_RELLM_HOSTING MarketSubscription across every buyer, since Rellm hosting needs manual setup that isn&#39;t automated (see RellmHostingSubscriptionDetails.fulfillment_status&#39;s own doc). |
| GET_MARKET_SUBSCRIPTIONS_REQUEST_FOR_ALL_ADMIN | 2 | Admin-only view backing the Messages page&#39;s Fulfillment tab -- *every* MarketSubscription of *every* PurchaseType across every buyer, oldest first, so an admin can find any customer&#39;s subscription (storage, AI grants, permissions, hosting) to open its fulfillment chat (`fulfillment_notes`, which all types have). Only Rellm hosting has a work queue (`fulfillment_status` moves); the other types are always `FULFILLMENT_STATUS_FULFILLED`, so their chats are text only. |



<a name="rellm-MarketSubscriptionState"></a>

### MarketSubscriptionState
Where a `MarketSubscription` stands from the *buyer&#39;s* point of view -- always derived on the fly
(never stored as a column) from `canceled_at`/`renews_at`/`service_terminated_at` as of the moment
the subscription is marshaled, see `logic::market::market_subscription_state`. The point of the
middle value: a buyer who cancels has still paid for the rest of their current billing period, so
cancellation is not an instant &#34;off switch&#34; -- they keep their entitlement until it runs out, and
can resume (see `MakeMarketPurchaseResponse.resumed_subscription`) any time before then without
paying again.

| Name | Number | Description |
| ---- | ------ | ----------- |
| SUBSCRIPTION_ACTIVE | 0 | Not canceled -- will renew (or, for a `PURCHASE_PERIOD_INDEFINITE` one, simply stays in force) and the entitlement is in effect. The default (proto3&#39;s implicit `0`). |
| SUBSCRIPTION_ACTIVE_BUT_CANCELED | 1 | `canceled_at` is set, but the period already paid for hasn&#39;t run out yet (i.e. now is still before the later of `canceled_at`/`renews_at`, and `service_terminated_at` is unset): the entitlement is still in effect, it just won&#39;t renew. Buying the same product again *resumes* this subscription (clears `canceled_at`, no new charge) rather than starting a second one. |
| SUBSCRIPTION_CANCELED | 2 | Canceled and the paid-for period is over (`service_terminated_at` set, or the later of `canceled_at`/`renews_at` has passed and the `renew_market_subscriptions` job simply hasn&#39;t gotten to revoking the entitlement yet). Terminal: buying the product again starts a brand new subscription. |



<a name="rellm-PaymentProvider"></a>

### PaymentProvider
Who takes the buyer&#39;s money. Native app (iOS/macOS) clients buy through the App Store -- Apple&#39;s rules require
in-app purchase for digital goods -- so every product has an Apple price as well as its Stripe one; see
`MarketProduct.apple_product_id`.

| Name | Number | Description |
| ---- | ------ | ----------- |
| PAYMENT_PROVIDER_STRIPE | 0 | Stripe Checkout (a hosted page in the buyer&#39;s browser) and, for recurring products, Stripe off-session renewals. |
| PAYMENT_PROVIDER_APPLE | 1 | The App Store: bought with StoreKit in the native app, verified by the server from Apple&#39;s signed transactions (`RedeemAppleTransaction`) and App Store Server Notifications (`POST /webhooks/apple`). Apple does the billing, renewals and refunds; the server follows what Apple says. |



<a name="rellm-PurchasePeriod"></a>

### PurchasePeriod
How often a `MarketProduct`/`MarketSubscription` bills. Immutable on a `MarketProduct` once
created (see that message&#39;s own doc) -- same reasoning as `PurchaseType`&#39;s immutability.

| Name | Number | Description |
| ---- | ------ | ----------- |
| PURCHASE_PERIOD_INDEFINITE | 0 | A single one-time purchase -- still creates a `MarketSubscription` alongside its `MarketPurchase` (see `MarketSubscription`&#39;s own doc), so it&#39;s still cancelable and still carries per-type fulfillment tracking (e.g. `RellmHostingSubscriptionDetails.fulfillment_status`/ `fulfillment_notes`) the same way a recurring one does -- it just has `renews_at` unset and never bills again. Canceling one takes effect immediately (see `MarketSubscription.canceled_at`&#39;s own doc: entitlement stays active until the later of `renews_at`/`canceled_at`, and an unset `renews_at` is never later than anything). |
| PURCHASE_PERIOD_ANNUAL | 1 | Renews (re-bills and re-fulfills) once per year, via `renew_market_subscriptions.rs`. |
| PURCHASE_PERIOD_MONTHLY | 2 | Renews (re-bills and re-fulfills) once per month, via `renew_market_subscriptions.rs`. |



<a name="rellm-PurchaseType"></a>

### PurchaseType
What a `MarketProduct`/`MarketPurchase`/`MarketSubscription` actually grants the buyer once
fulfilled -- see `logic::market::market_fulfillment::fulfill_purchase` (the Rust match on this same enum)
for exactly what each value does. Immutable on a `MarketProduct` once created (see that message&#39;s
own doc) -- changing what a product *is* after people have already bought it would silently
change existing buyers&#39; entitlements out from under them, so a product whose type needs to change
is delisted and replaced with a new one instead.

| Name | Number | Description |
| ---- | ------ | ----------- |
| PURCHASE_TYPE_MEDIA_STORAGE | 0 | Extra media storage allocation -- fulfillment sets the buyer&#39;s `User.media_storage_limit_bytes` to `MediaStoragePurchaseDetails.allocation_bytes` outright (not additive with any existing quota). On cancellation/expiry, reverts to the server&#39;s current configured default allocation (`ServerConfiguration.media_settings.default_user_media_allocation_bytes`), not to unlimited. |
| PURCHASE_TYPE_AI_GRANTS | 1 | AI provider token grants -- fulfillment resets (never adds to) the buyer&#39;s `AIProviderGrant.tokens_remaining` for `AIGrantPurchaseDetails.ai_provider_id`/`model_names` to `AIGrantPurchaseDetails.tokens`, same &#34;reset, don&#39;t add&#34; semantics every renewal uses. Not automatically revoked on cancellation/expiry -- whatever tokens remain when the subscription lapses just aren&#39;t replenished again. |
| PURCHASE_TYPE_RELLM_HOSTING | 2 | A dedicated Rellm server instance, hosted and administered by Jon. Deliberately NOT automated -- fulfillment applies no entitlement at all; an admin provisions the server by hand and tracks progress via `RellmHostingSubscriptionDetails.fulfillment_status`/`fulfillment_notes` on the `/market/fulfillment` admin page. Not automatically revoked on cancellation/expiry either (out of scope for this MVP -- an admin handles teardown manually too). |
| PURCHASE_TYPE_PERMISSIONS_ACCESS | 3 | A bundle of `Permission`s (e.g. `SYNC_EVENTS_TO_FACEBOOK`) granted directly to the buyer&#39;s own `User.permissions`, union-style -- fulfillment only ever adds permissions the buyer doesn&#39;t already have from some other source, never removes any. Unlike the other three types, this ONE eventually claws back what it granted: once cancellation/expiry actually takes effect (see `MarketSubscription.canceled_at`/`service_terminated_at`), `logic::market::market_fulfillment:: terminate_entitlement` removes exactly the permissions this subscription granted (a plain set difference, not a reconciliation against any other subscription/grant the buyer might also hold). |
| PURCHASE_TYPE_SUBDOMAIN | 4 | A Rellm Subdomain for the buyer&#39;s own profile: `bullcity.social/jon` becomes reachable as `jon.bullcity.social` (see `SubdomainSettings`). Fulfillment reserves the buyer&#39;s lower-cased username as their `User.subdomain` label (refunding the checkout if another user holds it); there is no other entitlement to apply -- the subdomain simply resolves while the subscription is in force (or an admin has enabled it for the user, see `UserSubdomain`). The settings live on the user, and the buyer edits them with `SaveSubdomainSettings`. Revoked (the subdomain stops resolving and the label is released) as soon as the subscription&#39;s `service_terminated_at` is set, unless an admin granted the subdomain. |


 

 

 



<a name="inbox-proto"></a>
<p align="right"><a href="#top">Top</a></p>

## inbox.proto



<a name="rellm-GetInboxRequest"></a>

### GetInboxRequest
Request for [`GetInbox`](#grpc-api-GetInbox). Empty: the Inbox is always the caller&#39;s own.






<a name="rellm-Inbox"></a>

### Inbox
A user&#39;s whole Inbox. *Which* parts are filled in depends on the user: `messages` is empty for an account without
`READ_PERSONAL_MESSAGES`/`READ_ALL_SYSTEM_MESSAGES` (or `ADMIN`), and `fulfillment_subscriptions` is only for Admins.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| messages | [Message](#rellm-Message) | repeated | The newest Messages (up to 200, newest first) the user may list: their own (`PERSONAL_MESSAGES`) -- or, for an account that may only read `ALL_SYSTEM_MESSAGES`, every Message on the server. See [`GetMessages`](#grpc-api-GetMessages), whose first page this is. |
| tags | [Tag](#rellm-Tag) | repeated | The user&#39;s Tags (see [`GetTags`](#grpc-api-GetTags)), with each tagged `post` where the user can see it: every `PENDING` one (up to 100) and the most recent others (up to 50), newest first. A tag changed later arrives as an event, whatever its moderation. |
| friend_tag_moderation | [Moderation](#rellm-Moderation) |  | The user&#39;s `User.friend_tag_moderation`. Sent in the snapshot only: it changes when the user changes it themself. |
| subscriptions | [MarketSubscription](#rellm-MarketSubscription) | repeated | The user&#39;s own subscriptions, newest first (`GET_MARKET_SUBSCRIPTIONS_REQUEST_FOR_PURCHASE`) -- each with its fulfillment chat, which is how the user and the host admins talk about it. Unread notes are counted against `notes_last_read`. |
| fulfillment_subscriptions | [MarketSubscription](#rellm-MarketSubscription) | repeated | Admins only: *every* subscription of every type and buyer, oldest first (`GET_MARKET_SUBSCRIPTIONS_REQUEST_FOR_ALL_ADMIN`), each with `admin_notes_last_read` set to the requesting Admin&#39;s own read marker. |






<a name="rellm-InboxEvent"></a>

### InboxEvent
One change to one entity of the Inbox -- see [`Inbox`](#rellm-Inbox) on how a client applies it.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| kind | [InboxEventKind](#rellm-InboxEventKind) |  |  |
| entity_id | [string](#string) |  | The changed entity&#39;s ID: the `Message.id`, the tagged post&#39;s ID (`Tag.post_id`), or the `MarketSubscription.id`. |
| message | [Message](#rellm-Message) | optional | Exactly the field `kind` names carries the entity as the user may see it *now*. If that field is unset the entity is gone (deleted, or no longer visible to the user): remove whatever the client holds under `entity_id`. |
| tag | [Tag](#rellm-Tag) | optional |  |
| subscription | [MarketSubscription](#rellm-MarketSubscription) | optional |  |
| fulfillment_subscription | [MarketSubscription](#rellm-MarketSubscription) | optional |  |






<a name="rellm-InboxFrame"></a>

### InboxFrame
One message of the [`StreamInbox`](#grpc-api-StreamInbox) stream: a snapshot, an event, or (neither field set) a heartbeat.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| cursor | [google.protobuf.Timestamp](#google-protobuf-Timestamp) |  | Everything up to this moment has been delivered. Keep the latest to resume from. |
| snapshot | [Inbox](#rellm-Inbox) | optional | The whole Inbox: replace everything held. Always the first frame unless the stream resumed. |
| event | [InboxEvent](#rellm-InboxEvent) | optional | One change to apply. |






<a name="rellm-StreamInboxRequest"></a>

### StreamInboxRequest
Request for [`StreamInbox`](#grpc-api-StreamInbox).


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| resume_from | [google.protobuf.Timestamp](#google-protobuf-Timestamp) | optional | The `InboxFrame.cursor` of the last frame the client received on a previous stream. If it is recent enough, the stream skips the snapshot and replays only the events since. Omit it for a first connection (or when the client has dropped its state). |





 


<a name="rellm-InboxEventKind"></a>

### InboxEventKind
Which part of the Inbox an [`InboxEvent`](#rellm-InboxEvent) is about.

| Name | Number | Description |
| ---- | ------ | ----------- |
| INBOX_EVENT_KIND_UNSPECIFIED | 0 | Never sent; the proto3 default. |
| INBOX_EVENT_KIND_MESSAGE | 1 | A Message arrived, or the user&#39;s read state of it changed. Set `InboxEvent.message`. |
| INBOX_EVENT_KIND_TAG | 2 | A Tag of the user changed or was removed. Set `InboxEvent.tag`. |
| INBOX_EVENT_KIND_SUBSCRIPTION | 3 | A subscription the user bought changed (a note, a renewal, a cancellation, ...). Set `InboxEvent.subscription`. |
| INBOX_EVENT_KIND_FULFILLMENT | 4 | Admins only: any subscription changed, or the Admin&#39;s own read marker did. Set `InboxEvent.fulfillment_subscription`. |


 

 

 



<a name="contact_integrations-proto"></a>
<p align="right"><a href="#top">Top</a></p>

## contact_integrations.proto



<a name="rellm-ContactIntegrationsStatus"></a>

### ContactIntegrationsStatus
A live health report for every SMS and email integration an admin has configured -- the response to
[`GetContactIntegrationsStatus`](#grpc-api-GetContactIntegrationsStatus). Everything here is
gathered *on demand* by actually calling each provider&#39;s own API (and, for email, looking up the
sending domains&#39; SPF/DKIM/DMARC DNS records), so it reflects reality right now rather than what
the admin last typed into the form -- and it&#39;s therefore slow (several outbound HTTP calls, run
in parallel), which is why it&#39;s its own RPC instead of part of
[`ServerConfiguration`](#rellm-ServerConfiguration). Contains no secrets.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| checked_at | [google.protobuf.Timestamp](#google-protobuf-Timestamp) |  | When the server gathered this report. |
| sms_providers | [ProviderStatus](#rellm-ProviderStatus) | repeated | One entry per SMS provider (Twilio/Bird/Telnyx) that is enabled or has any configuration stored, in the order the server would try them for verification codes. |
| email_providers | [ProviderStatus](#rellm-ProviderStatus) | repeated | One entry per email provider (Stalwart/Postmark/SendGrid/Mailgun) that is enabled or has any configuration stored, in the order the server would try them. |
| email_domains | [EmailDomainStatus](#rellm-EmailDomainStatus) | repeated | DNS-level email authentication (SPF/DKIM/DMARC) for each distinct domain the enabled email providers send from. Independent of which provider is used -- this is what receiving mail servers (Gmail, Outlook, ...) actually check. |






<a name="rellm-DmarcStatus"></a>

### DmarcStatus
A parsed DMARC record (`_dmarc.&lt;domain&gt;` TXT) -- RFC 7489 tags in friendly form.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| record_found | [bool](#bool) |  | Whether a `v=DMARC1` TXT record exists at `_dmarc.&lt;domain&gt;`. |
| raw_record | [string](#string) |  | The raw record, e.g. `v=DMARC1; p=reject; rua=mailto:dmarc@example.com`. Empty if none. |
| policy | [string](#string) |  | Requested handling for failing mail (`p=`): `none` (monitor only), `quarantine` or `reject`. Empty if no record. |
| subdomain_policy | [string](#string) |  | Policy for subdomains (`sp=`); empty means &#34;same as `policy`&#34;. |
| percentage | [int32](#int32) |  | Percentage of failing mail the policy applies to (`pct=`, default 100). |
| aggregate_report_uris | [string](#string) | repeated | Where aggregate reports are sent (`rua=`). |
| forensic_report_uris | [string](#string) | repeated | Where forensic reports are sent (`ruf=`). |
| dkim_alignment | [string](#string) |  | DKIM alignment (`adkim=`): `relaxed` (default) or `strict`. |
| spf_alignment | [string](#string) |  | SPF alignment (`aspf=`): `relaxed` (default) or `strict`. |
| level | [StatusLevel](#rellm-StatusLevel) |  |  |
| summary | [string](#string) |  | One friendly sentence, e.g. &#34;Enforced (reject) for 100% of failing mail.&#34; |






<a name="rellm-EmailDomainStatus"></a>

### EmailDomainStatus
Email-authentication (SPF/DKIM/DMARC) state for one sending domain, from live DNS lookups plus
whatever the providers&#39; APIs report about domain verification.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| domain | [string](#string) |  | The domain, e.g. `example.com` (the domain of the `from_address` the providers send as). |
| used_by | [string](#string) | repeated | Names of the providers (see `ProviderStatus.provider`) that send from this domain. |
| level | [StatusLevel](#rellm-StatusLevel) |  |  |
| summary | [string](#string) |  |  |
| dmarc | [DmarcStatus](#rellm-DmarcStatus) |  | The domain&#39;s parsed DMARC record. Always present; `record_found` says whether one exists. |
| checks | [StatusCheck](#rellm-StatusCheck) | repeated | SPF, DKIM, MX, ... checks -- DNS lookups plus provider-reported verification state. |






<a name="rellm-ProviderStatus"></a>

### ProviderStatus
The health of one SMS or email provider integration.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| provider | [string](#string) |  | Stable lowercase identifier: `twilio`, `bird`, `telnyx`, `postmark`, `sendgrid`, `mailgun` or `stalwart`. |
| display_name | [string](#string) |  | Human-friendly name, e.g. &#34;Twilio&#34;, &#34;SendGrid&#34;. |
| enabled | [bool](#bool) |  | Whether the admin has switched this provider on. |
| configured | [bool](#bool) |  | Whether it has all the credentials/settings it needs to attempt a send. |
| level | [StatusLevel](#rellm-StatusLevel) |  | The overall verdict: the worst `level` among `checks`, or `STATUS_LEVEL_DISABLED`. |
| summary | [string](#string) |  | A one-sentence, plain-language summary suitable for a headline, e.g. &#34;Ready to send -- 1 thing needs attention.&#34; |
| checks | [StatusCheck](#rellm-StatusCheck) | repeated | Individual pass/warn/fail checks, e.g. &#34;API credentials valid&#34;, &#34;Sender number can send SMS&#34;, &#34;Domain authenticated (DKIM &#43; SPF)&#34;. |
| metrics | [StatusMetric](#rellm-StatusMetric) | repeated | Numbers the provider reported, e.g. account balance, messages sent in the last 30 days, delivery/bounce rates. |
| dashboard_url | [string](#string) | optional | A link to this provider&#39;s own dashboard, if it has a stable one. |






<a name="rellm-StatusCheck"></a>

### StatusCheck
One pass/warn/fail line within a [`ProviderStatus`](#rellm-ProviderStatus) or
[`EmailDomainStatus`](#rellm-EmailDomainStatus).


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| name | [string](#string) |  | Short name, e.g. &#34;API credentials&#34;. |
| level | [StatusLevel](#rellm-StatusLevel) |  |  |
| detail | [string](#string) |  | What was found, e.g. &#34;Authenticated as account AC12…&#34;. |
| fix_hint | [string](#string) | optional | Optional advice for fixing a `WARNING`/`ERROR`, e.g. &#34;Add a DMARC record at _dmarc.example.com.&#34; |






<a name="rellm-StatusMetric"></a>

### StatusMetric
A single labelled number/string a provider reported, e.g. `{label: &#34;Balance&#34;, value: &#34;$12.34&#34;}`.


| Field | Type | Label | Description |
| ----- | ---- | ----- | ----------- |
| label | [string](#string) |  |  |
| value | [string](#string) |  | Already formatted for display. |
| detail | [string](#string) | optional | Optional extra context, e.g. &#34;last 30 days&#34;. |





 


<a name="rellm-StatusLevel"></a>

### StatusLevel
Overall verdict for a provider, domain, or single check. Ordered roughly from best to worst so
a UI can pick the &#34;worst&#34; of a list.

| Name | Number | Description |
| ---- | ------ | ----------- |
| STATUS_LEVEL_UNKNOWN | 0 | The check wasn&#39;t run, or the provider doesn&#39;t expose enough information to tell. |
| STATUS_LEVEL_OK | 1 | Everything looks right. |
| STATUS_LEVEL_INFO | 2 | Purely informational (e.g. an account&#39;s plan name); neither good nor bad. |
| STATUS_LEVEL_WARNING | 3 | Works, but something deserves an admin&#39;s attention (a trial account, a DMARC policy of `none`, an unregistered 10DLC campaign, a low balance, ...). |
| STATUS_LEVEL_ERROR | 4 | Broken or about to break (bad credentials, unverified sending domain, missing DKIM, ...). |
| STATUS_LEVEL_DISABLED | 5 | Not configured/enabled, so nothing to check. |


 

 

 



## Scalar Value Types

| .proto Type | Notes | C++ | Java | Python | Go | C# | PHP | Ruby |
| ----------- | ----- | --- | ---- | ------ | -- | -- | --- | ---- |
| <a name="double" /> double |  | double | double | float | float64 | double | float | Float |
| <a name="float" /> float |  | float | float | float | float32 | float | float | Float |
| <a name="int32" /> int32 | Uses variable-length encoding. Inefficient for encoding negative numbers – if your field is likely to have negative values, use sint32 instead. | int32 | int | int | int32 | int | integer | Bignum or Fixnum (as required) |
| <a name="int64" /> int64 | Uses variable-length encoding. Inefficient for encoding negative numbers – if your field is likely to have negative values, use sint64 instead. | int64 | long | int/long | int64 | long | integer/string | Bignum |
| <a name="uint32" /> uint32 | Uses variable-length encoding. | uint32 | int | int/long | uint32 | uint | integer | Bignum or Fixnum (as required) |
| <a name="uint64" /> uint64 | Uses variable-length encoding. | uint64 | long | int/long | uint64 | ulong | integer/string | Bignum or Fixnum (as required) |
| <a name="sint32" /> sint32 | Uses variable-length encoding. Signed int value. These more efficiently encode negative numbers than regular int32s. | int32 | int | int | int32 | int | integer | Bignum or Fixnum (as required) |
| <a name="sint64" /> sint64 | Uses variable-length encoding. Signed int value. These more efficiently encode negative numbers than regular int64s. | int64 | long | int/long | int64 | long | integer/string | Bignum |
| <a name="fixed32" /> fixed32 | Always four bytes. More efficient than uint32 if values are often greater than 2^28. | uint32 | int | int | uint32 | uint | integer | Bignum or Fixnum (as required) |
| <a name="fixed64" /> fixed64 | Always eight bytes. More efficient than uint64 if values are often greater than 2^56. | uint64 | long | int/long | uint64 | ulong | integer/string | Bignum |
| <a name="sfixed32" /> sfixed32 | Always four bytes. | int32 | int | int | int32 | int | integer | Bignum or Fixnum (as required) |
| <a name="sfixed64" /> sfixed64 | Always eight bytes. | int64 | long | int/long | int64 | long | integer/string | Bignum |
| <a name="bool" /> bool |  | bool | boolean | boolean | bool | bool | boolean | TrueClass/FalseClass |
| <a name="string" /> string | A string must always contain UTF-8 encoded or 7-bit ASCII text. | string | String | str/unicode | string | string | string | String (UTF-8) |
| <a name="bytes" /> bytes | May contain any arbitrary sequence of bytes. | string | ByteString | str | []byte | ByteString | string | String (ASCII-8BIT) |

