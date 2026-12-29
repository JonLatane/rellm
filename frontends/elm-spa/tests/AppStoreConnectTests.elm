module AppStoreConnectTests exposing (suite)

import Components.AppStoreConnect as AppStoreConnect exposing (ProductKind(..))
import Expect
import Proto.Rellm exposing (defaultAppStoreApp, defaultAppleProductStatus, defaultMarketProduct, defaultMediaStorageSubscriptionDetails)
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
                    |> AppStoreConnect.creatableProducts []
                    |> List.map .id
                    |> Expect.equal [ "a" ]
        , test "a product that isn't there, or has no price, can be created (again); what is known of another ID says nothing" <|
            \_ ->
                let
                    product : Proto.Rellm.MarketProduct
                    product =
                        { defaultMarketProduct | id = "a", currency = 840, appleProductId = "org.rellm.a" }

                    status : Proto.Rellm.AppleProductStatus
                    status =
                        { defaultAppleProductStatus | marketProductId = "a", appleProductId = "org.rellm.a" }
                in
                [ []
                , [ status ]
                , [ { status | state = "MISSING_METADATA" } ]
                , [ { status | state = "APPROVED", price = Just (Conversions.int64FromInt 590) } ]
                , [ { status | appleProductId = "org.rellm.b" } ]
                ]
                    |> List.map (\statuses -> AppStoreConnect.canCreate statuses product)
                    |> Expect.equal [ False, True, True, False, False ]
        , test "a product's status says where it is, what to do, and its price beside the Market's" <|
            \_ ->
                let
                    product : Proto.Rellm.MarketProduct
                    product =
                        { defaultMarketProduct | currency = 840, appleAmount = 590 }

                    described : String -> Maybe Bool -> Maybe Int -> List (Maybe String)
                    described state screenshot price =
                        AppStoreConnect.productStatus product
                            { defaultAppleProductStatus | state = state, hasReviewScreenshot = screenshot, price = Maybe.map Conversions.int64FromInt price }
                            |> (\status -> [ Just status.state, status.next, status.price ])
                in
                [ described "" Nothing Nothing
                , described "MISSING_METADATA" (Just False) (Just 590)
                , described "MISSING_METADATA" (Just True) Nothing
                , described "APPROVED" Nothing (Just 599)
                , described "IN_REVIEW" Nothing (Just 490)
                , described "SOMETHING_NEW" Nothing (Just 590)
                ]
                    |> Expect.equal
                        [ [ Just "Not in App Store Connect", Nothing, Nothing ]
                        , [ Just "Missing information", Just "Add a screenshot for App Review in App Store Connect, then submit it.", Just "$5.90 in the US" ]
                        , [ Just "Missing information", Just "Open it in App Store Connect to see what App Review still needs.", Just "No US price set" ]
                        , [ Just "Approved", Nothing, Just "$5.99 in the US (the Market price plus 18% is $5.90)" ]
                        , [ Just "In review", Nothing, Just "$4.90 in the US, below the Market price plus 18% ($5.90): set the App Store price again" ]
                        , [ Just "Something new", Nothing, Just "$5.90 in the US" ]
                        ]
        , test "a scheduled price is told apart from today's, and is the one compared" <|
            \_ ->
                let
                    product : Proto.Rellm.MarketProduct
                    product =
                        { defaultMarketProduct | id = "a", appleProductId = "org.rellm.a", currency = 840, appleAmount = 590 }

                    scheduled : Maybe Int -> Proto.Rellm.AppleProductStatus
                    scheduled now =
                        { defaultAppleProductStatus
                            | marketProductId = "a"
                            , appleProductId = "org.rellm.a"
                            , state = "APPROVED"
                            , price = Maybe.map Conversions.int64FromInt now
                            , nextPrice = Just (Conversions.int64FromInt 590)
                            , nextPriceStarts = Just "2027-02-01"
                        }
                in
                [ Just 499, Nothing ]
                    |> List.map (\now -> ( (AppStoreConnect.productStatus product (scheduled now)).price, AppStoreConnect.canCreate [ scheduled now ] product ))
                    |> Expect.equal
                        [ ( Just "$4.99 in the US, $5.90 from 2027-02-01", False )
                        , ( Just "No US price yet, $5.90 from 2027-02-01", False )
                        ]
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
