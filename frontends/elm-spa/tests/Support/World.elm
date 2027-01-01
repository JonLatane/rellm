module Support.World exposing
    ( Viewer(..)
    , account
    , accountOf
    , ada
    , admin
    , configuration
    , author
    , connection
    , days
    , element
    , event
    , eventsResponse
    , flags
    , hours
    , mainHost
    , media
    , mediaReference
    , mona
    , networks
    , now
    , occasion
    , otherHost
    , message
    , post
    , product
    , subscription
    , postsResponse
    , refused
    , serverPermissions
    , signedOut
    , timestamp
    , user
    )

{-| The small world the page tests are about: two servers (`rellm.test`, which the pages are served from, and `oak.test`),
Ada, who has an ordinary account on both, Mona, who posts and has no account here, and an admin. It is always `now`.
-}

import Browser.Dom as Dom
import Bytes.Encode
import Dict
import Grpc
import Json.Encode as Encode
import Proto.Google.Protobuf exposing (Timestamp)
import Proto.Rellm exposing (Author, MarketProduct, MarketSubscription, Message, Event, GetEventsResponse, GetPostsResponse, Media, MediaReference, Occasion, Post, ServerConfiguration, User, defaultAuthor, defaultEvent, defaultEventInfo, defaultEventSettings, defaultFeatureSettings, defaultLocation, defaultMarketSettings, defaultMarketProduct, defaultMarketSubscription, defaultMessage, defaultRellmHostingSubscriptionDetails, defaultMedia, defaultMediaReference, defaultMediaSettings, defaultMediaSize, defaultOccasion, defaultPost, defaultPostSettings, defaultServerConfiguration, defaultServerInfo, defaultUser)
import Proto.Rellm.FulfillmentStatus exposing (FulfillmentStatus)
import Proto.Rellm.MarketProduct.Details
import Proto.Rellm.MarketSubscription.Details
import Proto.Rellm.MarketSubscriptionState exposing (MarketSubscriptionState(..))
import Proto.Rellm.Moderation exposing (Moderation(..))
import Proto.Rellm.Permission exposing (Permission(..))
import Proto.Rellm.PostContext exposing (PostContext(..))
import Proto.Rellm.PurchasePeriod exposing (PurchasePeriod(..))
import Proto.Rellm.PurchaseType exposing (PurchaseType(..))
import Proto.Rellm.Visibility exposing (Visibility(..))
import Protobuf.Types.Int64 as Int64
import Shared
import Shared.AccountsPanel.RellmAccounts as RellmAccounts exposing (RellmAccount)
import Shared.AccountsPanel.RellmServers exposing (Connection)
import Shared.Conversions exposing (posixToTimestamp)
import Time


{-| Who has the app open.
-}
type Viewer
    = Guest
    | Ada
    | Admin


mainHost : String
mainHost =
    "rellm.test"


otherHost : String
otherHost =
    "oak.test"


{-| Friday, January 15, 2027, 8:00 AM UTC.
-}
now : Int
now =
    1800000000000


hours : Int -> Int
hours n =
    n * 60 * 60 * 1000


days : Int -> Int
days n =
    hours (24 * n)


{-| So many milliseconds from `now`.
-}
timestamp : Int -> Timestamp
timestamp offset =
    posixToTimestamp (Time.millisToPosix (now + offset))


connection : String -> Connection
connection host =
    { frontendHost = host, backendHost = host, port_ = 443, tls = True }


configuration : String -> ServerConfiguration
configuration host =
    { defaultServerConfiguration
        | serverInfo =
            Just
                { defaultServerInfo
                    | name =
                        Just
                            (if host == mainHost then
                                "Rellm Test"

                             else
                                "Oak City"
                            )
                    , description = Just ("All about " ++ host)
                    , privacyPolicy = Just "We sell nothing."
                    , mediaPolicy = Just "Your own work only."
                }
        , anonymousUserPermissions = [ VIEWPOSTS, VIEWEVENTS, VIEWUSERS, VIEWMEDIA ]
        , defaultUserPermissions = serverPermissions
        , basicUserPermissions = serverPermissions
        , peopleSettings = Just { defaultFeatureSettings | visible = True, defaultModeration = UNMODERATED, defaultVisibility = SERVERPUBLIC }
        , groupSettings = Just { defaultFeatureSettings | visible = True }
        , postSettings = Just { defaultPostSettings | visible = True, enableReplies = Just True }
        , eventSettings = Just { defaultEventSettings | visible = True, enableReplies = Just True }
        , mediaSettings = Just { defaultMediaSettings | visible = True }
        , marketSettings = Just { defaultMarketSettings | enabled = True, stripeConfigured = True }
    }


{-| What an ordinary account may do.
-}
serverPermissions : List Permission
serverPermissions =
    [ VIEWUSERS, FOLLOWUSERS, PUBLISHUSERSLOCALLY, PUBLISHUSERSGLOBALLY, VIEWPOSTS, CREATEPOSTS, REPLYTOPOSTS, PUBLISHPOSTSLOCALLY, PUBLISHPOSTSGLOBALLY, VIEWEVENTS, CREATEEVENTS, PUBLISHEVENTSLOCALLY, PUBLISHEVENTSGLOBALLY, RSVPTOEVENTS, VIEWMEDIA, CREATEMEDIA, PUBLISHMEDIALOCALLY, PUBLISHMEDIAGLOBALLY, READPERSONALMESSAGES, CREATEAIPROVIDERS, SYNCEVENTSFROMICS, SYNCPOSTSFROMRSS, SYNCPOSTSTOMASTODON, SYNCPOSTSTOBLUESKY ]


user : String -> String -> User
user id username =
    { defaultUser
        | id = id
        , username = username
        , realName = String.toUpper (String.left 1 username) ++ String.dropLeft 1 username ++ " Example"
        , bio = "Hello from " ++ username
        , permissions = serverPermissions
        , visibility = GLOBALPUBLIC
        , moderation = APPROVED
        , defaultFollowModeration = UNMODERATED
        , friendTagModeration = UNMODERATED
        , hasPassword = True
        , followerCount = Just 3
        , followingCount = Just 2
        , friendCount = Just 1
        , postCount = Just 4
        , eventCount = Just 5
        , createdAt = Just (timestamp (days -100))
        , updatedAt = Just (timestamp (days -50))
    }


ada : User
ada =
    user "ada1" "ada"


mona : User
mona =
    user "mona1" "mona"


admin : User
admin =
    let
        plain : User
        plain =
            user "admin1" "boss"
    in
    { plain | permissions = ADMIN :: serverPermissions }


author : User -> Author
author { id, username, realName, permissions } =
    { defaultAuthor | userId = id, username = Just username, realName = Just realName, permissions = permissions }


{-| The stored account of `viewer` on `host`, signed in and switched on. A guest has none.
-}
account : Viewer -> String -> Maybe RellmAccount
account viewer host =
    case viewer of
        Guest ->
            Nothing

        Ada ->
            Just (accountOf ada host)

        Admin ->
            Just (accountOf admin host)


accountOf : User -> String -> RellmAccount
accountOf { id, username, realName, permissions } host =
    { server = host
    , userId = id
    , username = username
    , refreshToken = { token = "refresh-" ++ id, expiresAt = Nothing }
    , accessToken = { token = "access-" ++ id, expiresAt = Just (Time.millisToPosix (now + hours 1)) }
    , enabled = True
    , avatarMediaId = Nothing
    , permissions = permissions
    , realName = realName
    , needsPassword = False
    , sortOrder =
        if host == mainHost then
            0

        else
            1
    , syncDestinations = []
    , syncSources = []
    , aiModels = []
    , marketSubscriptions = []
    , mediaStorageBytesUsed = 1024 * 1024
    , mediaStorageLimitBytes = Just (1024 * 1024 * 1024)
    , phone = Nothing
    , email = Nothing
    , hasPassword = True
    }


{-| What the page finds in the browser's storage: both servers, and the viewer's account on each; `more` is anything else.
-}
flags : Viewer -> List ( String, Encode.Value ) -> Shared.Flags
flags viewer more =
    let
        server : Int -> String -> Encode.Value
        server sortOrder host =
            Encode.object [ ( "frontendHost", Encode.string host ), ( "enabled", Encode.bool True ), ( "sortOrder", Encode.int sortOrder ) ]
    in
    [ ( "state"
      , Encode.object
            [ ( "accounts", Encode.list RellmAccounts.encodeRellmAccount (List.filterMap (account viewer) [ mainHost, otherHost ]) )
            , ( "servers", Encode.list identity [ server 0 mainHost, server 1 otherHost ] )
            ]
      )
    , ( "timeZoneAbbreviation", Encode.string "UTC" )
    , ( "federatedAuthAvailable", Encode.bool True )
    ]
        ++ more
        |> Encode.object


post : String -> User -> String -> Post
post id by title =
    { defaultPost
        | id = id
        , author = Just (author by)
        , title = Just title
        , content = Just ("The text of " ++ title)
        , context = POST
        , visibility = GLOBALPUBLIC
        , moderation = UNMODERATED
        , shareable = True
        , createdAt = Just (timestamp (hours -5))
        , publishedAt = Just (timestamp (hours -5))
        , lastActivityAt = Just (timestamp (hours -4))
        , unauthenticatedStarCount = Int64.fromInts 0 2
    }


{-| A message in the conversation `group`, `hoursAgo`, between its sender and these others.
-}
message : String -> String -> User -> List User -> Int -> String -> Message
message id group sender others hoursAgo text =
    { defaultMessage
        | id = id
        , sender = Just (author sender)
        , messagingGroup = Just { id = group, members = List.map author (sender :: others), createdAt = Just (timestamp (days -9)) }
        , bodyText = text
        , createdAt = Just (timestamp (hours -hoursAgo))
    }


{-| A hosted server to buy, at $25 a month.
-}
product : String -> MarketProduct
product id =
    { defaultMarketProduct
        | id = id
        , type_ = PURCHASETYPERELLMHOSTING
        , period = PURCHASEPERIODMONTHLY
        , amount = 2500
        , currency = 840
        , details = Just (Proto.Rellm.MarketProduct.Details.RellmHostingSubscriptionDetails { defaultRellmHostingSubscriptionDetails | additionalDescription = "A small server of your own" })
        , createdAt = Just (timestamp (days -60))
    }


{-| A server hosted for `buyer`, with what was written about it, oldest first: who, hours ago, and what.
-}
subscription : String -> User -> FulfillmentStatus -> List ( User, Int, String ) -> MarketSubscription
subscription id buyer status notes =
    { defaultMarketSubscription
        | id = id
        , buyer = Just (author buyer)
        , type_ = PURCHASETYPERELLMHOSTING
        , period = PURCHASEPERIODMONTHLY
        , amount = 2500
        , currency = 840
        , state = SUBSCRIPTIONACTIVE
        , createdAt = Just (timestamp (days -20))
        , renewsAt = Just (timestamp (days 10))
        , details =
            Just
                (Proto.Rellm.MarketSubscription.Details.RellmHostingSubscriptionDetails
                    { defaultRellmHostingSubscriptionDetails
                        | domain = id ++ ".example"
                        , contactEmail = "owner@example.test"
                        , fulfillmentStatus = status
                        , fulfillmentNotes =
                            List.map
                                (\( writer, hoursAgo, note ) ->
                                    { userId = writer.id, note = note, fulfillmentStatus = status, createdAt = Just (timestamp (hours -hoursAgo)) }
                                )
                                notes
                    }
                )
    }


postsResponse : List Post -> GetPostsResponse
postsResponse posts =
    { posts = posts, hasNextPage = Just False }


{-| A date of `eventId` starting so many milliseconds from now, for two hours. Its own post is named after the date.
-}
occasion : String -> String -> Int -> Occasion
occasion eventId postId startsIn =
    { defaultOccasion
        | eventId = eventId
        , post = Just { defaultPost | id = postId, context = OCCASION, visibility = GLOBALPUBLIC }
        , startsAt = Just (timestamp startsIn)
        , endsAt = Just (timestamp (startsIn + hours 2))
        , location = Just { defaultLocation | uniformlyFormattedAddress = "1 Main St, Durham" }
    }


event : String -> User -> String -> List Int -> Event
event id by title starts =
    let
        plain : Post
        plain =
            post id by title
    in
    { defaultEvent
        | post = Just { plain | context = EVENT }
        , info = Just { defaultEventInfo | allowsRsvps = Just True, allowsAnonymousRsvps = Just True }
        , occasions = List.indexedMap (\index startsIn -> occasion id (id ++ "-" ++ String.fromInt index) startsIn) starts
        , occasionCount = Int64.fromInts 0 (List.length starts)
    }


eventsResponse : List Event -> GetEventsResponse
eventsResponse events =
    { events = events, hasNextPage = Just False }


{-| What the browser also keeps when the viewer has connected their Bluesky (`ada.sky.test`) and Mastodon (`ada@masto.test`) accounts.
-}
networks : List ( String, Encode.Value )
networks =
    [ ( "blueskyAccounts"
      , Encode.object
            [ ( "accounts"
              , Encode.list identity
                    [ Encode.object
                        [ ( "handle", Encode.string "ada.sky.test" )
                        , ( "accessToken", Encode.string "sky-access" )
                        , ( "refreshToken", Encode.string "sky-refresh" )
                        , ( "enabled", Encode.bool True )
                        , ( "displayName", Encode.string "Ada of the Sky" )
                        , ( "sortOrder", Encode.int 2 )
                        , ( "pdsHost", Encode.string "pds.sky.test" )
                        ]
                    ]
              )
            , ( "appViews", Encode.list identity [] )
            ]
      )
    , ( "mastodonAccountsAndServers"
      , Encode.object
            [ ( "accounts"
              , Encode.list identity
                    [ Encode.object
                        [ ( "instanceHost", Encode.string "masto.test" )
                        , ( "accessToken", Encode.string "masto-access" )
                        , ( "clientId", Encode.string "client" )
                        , ( "username", Encode.string "ada" )
                        , ( "sortOrder", Encode.int 3 )
                        ]
                    ]
              )
            , ( "browsedInstances"
              , Encode.list identity
                    [ Encode.object
                        [ ( "host", Encode.string "toot.test" ), ( "enabled", Encode.bool True ), ( "displayName", Encode.string "Toot Town" ), ( "sortOrder", Encode.int 4 ) ]
                    ]
              )
            ]
      )
    ]


{-| A file of `by`'s, e.g. `media "m1" ada "image/png"`.
-}
media : String -> User -> String -> Media
media id by contentType =
    { defaultMedia
        | id = id
        , author = Just (author by)
        , name = Just ("File " ++ id)
        , visibility = GLOBALPUBLIC
        , moderation = UNMODERATED
        , processed = True
        , createdAt = Just (timestamp (hours -3))
        , updatedAt = Just (timestamp (hours -3))
        , sizes = [ { defaultMediaSize | contentType = contentType, sizeBytes = Int64.fromInts 0 2048, aspectRatio = Just 1.5 } ]
    }


mediaReference : Media -> MediaReference
mediaReference { id, name, sizes, visibility } =
    { defaultMediaReference | id = id, name = name, sizes = sizes, visibility = visibility }


{-| Where something is on screen: a 100 x 40 box starting at `x`.
-}
element : Float -> Dom.Element
element x =
    { scene = { width = 1000, height = 2000 }
    , viewport = { x = 0, y = 0, width = 1000, height = 800 }
    , element = { x = x, y = 100, width = 100, height = 40 }
    }


{-| A server's refusal, with the code it gives.
-}
refused : String -> Grpc.Error
refused code =
    Grpc.BadStatus
        { metadata = { url = "", statusCode = 200, statusText = "", headers = Dict.empty }
        , response = Bytes.Encode.encode (Bytes.Encode.sequence [])
        , errMessage = code
        , status = Grpc.InvalidArgument
        }


{-| The answer to a session that has ended (signed out elsewhere, or its password reset).
-}
signedOut : Grpc.Error
signedOut =
    case refused "not_authorized" of
        Grpc.BadStatus reply ->
            Grpc.BadStatus { reply | status = Grpc.Unauthenticated }

        other ->
            other
