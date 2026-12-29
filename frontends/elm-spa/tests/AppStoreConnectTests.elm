module AppStoreConnectTests exposing (suite)

import Components.AppStoreConnect as AppStoreConnect exposing (ProductKind(..))
import Expect
import Proto.Rellm exposing (defaultAppStoreApp, defaultMarketProduct, defaultMediaStorageSubscriptionDetails)
import Proto.Rellm.MarketProduct.Details as Details
import Shared.Conversions as Conversions
import Test exposing (Test, describe, test)
import Time


here : String
here =
    "https://backend.rellm.org/webhooks/apple"


suite : Test
suite =
    describe "Components.AppStoreConnect"
        [ test "links go to the app's own page once its ID is known" <|
            \_ ->
                [ AppStoreConnect.productsLink "123" Subscription, AppStoreConnect.productsLink "123" InAppPurchase, AppStoreConnect.productsLink "" Subscription ]
                    |> List.map Tuple.second
                    |> Expect.equal
                        [ "https://appstoreconnect.apple.com/apps/123/distribution/subscriptions"
                        , "https://appstoreconnect.apple.com/apps/123/distribution/iaps"
                        , "https://appstoreconnect.apple.com/apps"
                        ]
        , test "an ID that isn't Apple's kind never gets into a link" <|
            \_ -> AppStoreConnect.appPage "1/../../evil" "info" |> Expect.equal "https://appstoreconnect.apple.com/apps"
        , test "an app is only taken over knowingly" <|
            \_ ->
                [ defaultAppStoreApp
                , { defaultAppStoreApp | notificationUrl = here, sandboxNotificationUrl = here }
                , { defaultAppStoreApp | notificationUrl = here, sandboxNotificationUrl = "https://other.example/x" }
                ]
                    |> List.map (\app -> ( AppStoreConnect.needsReplacing here app, AppStoreConnect.appStoreAppStatus here app ))
                    |> Expect.equal
                        [ ( False, "Its notifications aren't set up yet" )
                        , ( False, "Its notifications come to this server" )
                        , ( True, "Its notifications go to https://other.example/x" )
                        ]
        , test "only dollar products that are on sale and not in the App Store yet are created" <|
            \_ ->
                let
                    product : Proto.Rellm.MarketProduct
                    product =
                        { defaultMarketProduct | id = "a", currency = 840, details = Just (Details.MediaStorageSubscriptionDetails defaultMediaStorageSubscriptionDetails) }
                in
                [ product
                , { product | id = "b", currency = 978 }
                , { product | id = "c", appleProductId = "org.rellm.c" }
                , { product | id = "d", delistedAt = Just (Conversions.posixToTimestamp (Time.millisToPosix 0)) }
                ]
                    |> AppStoreConnect.creatableProducts
                    |> List.map .id
                    |> Expect.equal [ "a" ]
        , test "a refusal by Apple says where it happened" <|
            \_ ->
                AppStoreConnect.errorText "app_store_connect_rejected:subscription_price:409"
                    |> String.contains "(subscription price, 409)"
                    |> Expect.equal True
        , test "a refusal gives Apple's reason, decoded" <|
            \_ ->
                AppStoreConnect.errorText "app_store_connect_rejected:subscription:409%20ENTITY_ERROR%20(/data/attributes/name):%20It's%20taken."
                    |> Expect.equal "App Store Connect refused the request (subscription, 409). Apple's reason: ENTITY_ERROR (/data/attributes/name): It's taken."
        , test "a refusal without a step can have a reason too" <|
            \_ ->
                AppStoreConnect.errorText "app_store_connect_rejected FORBIDDEN: Sign it."
                    |> Expect.equal "App Store Connect refused the request. Apple's reason: FORBIDDEN: Sign it."
        , test "a refusal without a step still reads as a sentence" <|
            \_ ->
                AppStoreConnect.errorText "app_store_connect_rejected"
                    |> String.startsWith "App Store Connect refused the request. Check"
                    |> Expect.equal True
        , test "an unknown error is shown as it is" <|
            \_ -> AppStoreConnect.errorText "something else" |> Expect.equal "something else"
        ]
