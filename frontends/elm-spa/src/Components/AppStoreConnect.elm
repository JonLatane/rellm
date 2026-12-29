module Components.AppStoreConnect exposing
    ( ProductKind(..)
    , agreementsLink
    , apiKeysLink
    , appPage
    , appStoreAppStatus
    , canCreate
    , creatableProducts
    , errorText
    , linksView
    , needsReplacing
    , notificationsHelpLink
    , productStatus
    , productsLink
    , reviewHelpLink
    , statusOf
    )

{-| What the Market's admin pages (`ServerInformationPage.MarketTab`, `MarketPage`) share about setting products up in App
Store Connect: links to the pages of it that matter, how a product stands there, and what the server's refusals mean.
(The native apps say the same in `RellmCore/Feed/AppStoreAdmin.swift` and `core/.../feed/AppStoreAdmin.kt`: keep them in step.)

The addresses under an app (`appPage`) are the ones App Store Connect itself uses today; Apple documents none of them, so if
one moves, an admin lands on App Store Connect's own "not found" page. Every link to one stands beside, or falls back to,
the plain list of apps.

-}

import Components.Market as Market
import Html exposing (Html, a, li, text, ul)
import Html.Attributes exposing (class, href, rel, target)
import Proto.Rellm exposing (AppStoreApp, AppleProductStatus, MarketProduct)
import Shared.Conversions as Conversions
import UI.Glyph as Glyph
import Url


{-| How App Store Connect files a product: under Subscriptions, or under In-App Purchases. -}
type ProductKind
    = Subscription
    | InAppPurchase


{-| A page of the app with Apple's numeric ID `appId` ("" = unknown: the list of apps). -}
appPage : String -> String -> String
appPage appId page =
    if String.isEmpty appId || not (String.all Char.isDigit appId) then
        "https://appstoreconnect.apple.com/apps"

    else
        "https://appstoreconnect.apple.com/apps/" ++ appId ++ "/distribution/" ++ page


apiKeysLink : ( String, String )
apiKeysLink =
    ( "App Store Connect API keys", "https://appstoreconnect.apple.com/access/integrations/api" )


agreementsLink : ( String, String )
agreementsLink =
    ( "Agreements with Apple (the Paid Apps Agreement has to be active)", "https://appstoreconnect.apple.com/business" )


notificationsHelpLink : ( String, String )
notificationsHelpLink =
    ( "Apple's help: server notification URLs"
    , "https://developer.apple.com/help/app-store-connect/configure-in-app-purchase-settings/enter-server-urls-for-app-store-server-notifications"
    )


reviewHelpLink : ( String, String )
reviewHelpLink =
    ( "Apple's help: submitting for review"
    , "https://developer.apple.com/help/app-store-connect/manage-submissions-to-app-review/submit-an-in-app-purchase"
    )


{-| Where the app's products of a kind are in App Store Connect. -}
productsLink : String -> ProductKind -> ( String, String )
productsLink appId kind =
    case kind of
        Subscription ->
            ( "Subscriptions in App Store Connect", appPage appId "subscriptions" )

        InAppPurchase ->
            ( "In-app purchases in App Store Connect", appPage appId "iaps" )


linksView : List ( String, String ) -> Html msg
linksView links =
    ul [ class "dns-links" ]
        (List.map
            (\( label, url ) ->
                li [] [ a [ href url, target "_blank", rel "noopener noreferrer" ] [ text (label ++ " " ++ Glyph.externalLink) ] ]
            )
            links
        )


{-| Whether an app's notifications go somewhere other than `notificationUrl`, so using it here takes them away from there. -}
needsReplacing : String -> AppStoreApp -> Bool
needsReplacing notificationUrl app =
    List.any (\url -> url /= "" && url /= notificationUrl) [ app.notificationUrl, app.sandboxNotificationUrl ]


{-| Where an app's server notifications go now, for an admin choosing one. -}
appStoreAppStatus : String -> AppStoreApp -> String
appStoreAppStatus notificationUrl app =
    if needsReplacing notificationUrl app then
        "Its notifications go to "
            ++ (if app.notificationUrl /= "" && app.notificationUrl /= notificationUrl then
                    app.notificationUrl

                else
                    app.sandboxNotificationUrl
               )

    else if app.notificationUrl == "" || app.sandboxNotificationUrl == "" then
        "Its notifications aren't set up yet"

    else
        "Its notifications come to this server"


{-| What the server last read about `product` in App Store Connect, unless it was about another App Store product ID. -}
statusOf : List AppleProductStatus -> MarketProduct -> Maybe AppleProductStatus
statusOf statuses product =
    statuses
        |> List.filter (\status -> status.marketProductId == product.id && status.appleProductId == product.appleProductId)
        |> List.head


{-| Whether "Create In App Store" has something to do for a product: it isn't there, or was left without a price. (Only a price
in US dollars can be turned into Apple's.)
-}
canCreate : List AppleProductStatus -> MarketProduct -> Bool
canCreate statuses product =
    product.currency
        == Market.usdCurrencyCode
        && (String.isEmpty product.appleProductId
                || (statusOf statuses product
                        |> Maybe.map (\status -> status.state == "" || (status.price == Nothing && status.nextPrice == Nothing))
                        |> Maybe.withDefault False
                   )
           )


{-| The products "Create All" is for: the ones on sale here that `canCreate`. -}
creatableProducts : List AppleProductStatus -> List MarketProduct -> List MarketProduct
creatableProducts statuses =
    List.filter (\product -> product.delistedAt == Nothing && canCreate statuses product)


{-| How a product stands in App Store Connect, for its admin: where it is on its way through App Review, what there is to do
about it (if anything), and its US price (nothing to say of a product that isn't there). `needsSubmitting`: Apple's page about
submitting helps.
-}
productStatus : MarketProduct -> AppleProductStatus -> { state : String, next : Maybe String, price : Maybe String, needsSubmitting : Bool }
productStatus product status =
    let
        say : String -> Maybe String -> { state : String, next : Maybe String, price : Maybe String, needsSubmitting : Bool }
        say state next =
            { state = state
            , next = next
            , price =
                if status.state == "" then
                    Nothing

                else
                    Just (statusPrice product status)
            , needsSubmitting = List.member status.state [ "MISSING_METADATA", "READY_TO_SUBMIT" ]
            }
    in
    case status.state of
        "" ->
            say "Not in App Store Connect" Nothing

        "MISSING_METADATA" ->
            say "Missing information"
                (Just
                    (if status.hasReviewScreenshot == Just False then
                        "Add a screenshot for App Review in App Store Connect, then submit it."

                     else
                        "Open it in App Store Connect to see what App Review still needs."
                    )
                )

        "READY_TO_SUBMIT" ->
            say "Ready to submit" (Just "Submit it for review in App Store Connect (an app's first one goes with a new version of the app).")

        "WAITING_FOR_REVIEW" ->
            say "Waiting for review" Nothing

        "IN_REVIEW" ->
            say "In review" Nothing

        "DEVELOPER_ACTION_NEEDED" ->
            say "Needs a change" (Just "App Review asked for something: see App Store Connect.")

        "PENDING_BINARY_APPROVAL" ->
            say "Waiting for the app's own approval" Nothing

        "APPROVED" ->
            say "Approved" Nothing

        "DEVELOPER_REMOVED_FROM_SALE" ->
            say "Removed from sale" (Just "It was taken off sale in App Store Connect.")

        "REMOVED_FROM_SALE" ->
            say "Removed from sale by Apple" (Just "See App Store Connect for the reason.")

        "REJECTED" ->
            say "Rejected" (Just "See App Store Connect for the reason.")

        other ->
            -- One Apple has added since, in its own words.
            say (sentence other) Nothing


{-| `SOME_STATE` as "Some state". -}
sentence : String -> String
sentence state =
    let
        words : String
        words =
            state |> String.toLower |> String.replace "_" " "
    in
    String.toUpper (String.left 1 words) ++ String.dropLeft 1 words


{-| The US price, and what the Market price comes to there when that is something else: Apple only sells at certain prices, so
one a little above it is as close as it gets, and one below it means the Market price has gone up since. A price that is
scheduled is the one compared.
-}
statusPrice : MarketProduct -> AppleProductStatus -> String
statusPrice product status =
    let
        dollars : Int -> String
        dollars cents =
            Market.formatAmount cents Market.usdCurrencyCode

        now : Maybe Int
        now =
            Maybe.map Conversions.int64ToInt status.price

        next : Maybe Int
        next =
            Maybe.map Conversions.int64ToInt status.nextPrice
    in
    case List.head (List.filterMap identity [ next, now ]) of
        Nothing ->
            "No US price set"

        Just price ->
            let
                shown : String
                shown =
                    (now |> Maybe.map (\cents -> dollars cents ++ " in the US") |> Maybe.withDefault "No US price yet")
                        ++ (next
                                |> Maybe.map (\cents -> ", " ++ dollars cents ++ " from " ++ Maybe.withDefault "" status.nextPriceStarts)
                                |> Maybe.withDefault ""
                           )
            in
            shown
                ++ (if product.currency /= Market.usdCurrencyCode || product.appleAmount == 0 || price == product.appleAmount then
                        ""

                    else if price < product.appleAmount then
                        ", below the Market price plus 18% (" ++ Market.formatAmount product.appleAmount product.currency ++ "): set the App Store price again"

                    else
                        " (the Market price plus 18% is " ++ Market.formatAmount product.appleAmount product.currency ++ ")"
                   )


{-| What a refusal of `SetUpAppStore`, `CreateAppleProduct` or `SyncApplePrice` means. -}
errorText : String -> String
errorText encoded =
    let
        -- gRPC percent-encodes an error's text, and the client library leaves it that way.
        err : String
        err =
            Url.percentDecode encoded |> Maybe.withDefault encoded

        meanings : List ( String, String )
        meanings =
            [ ( "app_store_connect_not_configured", "Add the App Store Connect API key on the server's Market tab (or with \"rellm deploy app_store_connect_key\") first." )
            , ( "apple_not_configured", "Connect the App Store on the server's Market tab first." )
            , ( "apple_price_needs_usd", "App Store prices are set from a US-dollar price: this product is priced in another currency." )
            , ( "app_store_product_not_found", "App Store Connect has no app or product with these identifiers." )
            , ( "app_store_product_mismatch", "App Store Connect already has a product with this ID, of another length or type. Give this product another App Store product ID (Edit), then try again." )
            , ( "app_store_app_not_found", "The API key's team has no app with this bundle ID. Choose the app on the server's Market tab." )
            , ( "app_store_notification_url_in_use", "The app's notifications go to another server." )
            , ( "app_store_needs_public_host", "Apple can't reach this server: it has no public address. Set its hosts on the CDN tab, or open this page at its public address." )
            , ( "app_store_price_unavailable", "Apple sells no price point at or above that price." )
            , ( "app_store_connect_busy", "Apple's hourly limit on requests is used up. Try again later: it goes on from where it stopped." )
            , ( "app_store_connect_unreachable", "App Store Connect couldn't be reached. Try again in a moment: it goes on from where it stopped." )
            , ( "apple_product_id_changed", "The product was edited meanwhile. Reload the page and try again." )
            , ( "app_store_connect_rejected"
              , "App Store Connect refused the request"
                    ++ rejection err
                    ++ "."
                    ++ (case rejectionReason err of
                            "" ->
                                " Check the API key's access (App Manager or Admin), that the Paid Apps Agreement is active (App Store Connect, Business, Agreements), and the product there."

                            reason ->
                                reason
                       )
              )
            ]
    in
    meanings
        |> List.filter (\( code, _ ) -> String.contains code err)
        |> List.head
        |> Maybe.map Tuple.second
        |> Maybe.withDefault err


{-| The step and status in `app_store_connect_rejected:subscription_price:409 <Apple's reason>`, as " (subscription price, 409)". -}
rejection : String -> String
rejection err =
    case rejectedDetail err |> String.words |> List.head |> Maybe.withDefault "" |> String.split ":" of
        [ _, step, status ] ->
            " (" ++ String.replace "_" " " step ++ ", " ++ status ++ ")"

        _ ->
            ""


{-| Apple's own words about a refusal, when it gave any. -}
rejectionReason : String -> String
rejectionReason err =
    case rejectedDetail err |> String.split " " |> List.drop 1 |> String.join " " |> String.trim of
        "" ->
            ""

        reason ->
            " Apple's reason: " ++ reason


rejectedDetail : String -> String
rejectedDetail err =
    err |> String.split "app_store_connect_rejected" |> List.drop 1 |> String.join "app_store_connect_rejected"
