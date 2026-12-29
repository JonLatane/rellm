module Components.AppStoreConnect exposing
    ( ProductKind(..)
    , agreementsLink
    , apiKeysLink
    , appPage
    , appStoreAppStatus
    , creatableProducts
    , errorText
    , linksView
    , needsReplacing
    , notificationsHelpLink
    , productsLink
    , reviewHelpLink
    )

{-| What the Market's admin pages (`ServerInformationPage.MarketTab`, `MarketPage`) share about setting products up in App
Store Connect: links to the pages of it that matter, and what the server's refusals mean.

The addresses under an app (`appPage`) are the ones App Store Connect itself uses today; Apple documents none of them, so if
one moves, an admin lands on App Store Connect's own "not found" page. Every link to one stands beside, or falls back to,
the plain list of apps.

-}

import Html exposing (Html, a, li, text, ul)
import Html.Attributes exposing (class, href, rel, target)
import Proto.Rellm exposing (AppStoreApp, MarketProduct)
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


{-| The products an admin can have created in the App Store: on sale, priced in US dollars, and not there yet. -}
creatableProducts : List MarketProduct -> List MarketProduct
creatableProducts =
    List.filter (\product -> String.isEmpty product.appleProductId && product.currency == 840 && product.delistedAt == Nothing)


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
