module MarketPagesTests exposing (suite)

{-| The Market as a buyer and as an admin sees it, one product's page, and the admins' page of hosting orders.
-}

import Components.Pages.MarketFulfillmentPage as Fulfillment
import Components.Pages.MarketPage as MarketPage exposing (Msg(..))
import Components.Pages.ProductPage as ProductPage
import Expect
import Gen.Msg
import Html.Attributes as Attributes
import Pages.Market
import Proto.Rellm exposing (MarketProduct, MarketSubscription, ServerConfiguration, defaultAIGrantSubscriptionDetails, defaultAIModel, defaultAIProvider, defaultAppleConfig, defaultAppleProductStatus, defaultCreateAppleProductResponse, defaultMakeMarketPurchaseResponse, defaultMarketPayment, defaultMarketPurchase, defaultMarketRefund, defaultMarketSettings, defaultMediaStorageSubscriptionDetails, defaultPermissionsAccessSubscriptionDetails, defaultRellmHostingSubscriptionDetails, defaultSyncApplePriceResponse, wrapMarketPurchase)
import Proto.Rellm.FulfillmentStatus exposing (FulfillmentStatus(..))
import Proto.Rellm.MarketProduct.Details as Details
import Proto.Rellm.PurchasePeriod exposing (PurchasePeriod(..))
import Proto.Rellm.PurchaseType exposing (PurchaseType(..))
import Protobuf.Types.Int64 as Int64
import Support.App as App exposing (App)
import Support.World as World exposing (Viewer(..))
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector exposing (Selector)


suite : Test
suite =
    describe "The Market"
        [ describe "products" productTests
        , describe "buying" buyingTests
        , describe "an admin's products" adminTests
        , describe "an admin's form" formTests
        , describe "in the App Store" appleTests
        , describe "one product's page" onePageTests
        , describe "hosting orders" orderTests
        ]



-- THE MARKET PAGE


send : MarketPage.Msg -> App -> App
send =
    Pages.Market.InstanceMsg World.mainHost >> Gen.Msg.Market >> App.page


me : Viewer -> Maybe String
me viewer =
    case viewer of
        Guest ->
            Nothing

        Ada ->
            Just World.ada.id

        Admin ->
            Just World.admin.id


withProducts : Viewer -> List MarketProduct -> App -> App
withProducts viewer products =
    send (GotProductsResult (me viewer) (Ok ( Nothing, { marketProducts = products } )))


market : Viewer -> List MarketProduct -> App
market viewer products =
    App.open viewer "/market" |> withProducts viewer products


{-| A server whose Market has these settings.
-}
marketWith : (Proto.Rellm.MarketSettings -> Proto.Rellm.MarketSettings) -> ServerConfiguration -> ServerConfiguration
marketWith change configuration =
    { configuration | marketSettings = Just (change { defaultMarketSettings | enabled = True, stripeConfigured = True }) }


hosting : MarketProduct
hosting =
    World.product "host1"


storage : MarketProduct
storage =
    { hosting
        | id = "store1"
        , type_ = PURCHASETYPEMEDIASTORAGE
        , amount = 500
        , details = Just (Details.MediaStorageSubscriptionDetails { defaultMediaStorageSubscriptionDetails | allocationBytes = Int64.fromInts 1 0 })
    }


{-| The card of a product costing this much.
-}
card : String -> App.Area
card price =
    App.within [ Selector.class "market-tier", Selector.containing [ Selector.text price ] ]


placeholder : String -> List Selector
placeholder words =
    [ Selector.attribute (Attributes.placeholder words) ]


productTests : List Test
productTests =
    [ test "load first" <|
        \_ -> App.open Ada "/market" |> App.shows [ "Market", "Loading products…" ]
    , test "are listed by what they are, with their price" <|
        \_ -> market Ada [ hosting, storage ] |> Expect.all [ App.shows [ "Media Storage", "$5/mo", "4GB Media Storage", "Rellm Hosting", "$25/mo" ], App.hides [ "AI Access", "+ New Product" ] ]
    , test "link to their own page" <|
        \_ -> market Ada [ storage ] |> App.sees [ Selector.attribute (Attributes.href "/market/product/store1") ]
    , test "come monthly first, then yearly, then one-time" <|
        \_ ->
            market Ada [ { storage | id = "s3", period = PURCHASEPERIODINDEFINITE }, { storage | id = "s2", period = PURCHASEPERIODANNUAL, amount = 100 }, storage ]
                |> order [ "$5/mo", "$1/yr", "$5" ]
    , test "say how many are left, or that they are sold out" <|
        \_ ->
            market Ada [ { storage | availableCount = 5, soldCount = 2 }, { hosting | availableCount = 1, soldCount = 1 } ]
                |> Expect.all [ (card "$5/mo").shows [ "3", "Buy" ], (card "$25/mo").shows [ "Sold Out" ], (card "$25/mo").lacks [ Selector.tag "button" ] ]
    , test "no longer sold are for admins only" <|
        \_ ->
            Expect.all
                [ \_ -> market Ada [ { storage | delistedAt = Just (World.timestamp 0) } ] |> App.hides [ "$5/mo" ]
                , \_ -> market Admin [ { storage | delistedAt = Just (World.timestamp 0) } ] |> (card "$5/mo").shows [ "Delisted", "Relist" ]
                ]
                ()
    , test "that can't be read say why, and can be asked for again" <|
        \_ ->
            App.open Ada "/market"
                |> send (GotProductsResult (me Ada) (Err (World.refused "closed for lunch")))
                |> Expect.all [ App.shows [ "Couldn't load products: closed for lunch" ], App.clickText "Retry" >> App.shows [ "Loading products…" ] ]
    , test "read as someone else are not shown" <|
        \_ -> App.open Ada "/market" |> withProducts Guest [ storage ] |> App.hides [ "$5/mo" ]
    , test "of permissions name each of them" <|
        \_ ->
            market Ada [ { storage | type_ = PURCHASETYPEPERMISSIONSACCESS, details = Just (Details.PermissionsAccessSubscriptionDetails { defaultPermissionsAccessSubscriptionDetails | name = "Writers' Club", permissions = List.take 1 World.serverPermissions }) } ]
                |> Expect.all [ App.shows [ "Extra Features", "Writers' Club" ], App.sees [ Selector.class "permission-badge" ] ]
    ]


order : List String -> App -> Expect.Expectation
order prices =
    App.onMain
        (Query.findAll [ Selector.class "market-tier-price" ]
            >> Expect.all (List.indexedMap (\index price -> Query.index index >> Query.has [ Selector.exactText price ]) prices)
        )


buyingTests : List Test
buyingTests =
    let
        bought : Proto.Rellm.MakeMarketPurchaseResponse -> App -> App
        bought response =
            send (GotPurchaseResult (me Ada) "store1" (Ok ( Nothing, response )))

        ada : App.Setup
        ada =
            App.setup Ada
    in
    [ test "starts a checkout" <|
        \_ -> market Ada [ storage ] |> App.clickText "Buy" |> App.shows [ "Starting checkout…" ]
    , test "says why it couldn't" <|
        \_ -> market Ada [ storage ] |> App.clickText "Buy" |> send (GotPurchaseResult (me Ada) "store1" (Err (World.refused "already_subscribed"))) |> App.shows [ "already_subscribed", "Buy" ]
    , test "takes up a subscription that was canceled but paid for" <|
        \_ ->
            market Ada [ storage ]
                |> App.clickText "Buy"
                |> bought { defaultMakeMarketPurchaseResponse | resumedSubscription = Just (World.subscription "s1" World.ada FULFILLMENTSTATUSFULFILLED []) }
                |> App.shows [ "Subscription resumed", "nothing was charged" ]
    , test "ends the wait when the checkout is ready" <|
        \_ -> market Ada [ storage ] |> App.clickText "Buy" |> bought { defaultMakeMarketPurchaseResponse | checkoutUrl = "https://pay.test/1" } |> App.hides [ "Starting checkout…" ]
    , test "of hosting asks where and for whom" <|
        \_ ->
            market Ada [ hosting ]
                |> App.type_ "ada.example" (placeholder "Domain (e.g. myband.rellm.org)")
                |> App.type_ "ada@example.test" (placeholder "Contact Email")
                |> App.type_ "Soon, please" (placeholder "Additional Information")
                |> Expect.all (List.map (\typed -> App.sees [ Selector.attribute (Attributes.value typed) ]) [ "ada.example", "ada@example.test", "Soon, please" ])
    , test "takes an account" <|
        \_ -> market Guest [ storage ] |> Expect.all [ App.shows [ "Create Account or Login to proceed." ], App.hides [ "Buy" ], App.clickText "Login" >> App.sees [ Selector.classes [ "accounts-panel", "is-open" ] ] ]
    , test "isn't possible where the Market is closed, or can't take money" <|
        \_ ->
            [ ( \settings -> { settings | enabled = False }, "Market is not currently open." ), ( \settings -> { settings | stripeConfigured = False }, "Stripe is not configured." ) ]
                |> List.map (\( change, message ) -> \_ -> App.openWith { ada | configure = marketWith change } "/market" |> withProducts Ada [ storage ] |> App.shows [ message ])
                |> (\checks -> Expect.all checks ())
    ]


adminTests : List Test
adminTests =
    let
        editing : App
        editing =
            market Admin [ storage ] |> App.clickText "Edit"
    in
    [ test "include the kinds that have none yet" <|
        \_ -> market Admin [] |> App.shows [ "You have not added any products of this type yet.", "AI Access", "Rellm Hosting Fulfillment", "+ New Product" ]
    , test "are edited in place" <|
        \_ ->
            editing
                |> tier.type_ "700" (placeholder "Amount (in cents -- e.g. 500 = $5.00)")
                |> Expect.all
                    [ tier.sees [ Selector.attribute (Attributes.value "700") ]
                    , tier.clickText "Cancel" >> App.shows [ "$5/mo", "Edit" ]
                    , tier.clickText "Save" >> send (GotRowEditResult "store1" (Ok ( Nothing, { storage | amount = 700 } ))) >> Expect.all [ App.shows [ "$7/mo", "Edit" ], App.hides [ "$5/mo" ] ]
                    , tier.clickText "Save" >> send (GotRowEditResult "store1" (Err (World.refused "too cheap"))) >> tier.shows [ "too cheap", "Save" ]
                    ]
    , test "of every kind open with what they are" <|
        \_ ->
            [ ( "AI access"
              , { storage | type_ = PURCHASETYPEAIGRANTS, availableCount = 4, details = Just (Details.AiGrantSubscriptionDetails { defaultAIGrantSubscriptionDetails | aiProviderId = "ai1", modelNames = [ "small" ], tokens = Int64.fromInts 0 9000 }) }
              , [ "9000", "4" ]
              )
            , ( "hosting"
              , { storage | type_ = PURCHASETYPERELLMHOSTING, details = Just (Details.RellmHostingSubscriptionDetails { defaultRellmHostingSubscriptionDetails | dbSizeBytes = Int64.fromInts 1 0, objectStorageSizeBytes = Int64.fromInts 2 0, additionalDescription = "With backups" }) }
              , [ "4", "8", "With backups" ]
              )
            , ( "permissions"
              , { storage | type_ = PURCHASETYPEPERMISSIONSACCESS, details = Just (Details.PermissionsAccessSubscriptionDetails { defaultPermissionsAccessSubscriptionDetails | name = "Plus", description = "More to do" }) }
              , [ "Plus", "More to do" ]
              )
            , ( "storage", storage, [ "4", "500" ] )
            ]
                |> List.map
                    (\( _, product, values ) ->
                        \_ ->
                            market Admin [ product ]
                                |> App.clickText "Edit"
                                |> send (GotAIProvidersResult (me Admin) (Ok ( Nothing, { providers = [ { defaultAIProvider | id = "ai1" } ], aiModels = [] } )))
                                |> Expect.all (List.map (\value -> tier.sees [ Selector.attribute (Attributes.value value) ]) values)
                    )
                |> (\checks -> Expect.all checks ())
    , test "are taken off sale, and put back" <|
        \_ ->
            market Admin [ storage ]
                |> App.clickText "Delist"
                |> send (GotRowEditResult "store1" (Ok ( Nothing, { storage | delistedAt = Just (World.timestamp 0) } )))
                |> Expect.all [ App.shows [ "Delisted", "Relist" ], App.clickText "Relist" >> send (GotRowEditResult "store1" (Ok ( Nothing, storage ))) >> App.hides [ "Delisted" ] ]
    ]


{-| The product being edited.
-}
tier : App.Area
tier =
    App.within [ Selector.class "market-tier-row" ]


{-| The form for a new product.
-}
form : App.Area
form =
    App.within [ Selector.class "market-add-product-panel" ]


{-| The selector that offers this.
-}
choice : String -> List Selector
choice words =
    [ Selector.tag "select", Selector.containing [ Selector.text words ] ]


formTests : List Test
formTests =
    let
        adding : App
        adding =
            market Admin [] |> App.clickText "+ New Product"

        ofType : String -> App
        ofType kind =
            adding |> send (AddFormTypeChanged kind)
    in
    [ test "opens and closes" <|
        \_ ->
            adding
                |> Expect.all
                    [ App.sees [ Selector.classes [ "market-add-product-panel", "is-open" ] ]
                    , form.clickText "Cancel" >> App.sees [ Selector.classes [ "market-add-product-panel", "is-closed" ] ]
                    , App.clickText "+ New Product" >> App.sees [ Selector.classes [ "market-add-product-panel", "is-closed" ] ]
                    ]
    , describe "asks what its kind needs"
        ([ ( "SUBDOMAIN", "A subdomain has no settings of its own" )
         , ( "PERMISSIONS_ACCESS", "Add Permission" )
         ]
            |> List.map (\( kind, words ) -> test kind <| \_ -> ofType kind |> form.shows [ words ])
        )
    , test "asks for the sizes of storage and hosting" <|
        \_ ->
            Expect.all
                [ \_ -> ofType "MEDIA_STORAGE" |> form.type_ "4" (placeholder "Storage Allocation") |> form.sees [ Selector.attribute (Attributes.value "4") ]
                , \_ -> ofType "RELLM_HOSTING" |> Expect.all [ form.sees (placeholder "Database Size"), form.sees (placeholder "Object Storage Size") ]
                ]
                ()
    , test "adds the product" <|
        \_ ->
            adding
                |> form.type_ "500" (placeholder "Amount (in cents -- e.g. 500 = $5.00)")
                |> send (AddFormPeriodChanged "ANNUAL")
                |> form.clickText "Create"
                |> send (GotAddProductResult (Ok ( Nothing, { storage | period = PURCHASEPERIODANNUAL } )))
                |> Expect.all [ App.shows [ "$5/yr" ], App.sees [ Selector.classes [ "market-add-product-panel", "is-closed" ] ] ]
    , test "says why it couldn't, and stays open" <|
        \_ -> adding |> form.clickText "Create" |> send (GotAddProductResult (Err (World.refused "amount_invalid"))) |> form.shows [ "amount_invalid" ]
    , test "says what to charge in the App Store, which keeps its share" <|
        \_ ->
            adding
                |> form.type_ "1000" (placeholder "Amount (in cents -- e.g. 500 = $5.00)")
                |> Expect.all
                    [ form.hides [ "18% above" ]
                    , form.type_ "test.storage" (placeholder "App Store product ID (blank = not sold there yet)") >> form.shows [ "Set the App Store price to $11.80 (18% above $10" ]
                    ]
    , test "builds a bundle of permissions" <|
        \_ ->
            ofType "PERMISSIONS_ACCESS"
                |> form.type_ "Create Posts" (choice "Create Posts")
                |> form.clickText "Add Permission"
                |> Expect.all
                    [ form.sees [ Selector.class "permission-badge", Selector.containing [ Selector.text "Create Posts" ] ]
                    , form.click [ Selector.attribute (Attributes.title "Remove Create Posts") ] >> form.lacks [ Selector.class "permission-badge" ]
                    ]
    , test "offers the models of the admin's own AI providers" <|
        \_ ->
            let
                provider : Proto.Rellm.AIProvider
                provider =
                    { defaultAIProvider | id = "ai1", name = "Ada's Engine" }

                loaded : App
                loaded =
                    ofType "AI_GRANTS" |> send (GotAIProvidersResult (me Admin) (Ok ( Nothing, { providers = [ provider ], aiModels = [ { defaultAIModel | modelName = "engine-1", provider = Just provider } ] } )))
            in
            Expect.all
                [ \_ -> ofType "AI_GRANTS" |> form.shows [ "Loading your AI providers…" ]
                , \_ -> ofType "AI_GRANTS" |> send (GotAIProvidersResult (me Admin) (Err (World.refused "no"))) |> form.shows [ "Couldn't load AI providers: no" ]
                , \_ -> ofType "AI_GRANTS" |> send (GotAIProvidersResult (me Admin) (Ok ( Nothing, { providers = [], aiModels = [] } ))) |> form.shows [ "You have no AI providers configured yet" ]
                , \_ -> loaded |> Expect.all [ form.shows [ "Ada's Engine" ], form.hides [ "engine-1" ], form.type_ "ai1" (choice "Select an AI Provider") >> form.shows [ "engine-1" ] ]
                , \_ -> loaded |> form.type_ "ai1" (choice "Select an AI Provider") |> form.click [ Selector.attribute (Attributes.type_ "checkbox") ] |> form.sees [ Selector.attribute (Attributes.type_ "checkbox"), Selector.checked True ]
                ]
                ()
    ]


appleTests : List Test
appleTests =
    let
        admin : App.Setup
        admin =
            App.setup Admin

        selling : List MarketProduct -> App
        selling products =
            App.openWith { admin | configure = marketWith (\settings -> { settings | appleConfigured = True, appleConfig = Just { defaultAppleConfig | appleEnabled = True, appleBundleId = "test.rellm", appleAppId = "123" } }) } "/market"
                |> withProducts Admin products

        listed : MarketProduct
        listed =
            { storage | appleProductId = "test.rellm.store1" }

        statuses : List Proto.Rellm.AppleProductStatus -> App -> App
        statuses answer app =
            List.foldl (\request -> send (GotAppleStatuses request (Ok ( Nothing, { statuses = answer } )))) app (List.range 0 6)
    in
    [ test "can't be created before the App Store is set up" <|
        \_ -> market Admin [ storage ] |> App.hides [ "Create In App Store" ]
    , test "are created there, which gives them an ID" <|
        \_ ->
            selling [ storage ]
                |> App.clickText "Create In App Store"
                |> Expect.all
                    [ App.shows [ "Creating In App Store…" ]
                    , send (GotCreatedAppleProduct "store1" (Ok ( Nothing, { defaultCreateAppleProductResponse | marketProduct = Just listed } ))) >> App.shows [ "Created in the App Store.", "Set App Store Price" ]
                    , send (GotCreatedAppleProduct "store1" (Ok ( Nothing, { defaultCreateAppleProductResponse | marketProduct = Just listed, alreadyExisted = True } ))) >> App.shows [ "It was in the App Store already; anything missing was added." ]
                    , send (GotCreatedAppleProduct "store1" (Err (World.refused "app_store_connect_not_configured"))) >> App.sees [ Selector.class "market-apple-price-error" ]
                    ]
    , test "are created one after the other, until one fails" <|
        \_ ->
            selling [ storage, hosting ]
                |> App.clickText "Create All 2 In App Store"
                |> Expect.all
                    [ App.shows [ "(2 to go)" ]
                    , send (GotCreatedAppleProduct "store1" (Ok ( Nothing, { defaultCreateAppleProductResponse | marketProduct = Just listed } ))) >> App.shows [ "Created in the App Store.", "Creating In App Store…" ]
                    , send (GotCreatedAppleProduct "store1" (Err (World.refused "no"))) >> App.hides [ "Creating In App Store…" ]
                    ]
    , test "have their price set there" <|
        \_ ->
            selling [ listed ]
                |> App.clickText "Set App Store Price"
                |> Expect.all
                    [ App.shows [ "Setting App Store Price…" ]
                    , send (GotApplePriceSync "store1" (Ok ( Nothing, { defaultSyncApplePriceResponse | price = Int64.fromInts 0 599, requestedPrice = Int64.fromInts 0 590, existingSubscribersKeepPrice = True } )))
                        >> App.shows [ "Set to $5.99 in the US App Store (the closest price Apple sells above $5.90). People already subscribed keep their price." ]
                    , send (GotApplePriceSync "store1" (Ok ( Nothing, { defaultSyncApplePriceResponse | price = Int64.fromInts 0 590, requestedPrice = Int64.fromInts 0 590 } )))
                        >> App.shows [ "Set to $5.90 in the US App Store." ]
                    , send (GotApplePriceSync "store1" (Err (World.refused "app_store_product_not_found"))) >> App.shows [ "Create In App Store" ]
                    ]
    , test "say how they stand there" <|
        \_ ->
            selling [ listed ]
                |> Expect.all
                    [ App.shows [ "Asking App Store Connect…" ]
                    , statuses [ { defaultAppleProductStatus | marketProductId = "store1", appleProductId = "test.rellm.store1", state = "READY_TO_SUBMIT" } ] >> App.shows [ "App Store: ", "Refresh App Store Status" ]
                    ]
    , test "say why that isn't known" <|
        \_ ->
            List.foldl (\request -> send (GotAppleStatuses request (Err (World.refused "app_store_connect_not_configured")))) (selling [ listed ]) (List.range 0 6)
                |> App.shows [ "Couldn't read the App Store status." ]
    ]



-- ONE PRODUCT


onePageTests : List Test
onePageTests =
    let
        product : ProductPage.Msg -> App -> App
        product =
            Gen.Msg.Market__Product__ProductId_ >> App.page

        opened : Viewer -> MarketProduct -> App
        opened viewer item =
            App.open viewer ("/market/product/" ++ item.id)
                |> product (ProductPage.GotProductsResult (me viewer) item.id (Ok ( Nothing, { marketProducts = [ item ] } )))
    in
    [ test "loads first" <|
        \_ -> App.open Ada "/market/product/store1" |> App.shows [ "Loading product…" ]
    , test "says what it is, what it costs, and what it does" <|
        \_ -> opened Ada { storage | availableCount = 5, soldCount = 1, type_ = PURCHASETYPEPERMISSIONSACCESS, details = Just (Details.PermissionsAccessSubscriptionDetails { defaultPermissionsAccessSubscriptionDetails | name = "Writers' Club", description = "For **writers**." }) }
                |> Expect.all [ App.shows [ "Extra Features", "Writers' Club", "$5/mo", "4" ], App.reads "For **writers**." ]
    , test "says when there is no such product, and when it couldn't be read" <|
        \_ ->
            App.open Ada "/market/product/store1"
                |> Expect.all
                    [ product (ProductPage.GotProductsResult (me Ada) "store1" (Ok ( Nothing, { marketProducts = [ hosting ] } ))) >> App.shows [ "That product doesn't exist, or isn't listed." ]
                    , product (ProductPage.GotProductsResult (me Ada) "store1" (Err (World.refused "not today"))) >> App.shows [ "Couldn't load this product: not today" ]
                    , product (ProductPage.GotProductsResult Nothing "store1" (Ok ( Nothing, { marketProducts = [ storage ] } ))) >> App.shows [ "Loading product…" ]
                    ]
    , test "can't be bought once it is sold out or off sale" <|
        \_ ->
            Expect.all
                [ \_ -> opened Ada { storage | availableCount = 1, soldCount = 1 } |> Expect.all [ App.shows [ "This product is sold out." ], App.hides [ "Buy" ] ]
                , \_ -> opened Ada { storage | delistedAt = Just (World.timestamp 0) } |> Expect.all [ App.shows [ "This product is no longer available for purchase." ], App.hides [ "Buy" ] ]
                ]
                ()
    , test "takes an account to buy" <|
        \_ -> opened Guest storage |> Expect.all [ App.shows [ "Create Account or Login to proceed." ], App.clickText "Login" >> App.sees [ Selector.classes [ "accounts-panel", "is-open" ] ] ]
    , test "is bought" <|
        \_ ->
            opened Ada storage
                |> App.clickText "Buy"
                |> Expect.all
                    [ App.shows [ "Starting checkout…" ]
                    , product (ProductPage.GotPurchaseResult (me Ada) (Ok ( Nothing, { defaultMakeMarketPurchaseResponse | checkoutUrl = "https://pay.test/1" } ))) >> App.hides [ "Starting checkout…" ]
                    , product (ProductPage.GotPurchaseResult (me Ada) (Ok ( Nothing, { defaultMakeMarketPurchaseResponse | resumedSubscription = Just (World.subscription "s1" World.ada FULFILLMENTSTATUSFULFILLED []) } ))) >> App.shows [ "Subscription resumed" ]
                    , product (ProductPage.GotPurchaseResult (me Ada) (Err (World.refused "product_sold_out"))) >> App.shows [ "product_sold_out" ]
                    ]
    , test "of hosting asks where and for whom" <|
        \_ -> opened Ada hosting |> App.type_ "ada.example" (placeholder "Domain (e.g. myband.rellm.org)") |> App.type_ "ada@example.test" (placeholder "Contact Email") |> App.type_ "Hi" (placeholder "Additional Information") |> Expect.all (List.map (\typed -> App.sees [ Selector.attribute (Attributes.value typed) ]) [ "ada.example", "ada@example.test", "Hi" ])
    , test "can't be bought where no money is taken" <|
        \_ ->
            let
                ada : App.Setup
                ada =
                    App.setup Ada
            in
            App.openWith { ada | configure = marketWith (\settings -> { settings | stripeConfigured = False }) } "/market/product/store1"
                |> product (ProductPage.GotProductsResult (me Ada) "store1" (Ok ( Nothing, { marketProducts = [ storage ] } )))
                |> App.shows [ "Stripe is not configured." ]
    ]



-- ORDERS


orderTests : List Test
orderTests =
    let
        orders : Fulfillment.Msg -> App -> App
        orders =
            Gen.Msg.Market__Fulfillment >> App.page

        got : List MarketSubscription -> App
        got subscriptions =
            App.open Admin "/market/fulfillment" |> orders (Fulfillment.GotSubscriptionsResult (Ok ( Nothing, { marketSubscriptions = subscriptions } )))

        waiting : MarketSubscription
        waiting =
            World.subscription "cafe" World.ada FULFILLMENTSTATUSAWAITINGHOSTADMIN []

        started : MarketSubscription
        started =
            World.subscription "cafe" World.ada FULFILLMENTSTATUSINPROGRESS [ ( World.admin, 2, "On it" ), ( World.mona, 1, "Me too" ) ]

        row : App.Area
        row =
            App.within [ Selector.class "market-fulfillment-row" ]

        addNote : List Selector
        addNote =
            [ Selector.tag "button", Selector.containing [ Selector.text "Add Note" ] ]
    in
    [ test "are for admins" <|
        \_ -> App.open Ada "/market/fulfillment" |> App.shows [ "Admins only." ]
    , test "load, and say when there are none or why they couldn't be read" <|
        \_ ->
            App.open Admin "/market/fulfillment"
                |> Expect.all
                    [ App.shows [ "Loading orders…" ]
                    , orders (Fulfillment.GotSubscriptionsResult (Err (World.refused "no"))) >> Expect.all [ App.shows [ "Couldn't load orders: no" ], App.clickText "Retry" >> App.shows [ "Loading orders…" ] ]
                    , orders (Fulfillment.GotSubscriptionsResult (Ok ( Nothing, { marketSubscriptions = [] } ))) >> App.shows [ "No Rellm Hosting orders yet." ]
                    ]
    , test "say whose they are, for where, and how far along" <|
        \_ -> got [ waiting ] |> Expect.all [ row.shows [ "ada", "cafe.example", "owner@example.test", "Awaiting Host Admin" ], row.sees [ Selector.attribute (Attributes.href "mailto:owner@example.test") ] ]
    , test "are in progress once an admin opens them" <|
        \_ ->
            got [ waiting ]
                |> row.click [ Selector.class "market-fulfillment-row-summary" ]
                |> Expect.all
                    [ row.shows [ "Saving…" ]
                    , orders (Fulfillment.GotSaveNoteResult "cafe" (Ok ( Nothing, started ))) >> row.shows [ "In Progress", "On it", "You", "mona1" ]
                    , orders (Fulfillment.GotSaveNoteResult "cafe" (Err (World.refused "not today"))) >> row.shows [ "not today" ]
                    ]
    , test "open and close" <|
        \_ -> got [ started ] |> row.click [ Selector.class "market-fulfillment-row-summary" ] |> Expect.all [ App.sees [ Selector.classes [ "market-fulfillment-row", "is-open" ] ], row.click [ Selector.class "market-fulfillment-row-summary" ] >> App.sees [ Selector.classes [ "market-fulfillment-row", "is-closed" ] ] ]
    , test "take a note, but not an empty one" <|
        \_ ->
            got [ started ]
                |> Expect.all
                    [ row.sees (Selector.disabled True :: addNote)
                    , row.type_ "Nearly there" (placeholder "Add a note…") >> Expect.all [ row.sees (Selector.disabled False :: addNote), row.click addNote >> row.shows [ "Saving…" ] ]
                    ]
    , test "are done when an admin says so" <|
        \_ ->
            got [ started ]
                |> row.clickText "Add and Mark as Fulfilled"
                |> orders (Fulfillment.GotSaveNoteResult "cafe" (Ok ( Nothing, World.subscription "cafe" World.ada FULFILLMENTSTATUSFULFILLED [] )))
                |> row.shows [ "✓ Fulfilled", "No fulfillment notes yet." ]
    , test "keep what was paid and given back" <|
        \_ ->
            let
                paid : MarketSubscription
                paid =
                    { started
                        | billingHistory =
                            [ wrapMarketPurchase
                                { defaultMarketPurchase
                                    | id = "b1"
                                    , createdAt = Just (World.timestamp 0)
                                    , marketPayments = [ { defaultMarketPayment | amount = 2000, currency = 840 } ]
                                    , marketRefunds = [ { defaultMarketRefund | amount = 500, currency = 840 } ]
                                }
                            ]
                        , canceledAt = Just (World.timestamp 0)
                    }
            in
            Expect.all
                [ \_ -> got [ paid ] |> row.shows [ "Total Paid: $20", "Total Refunded: $5", "Initially Purchased: $20", "Current Subscription Amount: $25", "Refund $5", "Subscription Cancellation" ]
                , \_ -> got [ started ] |> Expect.all [ row.shows [ "No payments recorded yet." ], row.hides [ "Subscription Cancellation" ] ]
                ]
                ()
    ]
