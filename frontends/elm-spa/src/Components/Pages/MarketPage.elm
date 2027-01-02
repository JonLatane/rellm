module Components.Pages.MarketPage exposing (Model, Msg(..), fromShared, init, subscriptions, update, view)

{-| `/market` -- Rellm's Stripe-backed marketplace (`market.proto`). Lists every non-delisted
`MarketProduct` on `Model.host` (an Admin _on that host_ additionally sees delisted ones, per
`GetMarketProductsResponse.marketProducts`' own proto doc), with a "Buy" button per product that
starts a Stripe Checkout flow (`Components.Market.makeMarketPurchase`) and, on success, redirects
the browser straight to the returned `checkoutUrl` (`Browser.Navigation.load` -- a plain external
redirect, not an Elm route: see that field's own doc on why no `MarketPurchase`/`MarketSubscription`
exists yet at this point). An Admin also gets inline create/edit affordances for `MarketProduct`s
right on this list -- there's deliberately no separate admin page for it, to keep this feature's
scope tight (see the plan this was built from).

`init`'s own `String` argument is the host this particular instance is scoped to -- see `Pages.Market`
for why there can be more than one `MarketPage.Model` alive at once (federated multi-server Market
browsing, per `rellm.proto`'s own "Federated Markets" doc section): `Pages.Market` mounts one instance
per connected, enabled server (`ServerConfiguration.market_settings.enabled`), the browsed host's own
always first. A product tile links internally (`Route.toHref`) only when `host` is the app's own
`browsingHost`; for any other host it's a plain external `https://{host}/market/product/{id}` link
(see `productHref`), since buying always has to happen _on_ that host (Stripe Checkout is scoped to
whichever server the buyer authenticates against).

Mirrors `Components.Pages.PostsPage`/`Components.Pages.EventsPage`'s overall shape (a thin
`Pages.Market` wrapper around this module, `init`/`update`/`view`/`subscriptions`/`fromShared`), just
without those modules' own feed-paging/filtering machinery -- a marketplace's product list is small
and never paged.

-}

import Browser.Navigation
import Components.AIProviders as AIProviders
import Components.AppStoreConnect as AppStoreConnect
import Components.Market as Market
import Components.Users as Users
import Dict exposing (Dict)
import Effect exposing (Effect)
import Gen.Route as Route
import Grpc
import Html exposing (Html, button, div, h1, input, label, option, p, select, small, span, text, textarea)
import Html.Attributes exposing (checked, class, disabled, placeholder, selected, title, type_, value)
import Html.Events exposing (onClick, onInput)
import Proto.Rellm
    exposing
        ( AIModel
        , AIProvider
        , MarketProduct
        , RellmHostingPurchaseDetails
        , defaultAIGrantSubscriptionDetails
        , defaultMarketProduct
        , defaultMediaStorageSubscriptionDetails
        , defaultPermissionsAccessSubscriptionDetails
        , defaultSubdomainSubscriptionDetails
        , defaultRellmHostingSubscriptionDetails
        )
import Proto.Rellm.MarketProduct exposing (Details)
import Proto.Rellm.MarketProduct.Details as ProductDetails
import Proto.Rellm.Permission exposing (Permission)
import Proto.Rellm.PurchasePeriod exposing (PurchasePeriod(..))
import Proto.Rellm.PurchaseType exposing (PurchaseType(..))
import Shared
import Shared.AccountsPanel as AccountsPanel
import Shared.AccountsPanel.RellmAccounts as RellmAccounts
import Shared.AccountsPanel.RellmServers as RellmServers
import Shared.Breadcrumbs as Breadcrumbs
import Shared.ByteFormat as ByteFormat
import Shared.Conversions as Conversions
import Task
import Time
import UI.Classes exposing (classes, openClosedClass)



-- MODEL


type alias Model =
    { host : String
    , products : ProductsState
    , productsFetchStarted : Bool

    -- The account (`Nothing` = anonymous) acting on `host` when the products were last fetched -- what
    -- `GetMarketProducts` returns depends on it (an Admin also sees delisted products), so the page
    -- refetches when it changes. See `resetForActingAccountChange`.
    , productsFetchedAs : Maybe String
    , addForm : Maybe ProductForm
    , rowEdits : Dict String ProductForm

    -- Admin: the "Set App Store Price" button's outcome per product ID (`Market.syncApplePrice`).
    , applePriceSyncs : Dict String ApplePriceSync

    -- Admin: what came of creating a product in the App Store, per product ID, and the products still to be created after
    -- the one that is ("Create All In App Store" does them one at a time: each is many requests to Apple).
    , appleCreations : Dict String AppleCreation
    , appleCreationQueue : List MarketProduct

    -- Admin: how the products stand in App Store Connect, as last read. `appleStatusesAsked`: read once for this account and
    -- list of products (after that only when something changed, or the admin asks); `appleStatusRequest` numbers the
    -- requests, so only the newest one's answer counts.
    , appleStatuses : List Proto.Rellm.AppleProductStatus
    , appleStatusFetch : AppleStatusFetch
    , appleStatusesAsked : Bool
    , appleStatusRequest : Int
    , purchases : Dict String Market.PurchaseState
    , hostingForms : Dict String Market.HostingForm
    , aiProviders : AiProvidersState
    , aiProvidersFetchStarted : Bool
    }


{-| What happened the last time the admin asked the server to set a product's App Store price. -}
type ApplePriceSync
    = SyncingApplePrice
    | SyncedApplePrice Proto.Rellm.SyncApplePriceResponse
    | SyncApplePriceFailed String


{-| What happened the last time the admin asked the server to create a product in the App Store. -}
type AppleCreation
    = CreatingAppleProduct
    | CreatedAppleProduct Proto.Rellm.CreateAppleProductResponse
    | CreateAppleProductFailed String


type AppleStatusFetch
    = AppleStatusesIdle
    | FetchingAppleStatuses
    | AppleStatusesFailed String


type ProductsState
    = ProductsLoading
    | ProductsLoaded (List MarketProduct)
    | ProductsErrored String


{-| The current Admin's own `AIProvider`s/`AIModel`s (`Components.AIProviders.getAIProviders` with
`targetUserId = ""`) -- fetched only for an Admin (see `init`), and used to back the AI Access
product form's provider `<select>` + model checkboxes (`productFormView`) instead of the raw
provider-id/comma-separated-model-names text fields this form used to have.
-}
type AiProvidersState
    = AiProvidersNotLoaded
    | AiProvidersLoading
    | AiProvidersLoaded (List AIProvider) (List AIModel)
    | AiProvidersErrored String


{-| The Admin create/edit form for a `MarketProduct` -- every possible field across all three
`PurchaseType`s at once (only the ones relevant to `type_` are ever shown -- see `productFormView`),
kept as plain `String` inputs (parsed on Save) same as `StorageQuotaEdit`'s own pending-text
convention elsewhere in this app. `type_`/`period` are only actually editable while creating a new
product (`Model.addForm`) -- both are immutable after creation (see `MarketProduct`'s own proto doc),
so `rowEdits` entries never change them.
-}
type alias ProductForm =
    { type_ : PurchaseType
    , period : PurchasePeriod
    , amountText : String
    , currency : Int
    , availableCountText : String
    , appleProductIdText : String

    -- The product's App Store ID when the form was opened: see `productFromForm`.
    , appleProductIdOpened : String
    , mediaAllocationText : String
    , mediaAllocationUnit : ByteFormat.ByteUnit
    , aiProviderId : String
    , aiModelNames : List String
    , aiTokens : String
    , hostingDbSizeText : String
    , hostingDbSizeUnit : ByteFormat.ByteUnit
    , hostingObjectStorageSizeText : String
    , hostingObjectStorageSizeUnit : ByteFormat.ByteUnit
    , hostingAdditionalDescription : String
    , permissions : List Permission
    , permissionAddSelection : Maybe Permission
    , permissionsName : String
    , permissionsDescription : String
    , status : AccountsPanel.FormStatus
    }


defaultProductForm : ProductForm
defaultProductForm =
    { type_ = PURCHASETYPEMEDIASTORAGE
    , period = PURCHASEPERIODMONTHLY
    , amountText = ""
    , currency = Market.usdCurrencyCode
    , availableCountText = ""
    , appleProductIdText = ""
    , appleProductIdOpened = ""
    , mediaAllocationText = ""
    , mediaAllocationUnit = ByteFormat.GB
    , aiProviderId = ""
    , aiModelNames = []
    , aiTokens = ""
    , hostingDbSizeText = ""
    , hostingDbSizeUnit = ByteFormat.GB
    , hostingObjectStorageSizeText = ""
    , hostingObjectStorageSizeUnit = ByteFormat.GB
    , hostingAdditionalDescription = ""
    , permissions = []
    , permissionAddSelection = List.head Users.allPermissions
    , permissionsName = ""
    , permissionsDescription = ""
    , status = AccountsPanel.Idle
    }


{-| Rebuilds a `ProductForm` from an existing `MarketProduct` -- seeds every text field from
whatever `details` variant (if any) it currently has, so opening "Edit" never starts from blank.
-}
productFormFromProduct : MarketProduct -> ProductForm
productFormFromProduct product =
    let
        base : ProductForm
        base =
            { defaultProductForm
                | type_ = product.type_
                , period = product.period
                , amountText = String.fromInt product.amount
                , currency = product.currency
                , appleProductIdText = product.appleProductId
                , appleProductIdOpened = product.appleProductId
                , availableCountText =
                    if product.availableCount == 0 then
                        ""

                    else
                        String.fromInt product.availableCount
            }
    in
    case product.details of
        Just (ProductDetails.MediaStorageSubscriptionDetails details) ->
            let
                bytes : Int
                bytes =
                    Conversions.int64ToInt details.allocationBytes

                unit : ByteFormat.ByteUnit
                unit =
                    ByteFormat.bytesToUnit bytes
            in
            { base
                | mediaAllocationText = String.fromFloat (toFloat bytes / toFloat (ByteFormat.byteUnitBytes unit))
                , mediaAllocationUnit = unit
            }

        Just (ProductDetails.AiGrantSubscriptionDetails details) ->
            { base
                | aiProviderId = details.aiProviderId
                , aiModelNames = details.modelNames
                , aiTokens = String.fromInt (Conversions.int64ToInt details.tokens)
            }

        Just (ProductDetails.RellmHostingSubscriptionDetails details) ->
            let
                dbBytes : Int
                dbBytes =
                    Conversions.int64ToInt details.dbSizeBytes

                dbUnit : ByteFormat.ByteUnit
                dbUnit =
                    ByteFormat.bytesToUnit dbBytes

                objectStorageBytes : Int
                objectStorageBytes =
                    Conversions.int64ToInt details.objectStorageSizeBytes

                objectStorageUnit : ByteFormat.ByteUnit
                objectStorageUnit =
                    ByteFormat.bytesToUnit objectStorageBytes
            in
            { base
                | hostingDbSizeText = String.fromFloat (toFloat dbBytes / toFloat (ByteFormat.byteUnitBytes dbUnit))
                , hostingDbSizeUnit = dbUnit
                , hostingObjectStorageSizeText = String.fromFloat (toFloat objectStorageBytes / toFloat (ByteFormat.byteUnitBytes objectStorageUnit))
                , hostingObjectStorageSizeUnit = objectStorageUnit
                , hostingAdditionalDescription = details.additionalDescription
            }

        Just (ProductDetails.PermissionsAccessSubscriptionDetails details) ->
            { base
                | permissions = details.permissions
                , permissionAddSelection = resolveAddSelection Nothing details.permissions
                , permissionsName = details.name
                , permissionsDescription = details.description
            }

        Just (ProductDetails.SubdomainSubscriptionDetails _) ->
            base

        Nothing ->
            base


{-| A number input + KB/MB/GB unit `<select>` for one byte-size `ProductForm` field -- shared by
`mediaAllocationText`/`hostingDbSizeText`/`hostingObjectStorageSizeText` (all three parse/format through
`Shared.ByteFormat.parseBytes`/`byteUnitBytes`/`byteUnitFromText` directly now that that module's
own `ByteUnit` math is binary, same as this page always needed -- see that module's own doc; this
page no longer keeps a local binary copy of them), and the same widget shape
`Components.Pages.UserProfilePage`'s storage quota editor established. `getText`/`setText` and
`getUnit`/`setUnit` pick out which of the three fields this particular instance edits.
-}
byteSizeSelectorView :
    ((ProductForm -> String -> ProductForm) -> String -> msg)
    -> String
    -> ProductForm
    -> (ProductForm -> String)
    -> (ProductForm -> String -> ProductForm)
    -> (ProductForm -> ByteFormat.ByteUnit)
    -> (ProductForm -> ByteFormat.ByteUnit -> ProductForm)
    -> Html msg
byteSizeSelectorView change placeholderText form getText setText getUnit setUnit =
    span [ class "market-form-size-row" ]
        [ input
            [ type_ "number"
            , placeholder placeholderText
            , value (getText form)
            , onInput (change setText)
            ]
            []
        , select [ onInput (change (\f text -> setUnit f (ByteFormat.byteUnitFromText text |> Maybe.withDefault (getUnit f)))) ]
            ([ ByteFormat.KB, ByteFormat.MB, ByteFormat.GB ]
                |> List.map
                    (\unit ->
                        option
                            [ value (ByteFormat.byteUnitText unit), selected (getUnit form == unit) ]
                            [ text (ByteFormat.byteUnitText unit) ]
                    )
            )
        ]


init : Shared.Model -> String -> ( Model, Effect Msg )
init shared host =
    let
        initialModel : Model
        initialModel =
            { host = host
            , products = ProductsLoading
            , productsFetchStarted = False
            , productsFetchedAs = Nothing
            , addForm = Nothing
            , rowEdits = Dict.empty
            , applePriceSyncs = Dict.empty
            , appleCreations = Dict.empty
            , appleCreationQueue = []
            , appleStatuses = []
            , appleStatusFetch = AppleStatusesIdle
            , appleStatusesAsked = False
            , appleStatusRequest = 0
            , purchases = Dict.empty
            , hostingForms = Dict.empty
            , aiProviders =
                if isAdminOn shared host then
                    AiProvidersLoading

                else
                    AiProvidersNotLoaded
            , aiProvidersFetchStarted = False
            }

        ( readyModel, fetchEffect ) =
            attemptFetches shared initialModel
    in
    ( readyModel
    , Effect.batch
        [ fetchEffect
        , Effect.fromShared (Shared.BreadcrumbsMsg (Breadcrumbs.SetRoot (Breadcrumbs.FromServerHost host) host []))
        ]
    )


isAdminOn : Shared.Model -> String -> Bool
isAdminOn shared host =
    RellmAccounts.enabledRellmAccountForServer shared.accounts.accounts host
        |> Maybe.map RellmAccounts.isAdmin
        |> Maybe.withDefault False


{-| Fires `fetchProducts`/`fetchAiProviders` the first time `model.host` is a known, _connected_
server -- see `RellmServers.knownConnectedRellmServer`'s own doc: `Shared.AccountsPanel.init` seeds
every persisted server disconnected before its own reconnect attempt resolves, so firing these
fetches unconditionally in `init` (the original bug here -- a cold app load raced that reconnect and
failed instantly with "Couldn't reach the server", before the real connection ever landed) doesn't
work. Safe to call repeatedly (from `init` and every `SharedMsgReceived`, mirroring
`Components.Pages.PostOrEventPage.fetchIfReady`'s exact pattern) -- each fetch's own `*FetchStarted`
flag makes every call after the first a no-op.
-}
attemptFetches : Shared.Model -> Model -> ( Model, Effect Msg )
attemptFetches shared model =
    let
        serverReady : Bool
        serverReady =
            RellmServers.knownConnectedRellmServer shared.accounts.servers model.host /= Nothing

        ( model1, productsEffect ) =
            if serverReady && not model.productsFetchStarted then
                ( { model | productsFetchStarted = True, productsFetchedAs = actingAccountId shared model.host }
                , fetchProducts shared model.host
                )

            else
                ( model, Effect.none )

        ( model2, aiProvidersEffect ) =
            if serverReady && model1.aiProviders /= AiProvidersNotLoaded && not model1.aiProvidersFetchStarted then
                ( { model1 | aiProvidersFetchStarted = True }, fetchAiProviders shared model1.host )

            else
                ( model1, Effect.none )

        ( model3, appleStatusesEffect ) =
            if serverReady && not model2.appleStatusesAsked then
                fetchAppleStatuses shared model2

            else
                ( model2, Effect.none )
    in
    ( model3, Effect.batch [ productsEffect, aiProvidersEffect, appleStatusesEffect ] )


{-| Asks how the products stand in App Store Connect -- for an Admin of a server that sells there, once a product has an App
Store product ID; otherwise there is nothing to ask. What was read before stays on screen meanwhile.
-}
fetchAppleStatuses : Shared.Model -> Model -> ( Model, Effect Msg )
fetchAppleStatuses shared model =
    let
        anyInAppStore : Bool
        anyInAppStore =
            case model.products of
                ProductsLoaded products ->
                    List.any (\product -> product.appleProductId /= "") products

                _ ->
                    False
    in
    if isAdminOn shared model.host && appleConfig shared model.host /= Nothing && anyInAppStore then
        let
            request : Int
            request =
                model.appleStatusRequest + 1
        in
        ( { model | appleStatusFetch = FetchingAppleStatuses, appleStatusesAsked = True, appleStatusRequest = request }
        , Market.getAppleProductStatuses shared.accounts (maybeAccountServer shared model.host)
            |> Task.attempt (GotAppleStatuses request)
            |> Effect.fromCmd
        )

    else
        ( model, Effect.none )


fetchProducts : Shared.Model -> String -> Effect Msg
fetchProducts shared host =
    Market.getMarketProducts shared.accounts (maybeAccountServer shared host)
        |> Task.attempt (GotProductsResult (actingAccountId shared host))
        |> Effect.fromCmd


{-| The Admin's own `AIProvider`s/`AIModel`s, for the AI Access product form's provider/model
pickers (`aiGrantsFormView`) -- `targetUserId = ""` asks for the caller's own providers (see
`Components.AIProviders.getAIProviders`'s own doc), which is always right here since only an Admin
ever opens this form (see `isAdminOn`'s callers).
-}
fetchAiProviders : Shared.Model -> String -> Effect Msg
fetchAiProviders shared host =
    AIProviders.getAIProviders shared.accounts (maybeAccountServer shared host) ""
        |> Task.attempt (GotAIProvidersResult (actingAccountId shared host))
        |> Effect.fromCmd


maybeAccountServer : Shared.Model -> String -> AccountsPanel.MaybeAccountServer
maybeAccountServer shared host =
    ( actingAccountId shared host, host )


{-| The id of the account currently acting on `host` (the enabled one), `Nothing` when anonymous.
-}
actingAccountId : Shared.Model -> String -> Maybe String
actingAccountId shared host =
    RellmAccounts.enabledRellmAccountForServer shared.accounts.accounts host |> Maybe.map .userId


{-| If the account acting on `model.host` is no longer the one the products were fetched as (logging
in/out of the server, or enabling/disabling an account on it), readies a refetch as the new one:
the products list is kept on screen meanwhile (`attemptFetches` then fires the fetch), the Admin's AI
providers are re-requested only if the new account is an Admin, and everything the previous account
had open or in flight that belongs to *it* -- the Admin add/edit forms, purchase progress -- is
dropped, since a form left open would otherwise reappear for, or submit as, the next account.
-}
resetForActingAccountChange : Shared.Model -> Model -> Model
resetForActingAccountChange shared model =
    if model.productsFetchStarted && actingAccountId shared model.host /= model.productsFetchedAs then
        { model
            | productsFetchStarted = False
            , aiProviders =
                if isAdminOn shared model.host then
                    AiProvidersLoading

                else
                    AiProvidersNotLoaded
            , aiProvidersFetchStarted = False
            , addForm = Nothing
            , rowEdits = Dict.empty
            , applePriceSyncs = Dict.empty
            , appleCreations = Dict.empty
            , appleCreationQueue = []
            , appleStatuses = []
            , appleStatusFetch = AppleStatusesIdle
            , appleStatusesAsked = False

            -- (Whatever the previous account asked for is no longer the newest request.)
            , appleStatusRequest = model.appleStatusRequest + 1
            , purchases = Dict.empty
        }

    else
        model



-- UPDATE


type Msg
    = GotProductsResult (Maybe String) (Result Grpc.Error ( Maybe AccountsPanel.Msg, Proto.Rellm.GetMarketProductsResponse ))
    | RefreshClicked
    | GotAIProvidersResult (Maybe String) (Result Grpc.Error ( Maybe AccountsPanel.Msg, Proto.Rellm.GetAIProvidersResponse ))
      -- Admin: create form
    | AddProductClicked
    | AddFormCancelClicked
    | AddFormTypeChanged String
    | AddFormPeriodChanged String
    | AddFormFieldChanged (ProductForm -> String -> ProductForm) String
    | AddFormSubmitClicked
    | GotAddProductResult (Result Grpc.Error ( Maybe AccountsPanel.Msg, MarketProduct ))
      -- Admin: per-row edit
    | EditProductClicked MarketProduct
    | RowEditFieldChanged String (ProductForm -> String -> ProductForm) String
    | RowEditCancelClicked String
    | RowEditSaveClicked MarketProduct
    | RowDelistToggleClicked MarketProduct
    | SyncApplePriceClicked MarketProduct
    | GotApplePriceSync String (Result Grpc.Error ( Maybe AccountsPanel.Msg, Proto.Rellm.SyncApplePriceResponse ))
    | CreateAppleProductsClicked (List MarketProduct)
    | GotCreatedAppleProduct String (Result Grpc.Error ( Maybe AccountsPanel.Msg, Proto.Rellm.CreateAppleProductResponse ))
    | GotRowEditResult String (Result Grpc.Error ( Maybe AccountsPanel.Msg, MarketProduct ))
    | RefreshAppleStatusesClicked
    | GotAppleStatuses Int (Result Grpc.Error ( Maybe AccountsPanel.Msg, Proto.Rellm.GetAppleProductStatusesResponse ))
      -- Buying
    | HostingFieldChanged String (Market.HostingForm -> String -> Market.HostingForm) String
    | BuyClicked MarketProduct
    | GotPurchaseResult (Maybe String) String (Result Grpc.Error ( Maybe AccountsPanel.Msg, Proto.Rellm.MakeMarketPurchaseResponse ))
    | LoginClicked
    | SharedMsgReceived Shared.Msg


update : Shared.Model -> Msg -> Model -> ( Model, Effect Msg )
update shared msg model =
    case staleReplyEffect shared msg model of
        Just effect ->
            ( model, effect )

        Nothing ->
            updateInner shared msg model


{-| The effect to run *instead of* handling `msg`, when `msg` is the reply to a request made as an account
that's no longer acting on `model.host` -- what it returned is what the *previous* account could see
(`resetForActingAccountChange` has already readied a refetch as the current one), and a purchase it
started must not send the browser to *its* checkout or clobber the current account's purchase state.
The reply's token refresh is still forwarded: a refresh can rotate the account's refresh token, so
losing the new one could force a re-login.
-}
staleReplyEffect : Shared.Model -> Msg -> Model -> Maybe (Effect Msg)
staleReplyEffect shared msg model =
    let
        staleUnless : Maybe String -> Result x ( Maybe AccountsPanel.Msg, a ) -> Maybe (Effect Msg)
        staleUnless fetchedAs result =
            if fetchedAs /= actingAccountId shared model.host then
                Just (accountsPanelEffect (AccountsPanel.tokenRefreshOf result))

            else
                Nothing
    in
    case msg of
        GotProductsResult fetchedAs result ->
            staleUnless fetchedAs result

        GotAIProvidersResult fetchedAs result ->
            staleUnless fetchedAs result

        GotPurchaseResult fetchedAs _ result ->
            staleUnless fetchedAs result

        _ ->
            Nothing


updateInner : Shared.Model -> Msg -> Model -> ( Model, Effect Msg )
updateInner shared msg model =
    case msg of
        GotProductsResult _ (Ok ( maybeAccountsPanelMsg, response )) ->
            -- (`attemptFetches`: an Admin's App Store statuses can be asked for now.)
            attemptFetches shared { model | products = ProductsLoaded response.marketProducts }
                |> withEffect (accountsPanelEffect maybeAccountsPanelMsg)

        GotProductsResult _ (Err err) ->
            ( { model | products = ProductsErrored (AccountsPanel.grpcErrorToString err) }, Effect.none )

        RefreshClicked ->
            attemptFetches shared { model | products = ProductsLoading, productsFetchStarted = False, appleStatusesAsked = False }

        GotAIProvidersResult _ (Ok ( maybeAccountsPanelMsg, response )) ->
            ( { model | aiProviders = AiProvidersLoaded response.providers response.aiModels }
            , accountsPanelEffect maybeAccountsPanelMsg
            )

        GotAIProvidersResult _ (Err err) ->
            ( { model | aiProviders = AiProvidersErrored (AccountsPanel.grpcErrorToString err) }, Effect.none )

        AddProductClicked ->
            ( { model
                | addForm =
                    if model.addForm == Nothing then
                        Just defaultProductForm

                    else
                        Nothing
              }
            , Effect.none
            )

        AddFormCancelClicked ->
            ( { model | addForm = Nothing }, Effect.none )

        AddFormTypeChanged text ->
            ( { model | addForm = model.addForm |> Maybe.map (\f -> { f | type_ = purchaseTypeFromString text }) }, Effect.none )

        AddFormPeriodChanged text ->
            ( { model | addForm = model.addForm |> Maybe.map (\f -> { f | period = purchasePeriodFromString text }) }, Effect.none )

        AddFormFieldChanged setter text ->
            ( { model | addForm = model.addForm |> Maybe.map (\f -> setter f text) }, Effect.none )

        AddFormSubmitClicked ->
            case model.addForm of
                Just addForm ->
                    ( { model | addForm = Just { addForm | status = AccountsPanel.Submitting } }
                    , Market.createMarketProduct shared.accounts (maybeAccountServer shared model.host) (productFromForm defaultMarketProduct addForm)
                        |> Task.attempt GotAddProductResult
                        |> Effect.fromCmd
                    )

                Nothing ->
                    ( model, Effect.none )

        GotAddProductResult (Ok ( maybeAccountsPanelMsg, product )) ->
            { model
                | addForm = Nothing
                , products = prependProduct product model.products
            }
                |> refetchAppleStatusesIf (product.appleProductId /= "") shared
                |> withEffect (accountsPanelEffect maybeAccountsPanelMsg)

        GotAddProductResult (Err err) ->
            ( { model | addForm = model.addForm |> Maybe.map (\f -> { f | status = AccountsPanel.Errored (AccountsPanel.grpcErrorToString err) }) }
            , Effect.none
            )

        EditProductClicked product ->
            ( { model | rowEdits = Dict.insert product.id (productFormFromProduct product) model.rowEdits }, Effect.none )

        RowEditFieldChanged productId setter text ->
            ( { model | rowEdits = Dict.update productId (Maybe.map (\f -> setter f text)) model.rowEdits }, Effect.none )

        RowEditCancelClicked productId ->
            ( { model | rowEdits = Dict.remove productId model.rowEdits }, Effect.none )

        RowEditSaveClicked product ->
            case Dict.get product.id model.rowEdits of
                Just edit ->
                    ( { model | rowEdits = Dict.insert product.id { edit | status = AccountsPanel.Submitting } model.rowEdits }
                    , Market.updateMarketProduct shared.accounts (maybeAccountServer shared model.host) (productFromForm product edit)
                        |> Task.attempt (GotRowEditResult product.id)
                        |> Effect.fromCmd
                    )

                Nothing ->
                    ( model, Effect.none )

        RowDelistToggleClicked product ->
            let
                updated : MarketProduct
                updated =
                    { product
                        | delistedAt =
                            -- The actual timestamp value is ignored server-side -- only whether
                            -- `delistedAt` is set at all matters (see `MarketProduct`'s own proto
                            -- doc, "though the actual date supplied by the client is ignored").
                            if product.delistedAt == Nothing then
                                Just (Conversions.posixToTimestamp (Time.millisToPosix 0))

                            else
                                Nothing
                        , relist = product.delistedAt /= Nothing
                    }
            in
            ( model
            , Market.updateMarketProduct shared.accounts (maybeAccountServer shared model.host) updated
                |> Task.attempt (GotRowEditResult product.id)
                |> Effect.fromCmd
            )

        SyncApplePriceClicked product ->
            ( { model | applePriceSyncs = Dict.insert product.id SyncingApplePrice model.applePriceSyncs }
            , Market.syncApplePrice shared.accounts (maybeAccountServer shared model.host) product.id
                |> Task.attempt (GotApplePriceSync product.id)
                |> Effect.fromCmd
            )

        GotApplePriceSync productId (Ok ( maybeAccountsPanelMsg, response )) ->
            fetchAppleStatuses shared { model | applePriceSyncs = Dict.insert productId (SyncedApplePrice response) model.applePriceSyncs }
                |> withEffect (accountsPanelEffect maybeAccountsPanelMsg)

        GotApplePriceSync productId (Err err) ->
            ( { model | applePriceSyncs = Dict.insert productId (SyncApplePriceFailed (AccountsPanel.grpcErrorToString err)) model.applePriceSyncs }
            , Effect.none
            )

        CreateAppleProductsClicked products ->
            if isCreatingAppleProduct model then
                ( model, Effect.none )

            else
                createNextAppleProduct shared { model | appleCreationQueue = products }

        GotCreatedAppleProduct productId (Ok ( maybeAccountsPanelMsg, response )) ->
            let
                ( nextModel, nextEffect ) =
                    createNextAppleProduct shared
                        { model
                            | appleCreations = Dict.insert productId (CreatedAppleProduct response) model.appleCreations
                            , applePriceSyncs = Dict.remove productId model.applePriceSyncs
                            , products =
                                response.marketProduct
                                    |> Maybe.map (\product -> replaceProduct product model.products)
                                    |> Maybe.withDefault model.products
                        }
            in
            ( nextModel, Effect.batch [ accountsPanelEffect maybeAccountsPanelMsg, nextEffect ] )

        GotCreatedAppleProduct productId (Err err) ->
            -- What stopped one (the key, Apple's request limit) would most likely stop the rest as well.
            -- (It may have got part of the way, so its status is read again.)
            fetchAppleStatuses shared
                { model
                    | appleCreations = Dict.insert productId (CreateAppleProductFailed (AccountsPanel.grpcErrorToString err)) model.appleCreations
                    , appleCreationQueue = []
                }

        RefreshAppleStatusesClicked ->
            fetchAppleStatuses shared model

        GotAppleStatuses request result ->
            if request /= model.appleStatusRequest then
                ( model, accountsPanelEffect (AccountsPanel.tokenRefreshOf result) )

            else
                case result of
                    Ok ( maybeAccountsPanelMsg, response ) ->
                        ( { model | appleStatuses = response.statuses, appleStatusFetch = AppleStatusesIdle }
                        , accountsPanelEffect maybeAccountsPanelMsg
                        )

                    Err err ->
                        ( { model | appleStatusFetch = AppleStatusesFailed (AccountsPanel.grpcErrorToString err) }, Effect.none )

        GotRowEditResult productId (Ok ( maybeAccountsPanelMsg, product )) ->
            { model
                | rowEdits = Dict.remove productId model.rowEdits
                , products = replaceProduct product model.products
            }
                |> refetchAppleStatusesIf (product.appleProductId /= "" && AppStoreConnect.statusOf model.appleStatuses product == Nothing) shared
                |> withEffect (accountsPanelEffect maybeAccountsPanelMsg)

        GotRowEditResult productId (Err err) ->
            ( { model | rowEdits = Dict.update productId (Maybe.map (\f -> { f | status = AccountsPanel.Errored (AccountsPanel.grpcErrorToString err) })) model.rowEdits }
            , Effect.none
            )

        HostingFieldChanged productId setter text ->
            ( { model
                | hostingForms =
                    Dict.update productId
                        (\maybeForm -> Just (setter (Maybe.withDefault Market.defaultHostingForm maybeForm) text))
                        model.hostingForms
              }
            , Effect.none
            )

        BuyClicked product ->
            let
                hostingDetails : Maybe RellmHostingPurchaseDetails
                hostingDetails =
                    if product.type_ == PURCHASETYPERELLMHOSTING then
                        Just (Market.hostingDetailsFromForm (Dict.get product.id model.hostingForms |> Maybe.withDefault Market.defaultHostingForm))

                    else
                        Nothing
            in
            ( { model | purchases = Dict.insert product.id Market.PurchaseSubmitting model.purchases }
            , Market.makeMarketPurchase shared.accounts
                (maybeAccountServer shared model.host)
                { marketProductId = product.id, rellmHostingDetails = hostingDetails }
                |> Task.attempt (GotPurchaseResult (actingAccountId shared model.host) product.id)
                |> Effect.fromCmd
            )

        GotPurchaseResult _ productId (Ok ( maybeAccountsPanelMsg, response )) ->
            case response.resumedSubscription of
                -- A canceled-but-paid-up subscription was resumed server-side: no checkout to go to.
                Just _ ->
                    ( { model | purchases = Dict.insert productId Market.PurchaseResumed model.purchases }
                    , accountsPanelEffect maybeAccountsPanelMsg
                    )

                Nothing ->
                    ( { model | purchases = Dict.insert productId Market.PurchaseIdle model.purchases }
                    , Effect.batch [ accountsPanelEffect maybeAccountsPanelMsg, Effect.fromCmd (Browser.Navigation.load response.checkoutUrl) ]
                    )

        GotPurchaseResult _ productId (Err err) ->
            ( { model | purchases = Dict.insert productId (Market.PurchaseErrored (AccountsPanel.grpcErrorToString err)) model.purchases }
            , Effect.none
            )

        LoginClicked ->
            ( model, Effect.fromShared (Shared.AccountsPanelMsg AccountsPanel.ToggleAccountsPanel) )

        SharedMsgReceived subMsg ->
            let
                ( retriedModel, retryEffect ) =
                    attemptFetches shared (resetForActingAccountChange shared model)
            in
            ( retriedModel, Effect.batch [ Effect.fromShared subMsg, retryEffect ] )


isCreatingAppleProduct : Model -> Bool
isCreatingAppleProduct model =
    List.member CreatingAppleProduct (Dict.values model.appleCreations)


withEffect : Effect Msg -> ( Model, Effect Msg ) -> ( Model, Effect Msg )
withEffect effect ( model, other ) =
    ( model, Effect.batch [ effect, other ] )


{-| Reads the App Store statuses again after a change that may have added a product to look up. -}
refetchAppleStatusesIf : Bool -> Shared.Model -> Model -> ( Model, Effect Msg )
refetchAppleStatusesIf changed shared model =
    if changed then
        fetchAppleStatuses shared model

    else
        ( model, Effect.none )


{-| Asks for the first of `appleCreationQueue` to be created in the App Store; once none is left, reads how they all stand. -}
createNextAppleProduct : Shared.Model -> Model -> ( Model, Effect Msg )
createNextAppleProduct shared model =
    case model.appleCreationQueue of
        product :: rest ->
            ( { model
                | appleCreations = Dict.insert product.id CreatingAppleProduct model.appleCreations
                , appleCreationQueue = rest
              }
            , Market.createAppleProduct shared.accounts (maybeAccountServer shared model.host) product.id
                |> Task.attempt (GotCreatedAppleProduct product.id)
                |> Effect.fromCmd
            )

        [] ->
            fetchAppleStatuses shared model


accountsPanelEffect : Maybe AccountsPanel.Msg -> Effect msg
accountsPanelEffect maybeAccountsPanelMsg =
    maybeAccountsPanelMsg
        |> Maybe.map (Shared.AccountsPanelMsg >> Effect.fromShared)
        |> Maybe.withDefault Effect.none


prependProduct : MarketProduct -> ProductsState -> ProductsState
prependProduct product products =
    case products of
        ProductsLoaded existing ->
            ProductsLoaded (product :: existing)

        _ ->
            ProductsLoaded [ product ]


replaceProduct : MarketProduct -> ProductsState -> ProductsState
replaceProduct product products =
    case products of
        ProductsLoaded existing ->
            ProductsLoaded
                (List.map
                    (\p ->
                        if p.id == product.id then
                            product

                        else
                            p
                    )
                    existing
                )

        other ->
            other


{-| Builds the `MarketProduct` to actually submit -- `existing` supplies `id`/`createdAt`, `form` supplies everything
else. `delistedAt` is left out, which leaves the product as it is, on sale or not: another page may have changed that
(`RowDelistToggleClicked` is what does it here). An App Store product ID nobody changed in the form stays
`existing`'s: Create In App Store may have given it one while the form was open.
-}
productFromForm : MarketProduct -> ProductForm -> MarketProduct
productFromForm existing form =
    { existing
        | type_ = form.type_
        , period = form.period
        , amount = Maybe.withDefault 0 (String.toInt form.amountText)
        , currency = form.currency
        , availableCount = Maybe.withDefault 0 (String.toInt form.availableCountText)
        , appleProductId =
            if String.trim form.appleProductIdText == form.appleProductIdOpened then
                existing.appleProductId

            else
                String.trim form.appleProductIdText
        , details = detailsFromForm form
        , delistedAt = Nothing
    }


detailsFromForm : ProductForm -> Maybe Details
detailsFromForm form =
    case form.type_ of
        PURCHASETYPEMEDIASTORAGE ->
            Just
                (ProductDetails.MediaStorageSubscriptionDetails
                    { defaultMediaStorageSubscriptionDetails
                        | allocationBytes =
                            Conversions.int64FromInt
                                (ByteFormat.parseBytes form.mediaAllocationUnit form.mediaAllocationText |> Maybe.withDefault 0)
                    }
                )

        PURCHASETYPEAIGRANTS ->
            Just
                (ProductDetails.AiGrantSubscriptionDetails
                    { defaultAIGrantSubscriptionDetails
                        | aiProviderId = form.aiProviderId
                        , modelNames = form.aiModelNames
                        , tokens = Conversions.int64FromInt (Maybe.withDefault 0 (String.toInt form.aiTokens))
                    }
                )

        PURCHASETYPERELLMHOSTING ->
            Just
                (ProductDetails.RellmHostingSubscriptionDetails
                    { defaultRellmHostingSubscriptionDetails
                        | dbSizeBytes =
                            Conversions.int64FromInt
                                (ByteFormat.parseBytes form.hostingDbSizeUnit form.hostingDbSizeText |> Maybe.withDefault 0)
                        , objectStorageSizeBytes =
                            Conversions.int64FromInt
                                (ByteFormat.parseBytes form.hostingObjectStorageSizeUnit form.hostingObjectStorageSizeText |> Maybe.withDefault 0)
                        , additionalDescription = form.hostingAdditionalDescription
                    }
                )

        PURCHASETYPEPERMISSIONSACCESS ->
            Just
                (ProductDetails.PermissionsAccessSubscriptionDetails
                    { defaultPermissionsAccessSubscriptionDetails
                        | permissions = form.permissions
                        , name = form.permissionsName
                        , description = form.permissionsDescription
                    }
                )

        PURCHASETYPESUBDOMAIN ->
            Just (ProductDetails.SubdomainSubscriptionDetails defaultSubdomainSubscriptionDetails)

        PurchaseTypeUnrecognized_ _ ->
            Nothing


purchaseTypeFromString : String -> PurchaseType
purchaseTypeFromString text =
    case text of
        "AI_GRANTS" ->
            PURCHASETYPEAIGRANTS

        "RELLM_HOSTING" ->
            PURCHASETYPERELLMHOSTING

        "PERMISSIONS_ACCESS" ->
            PURCHASETYPEPERMISSIONSACCESS

        "SUBDOMAIN" ->
            PURCHASETYPESUBDOMAIN

        _ ->
            PURCHASETYPEMEDIASTORAGE


purchaseTypeToString : PurchaseType -> String
purchaseTypeToString type_ =
    case type_ of
        PURCHASETYPEMEDIASTORAGE ->
            "MEDIA_STORAGE"

        PURCHASETYPEAIGRANTS ->
            "AI_GRANTS"

        PURCHASETYPERELLMHOSTING ->
            "RELLM_HOSTING"

        PURCHASETYPEPERMISSIONSACCESS ->
            "PERMISSIONS_ACCESS"

        PURCHASETYPESUBDOMAIN ->
            "SUBDOMAIN"

        PurchaseTypeUnrecognized_ _ ->
            "MEDIA_STORAGE"


purchasePeriodFromString : String -> PurchasePeriod
purchasePeriodFromString text =
    case text of
        "INDEFINITE" ->
            PURCHASEPERIODINDEFINITE

        "ANNUAL" ->
            PURCHASEPERIODANNUAL

        _ ->
            PURCHASEPERIODMONTHLY


purchasePeriodToString : PurchasePeriod -> String
purchasePeriodToString period =
    case period of
        PURCHASEPERIODINDEFINITE ->
            "INDEFINITE"

        PURCHASEPERIODANNUAL ->
            "ANNUAL"

        PURCHASEPERIODMONTHLY ->
            "MONTHLY"

        PurchasePeriodUnrecognized_ _ ->
            "MONTHLY"



-- VIEW


{-| `embeddedPage` still only ever applies to the browsed host's own instance (see
`Pages.UsernameOrCustomTab_`'s embedding, which never mounts a second server's Market) --
`isPrimary` (`model.host == shared.accounts.browsingHost`) is the independent question of whether
_this particular instance_, among however many `Pages.Market` has mounted, is the browsed server's
own -- see module doc.
-}
view : Shared.Model -> Bool -> Model -> Html Msg
view shared embeddedPage model =
    let
        isAdmin : Bool
        isAdmin =
            isAdminOn shared model.host

        isPrimary : Bool
        isPrimary =
            model.host == shared.accounts.browsingHost
    in
    div [ class "market-page" ]
        (headerRowView embeddedPage isPrimary shared.accounts.servers model.host isAdmin
            :: (if isAdmin then
                    [ addProductPanelView model.aiProviders model.addForm ]

                else
                    []
               )
            ++ (case model.products of
                    ProductsLoading ->
                        [ p [] [ text "Loading products…" ] ]

                    ProductsErrored err ->
                        [ p [ class "market-error" ] [ text ("Couldn't load products: " ++ err) ]
                        , button [ onClick RefreshClicked ] [ text "Retry" ]
                        ]

                    ProductsLoaded products ->
                        let
                            visible : List MarketProduct
                            visible =
                                List.filter (visibleProduct isAdmin) products
                        in
                        [ if isAdmin then
                            div [ class "market-apple-status-bar" ]
                                [ createAllAppleProductsView (appleConfig shared model.host) model products
                                , appleStatusesBarView model
                                ]

                          else
                            text ""
                        , div [ class "market-sections" ]
                            (Market.allPurchaseTypes |> List.map (sectionView shared isPrimary isAdmin model visible))
                        ]
               )
        )


{-| The "Market" heading (hidden while embedded on `UsernameOrCustomTab_`, same as before, for the
browsed server's own primary instance only) and, for an Admin _on this instance's own host_, a
"+ New Product" button and a link to `/market/fulfillment` -- all on the same row, pinned to the
right by `.market-header-row`'s `justify-content: space-between` (see `market.css`). The button stays
visible even while `addProductPanelView`'s form is already open, rather than disappearing -- a
second click toggles the form closed again (see `AddProductClicked`), same as `AddFormCancelClicked`.
The fulfillment link only ever makes sense for the browsed server's own primary instance (an Admin
manages _their own_ server's Rellm Hosting orders here, not some other federated server's), so it's
gated on `isPrimary` too, unlike the "+ New Product" button.

A non-primary instance (another server's Market, shown alongside the browsed server's own -- see
module doc) always gets a heading, even while `embeddedPage`, naming which server it's for -- via
`RellmServers.rellmServerNameAndLogo` (the same glyph+name treatment
`Shared.Breadcrumbs.serverOverviewView` uses for its own server chip) when `host` is already a
known `RellmServer`, falling back to plain "Market on <host>" text otherwise (e.g. still being
resolved) -- there's no ambiguity to resolve for the primary instance, but stacking two bare
"Market" headings would be.

-}
headerRowView : Bool -> Bool -> List RellmServers.RellmServer -> String -> Bool -> Html Msg
headerRowView embeddedPage isPrimary servers host isAdmin =
    div [ class "market-header-row" ]
        [ if embeddedPage && isPrimary then
            text ""

          else if isPrimary then
            h1 [] [ text "Market" ]

          else
            case RellmServers.rellmServerForHost servers host of
                Just server ->
                    div [ class "market-header-row-server" ]
                        [ RellmServers.rellmServerNameAndLogo server RellmServers.HorizontalServerLogo ]

                Nothing ->
                    h1 [] [ text ("Market on " ++ host) ]
        , if isAdmin then
            div [ class "market-header-row-admin-actions" ]
                ((if isPrimary then
                    [ Html.a
                        [ Html.Attributes.href (Route.toHref Route.Market__Fulfillment), class "market-fulfillment-link" ]
                        [ text "Rellm Hosting Fulfillment" ]
                    ]

                  else
                    []
                 )
                    ++ [ button [ class "market-add-product-button", onClick AddProductClicked ] [ text "+ New Product" ] ]
                )

          else
            text ""
        ]


{-| The "New Product" form -- always mounted (even while closed) so `.market-add-product-panel`'s
`grid-template-rows` 0fr/1fr trick (`market.css`) can animate it open/closed, the same mechanism
`Components.Pages.UserProfilePage.expandableProfileSection` uses (see that function's own doc on why
"always mounted" is required for the CSS transition to have something to animate). Right-aligned via
the outer panel's own `margin-left: auto`. While closed, `form` is just a throwaway
`defaultProductForm` -- invisible (clipped to ~0 height) and inert (`.is-closed` sets
`pointer-events: none`), never actually submitted.
-}
addProductPanelView : AiProvidersState -> Maybe ProductForm -> Html Msg
addProductPanelView aiProviders maybeAddForm =
    let
        isOpen : Bool
        isOpen =
            maybeAddForm /= Nothing

        addForm : ProductForm
        addForm =
            Maybe.withDefault defaultProductForm maybeAddForm
    in
    div [ classes [ "market-add-product-panel", openClosedClass isOpen ] ]
        [ div [ class "market-add-product-panel-inner" ]
            [ div [ class "market-add-product-panel-content market-tier-editing" ]
                (typeAndPeriodSelectors addForm
                    ++ productFormView aiProviders AddFormFieldChanged addForm
                    ++ [ div [ class "market-form-actions" ]
                            [ button [ onClick AddFormSubmitClicked, disabled (addForm.status == AccountsPanel.Submitting) ] [ text "Create" ]
                            , button [ onClick AddFormCancelClicked ] [ text "Cancel" ]
                            ]
                       , case addForm.status of
                            AccountsPanel.Errored err ->
                                span [ class "market-form-error" ] [ text err ]

                            _ ->
                                text ""
                       ]
                )
            ]
        ]


visibleProduct : Bool -> MarketProduct -> Bool
visibleProduct isAdmin product =
    isAdmin || product.delistedAt == Nothing


{-| One of the 4 `PurchaseType` sections (Media Storage / AI Access / Rellm Hosting / Extra
Features) -- an Admin always sees all 4 (empty ones read "You have not added any products of this
type yet."), a regular user only sees ones with at least one tier (see `Model` type's own module
doc on why: browsing is public, buying isn't). Tiers within a section are sorted cheapest-monthly
first, then annual by price, then indefinite/lifetime by price (`Market.periodSortOrder`).
-}
sectionView : Shared.Model -> Bool -> Bool -> Model -> List MarketProduct -> PurchaseType -> Html Msg
sectionView shared isPrimary isAdmin model products type_ =
    let
        tiers : List MarketProduct
        tiers =
            products
                |> List.filter (\p -> p.type_ == type_)
                |> List.sortWith
                    (\a b ->
                        case compare (Market.periodSortOrder a.period) (Market.periodSortOrder b.period) of
                            EQ ->
                                compare a.amount b.amount

                            order ->
                                order
                    )
    in
    if not isAdmin && List.isEmpty tiers then
        text ""

    else
        div [ class "market-section" ]
            [ div [ class "market-section-header" ]
                [ span [ class "market-section-emoji" ] [ text (Market.purchaseTypeEmoji type_) ]
                , div [ class "market-section-heading" ]
                    [ Html.h2 [] [ text (Market.purchaseTypeLabel type_) ]
                    , p [ class "market-section-description" ] [ text (Market.purchaseTypeDescription type_) ]
                    ]
                ]
            , if List.isEmpty tiers then
                p [ class "market-section-empty" ] [ text "You have not added any products of this type yet." ]

              else
                div [ class "market-tier-row" ] (List.map (tierCardView shared isPrimary isAdmin model) tiers)
            ]


{-| `isPrimary` decides how a tier's own link is built (see module doc): the browsed server's own
products link internally (`Route.toHref`, resolves against `browsingHost` for free by being a plain
relative URL); any other server's products link straight to that server's own
`https://{host}/market/product/{id}` instead, a real page navigation -- buying always has to happen
_on_ that server, not this one.
-}
productHref : Bool -> String -> MarketProduct -> String
productHref isPrimary host product =
    if isPrimary then
        Route.toHref (Route.Market__Product__ProductId_ { productId = product.id })

    else
        "https://" ++ host ++ "/market/product/" ++ product.id


tierCardView : Shared.Model -> Bool -> Bool -> Model -> MarketProduct -> Html Msg
tierCardView shared isPrimary isAdmin model product =
    case Dict.get product.id model.rowEdits of
        Just edit ->
            div [ class "market-tier market-tier-editing" ]
                (productFormView model.aiProviders (RowEditFieldChanged product.id) edit ++ [ rowEditActionsView product edit ])

        Nothing ->
            div [ class "market-tier" ]
                [ Html.a
                    [ class "market-tier-link"
                    , Html.Attributes.href (productHref isPrimary model.host product)
                    ]
                    [ span [ class "market-tier-price" ] [ text (Market.priceLabel product) ]
                    , span [ class "market-tier-name" ] [ text (Market.productName product) ]
                    , case Market.slotsAvailableText product of
                        Just slotsText ->
                            span [ class "market-tier-slots" ] [ text slotsText ]

                        Nothing ->
                            text ""
                    ]
                , permissionBadgesView (Market.permissionsForProduct product)
                , if product.delistedAt /= Nothing then
                    span [ class "market-tier-delisted" ] [ text "Delisted" ]

                  else if Market.isSoldOut product then
                    span [ class "market-tier-delisted" ] [ text "Sold Out" ]

                  else
                    text ""
                , if isAdmin then
                    div [ class "market-tier-admin-column" ]
                        [ div [ class "market-tier-admin-actions" ]
                        [ button [ onClick (EditProductClicked product) ] [ text "Edit" ]
                        , button [ onClick (RowDelistToggleClicked product) ]
                            [ text
                                (if product.delistedAt == Nothing then
                                    "Delist"

                                 else
                                    "Relist"
                                )
                            ]
                        ]
                        , appleProductView (appleConfig shared model.host) model product
                        ]

                  else if Market.isSoldOut product then
                    text ""

                  else
                    buyView shared model product
                ]


{-| `host`'s App Store settings, if it sells there. -}
appleConfig : Shared.Model -> String -> Maybe Proto.Rellm.AppleConfig
appleConfig shared host =
    RellmServers.knownConnectedRellmServer shared.accounts.servers host
        |> Maybe.andThen (\server -> (RellmServers.configurationOf server).marketSettings)
        |> Maybe.andThen .appleConfig
        |> Maybe.andThen
            (\config ->
                if config.appleEnabled then
                    Just config

                else
                    Nothing
            )


{-| Reading the App Store statuses again, and what went wrong with the last read (said once here, not on every product). -}
appleStatusesBarView : Model -> Html Msg
appleStatusesBarView model =
    if not model.appleStatusesAsked then
        text ""

    else
        div [ class "market-apple-price-sync" ]
            [ button
                [ onClick RefreshAppleStatusesClicked, disabled (model.appleStatusFetch == FetchingAppleStatuses) ]
                [ text
                    (if model.appleStatusFetch == FetchingAppleStatuses then
                        "Asking App Store Connect…"

                     else
                        "Refresh App Store Status"
                    )
                ]
            , case model.appleStatusFetch of
                AppleStatusesFailed err ->
                    small [ class "market-apple-price-hint market-apple-price-error" ]
                        [ text ("Couldn't read the App Store status. " ++ AppStoreConnect.errorText err) ]

                _ ->
                    text ""
            ]


{-| How a product stands in the App Store, as last read there. -}
appleStatusView : Model -> MarketProduct -> Html Msg
appleStatusView model product =
    case AppStoreConnect.statusOf model.appleStatuses product of
        Nothing ->
            text ""

        Just status ->
            let
                { state, next, price, needsSubmitting } =
                    AppStoreConnect.productStatus product status
            in
            div [ class "market-apple-status" ]
                [ span [ class "market-apple-status-state" ] [ text ("App Store: " ++ state) ]
                , optionalHint price
                , optionalHint next
                , if needsSubmitting then
                    AppStoreConnect.linksView [ AppStoreConnect.reviewHelpLink ]

                  else
                    text ""
                ]


optionalHint : Maybe String -> Html msg
optionalHint maybeText =
    case maybeText of
        Just hint ->
            small [ class "market-apple-price-hint" ] [ text hint ]

        Nothing ->
            text ""


{-| One button to create every product that isn't in the App Store yet, once the App Store is set up on the server's Market
tab. (Each product also has a button of its own.)
-}
createAllAppleProductsView : Maybe Proto.Rellm.AppleConfig -> Model -> List MarketProduct -> Html Msg
createAllAppleProductsView maybeAppleConfig model products =
    case ( maybeAppleConfig, AppStoreConnect.creatableProducts model.appleStatuses products ) of
        ( Just _, (_ :: _ :: _) as creatable ) ->
            div [ class "market-apple-price-sync" ]
                [ button
                    [ onClick (CreateAppleProductsClicked creatable), disabled (isCreatingAppleProduct model) ]
                    [ text
                        (if isCreatingAppleProduct model then
                            "Creating In App Store… (" ++ String.fromInt (List.length model.appleCreationQueue + 1) ++ " to go)"

                         else
                            "Create All " ++ String.fromInt (List.length creatable) ++ " In App Store"
                        )
                    ]
                ]

        _ ->
            text ""


{-| What an admin can do about a product in the App Store: have it created there, or, once it is, set its price. -}
appleProductView : Maybe Proto.Rellm.AppleConfig -> Model -> MarketProduct -> Html Msg
appleProductView maybeAppleConfig model product =
    case maybeAppleConfig of
        Nothing ->
            applePriceSyncView model product

        Just config ->
            let
                creation : Maybe AppleCreation
                creation =
                    Dict.get product.id model.appleCreations

                -- An ID typed in by hand may name nothing yet (the price button finds that out), or something half made.
                isMissing : Bool
                isMissing =
                    case ( creation, Dict.get product.id model.applePriceSyncs ) of
                        ( Just (CreateAppleProductFailed _), _ ) ->
                            True

                        ( _, Just (SyncApplePriceFailed err) ) ->
                            String.contains "app_store_product_not_found" err

                        _ ->
                            False
            in
            div [ class "market-apple-price-sync" ]
                [ appleStatusView model product
                , if AppStoreConnect.canCreate model.appleStatuses product || (isMissing && product.currency == Market.usdCurrencyCode) then
                    button
                        [ onClick (CreateAppleProductsClicked [ product ])
                        , disabled (isCreatingAppleProduct model)
                        , title "Creates this product in App Store Connect, with its name, countries and prices (the web price plus 18%)."
                        ]
                        [ text
                            (if creation == Just CreatingAppleProduct then
                                "Creating In App Store…"

                             else
                                "Create In App Store"
                            )
                        ]

                  else
                    text ""
                , appleCreationResultView creation
                , applePriceSyncView model product
                , if String.isEmpty product.appleProductId then
                    text ""

                  else
                    AppStoreConnect.linksView
                        [ AppStoreConnect.productsLink config.appleAppId
                            (if product.period == PURCHASEPERIODINDEFINITE then
                                AppStoreConnect.InAppPurchase

                             else
                                AppStoreConnect.Subscription
                            )
                        ]
                ]


appleCreationResultView : Maybe AppleCreation -> Html Msg
appleCreationResultView creation =
    case creation of
        Just (CreatedAppleProduct response) ->
            small [ class "market-apple-price-hint" ]
                [ text
                    (if response.alreadyExisted then
                        "It was in the App Store already; anything missing was added."

                     else
                        "Created in the App Store."
                    )
                ]

        Just (CreateAppleProductFailed err) ->
            small [ class "market-apple-price-hint market-apple-price-error" ] [ text (AppStoreConnect.errorText err) ]

        _ ->
            text ""


{-| An admin's "Set App Store Price" button for a product sold in the iOS app, and what came of the last try. The server sets
the price through the App Store Connect API (needs the API key on the server's Market tab) and says which price point it
chose -- the lowest one Apple sells at or above the target, which can be a little over it.
-}
applePriceSyncView : Model -> MarketProduct -> Html Msg
applePriceSyncView model product =
    if String.isEmpty product.appleProductId then
        text ""

    else
        let
            syncing : Bool
            syncing =
                Dict.get product.id model.applePriceSyncs == Just SyncingApplePrice
        in
        div [ class "market-apple-price-sync" ]
            [ button
                [ onClick (SyncApplePriceClicked product)
                , disabled syncing
                , title "Sets the US App Store price. For a one-time product this replaces its whole price schedule in App Store Connect (regional overrides and scheduled changes are removed)."
                ]
                [ text
                    (if syncing then
                        "Setting App Store Price…"

                     else
                        "Set App Store Price"
                    )
                ]
            , case Dict.get product.id model.applePriceSyncs of
                Just (SyncedApplePrice response) ->
                    small [ class "market-apple-price-hint" ]
                        [ text
                            ("Set to "
                                ++ Market.formatAmount (Conversions.int64ToInt response.price) product.currency
                                ++ " in the US App Store"
                                ++ (if response.price /= response.requestedPrice then
                                        " (the closest price Apple sells above " ++ Market.formatAmount (Conversions.int64ToInt response.requestedPrice) product.currency ++ ")"

                                    else
                                        ""
                                   )
                                ++ (if response.existingSubscribersKeepPrice then
                                        ". People already subscribed keep their price."

                                    else
                                        "."
                                   )
                            )
                        ]

                Just (SyncApplePriceFailed err) ->
                    small [ class "market-apple-price-hint market-apple-price-error" ] [ text (AppStoreConnect.errorText err) ]

                _ ->
                    text ""
            ]


{-| The extra `Permission`s a tier grants, as the same read-only badge chips
`Components.Pages.UserProfilePage`'s own permissions section uses -- `text ""` (nothing rendered)
for a tier with none (every `PurchaseType` except `PERMISSIONS_ACCESS`).
-}
permissionBadgesView : List Permission -> Html msg
permissionBadgesView permissions =
    if List.isEmpty permissions then
        text ""

    else
        div [ class "permission-badges market-tier-permissions" ]
            (permissions |> List.map (\permission -> span [ class "permission-badge" ] [ text (Users.permissionText permission) ]))


{-| Whether anyone is signed in on `host` at all -- gates `buyView`'s "Buy" button (a signed-out
click would otherwise just fail with a confusing `NetworkError`, since `Market.makeMarketPurchase`
is always authenticated -- see `Shared.AccountsPanel.performWithAccountServer`).
-}
signedIn : Shared.Model -> String -> Bool
signedIn shared host =
    RellmAccounts.enabledRellmAccountForServer shared.accounts.accounts host /= Nothing


{-| Whether Market itself is open for `host` at all -- `market_settings.enabled` (see that field's
own proto doc). Checked first in `buyView`, ahead of `stripeConfigured` and `signedIn`, since a
closed Market makes both of those moot. Defaults to `True` (don't block the Buy button) whenever
`host` isn't yet a known/connected server or hasn't reported `marketSettings` at all -- mirrors
`Components.Pages.ProductPage.stripeConfigured`'s own "unknown isn't the same as definitely not
configured" reasoning. In practice this only ever matters for the primary (browsed) host's own
instance -- `Pages.Market.marketEnabledHosts` already filters any _other_ federated server out of
the page entirely once its own `market_settings.enabled` goes false, so a `MarketPage` instance for
one only exists here while it's still enabled.
-}
marketEnabled : Shared.Model -> String -> Bool
marketEnabled shared host =
    RellmServers.knownConnectedRellmServer shared.accounts.servers host
        |> Maybe.map
            (\server ->
                (RellmServers.configurationOf server).marketSettings
                    |> Maybe.map .enabled
                    |> Maybe.withDefault True
            )
        |> Maybe.withDefault True


{-| Whether Stripe is actually usable on `host` right now -- `market_settings.stripe_configured`.
Mirrors `Components.Pages.ProductPage.stripeConfigured` exactly, just parameterized over `host`
(a `MarketPage` instance can be for any federated server, not just the one being browsed) instead of
always reading `shared.accounts.browsingHost`.
-}
stripeConfigured : Shared.Model -> String -> Bool
stripeConfigured shared host =
    RellmServers.knownConnectedRellmServer shared.accounts.servers host
        |> Maybe.map
            (\server ->
                (RellmServers.configurationOf server).marketSettings
                    |> Maybe.map .stripeConfigured
                    |> Maybe.withDefault True
            )
        |> Maybe.withDefault True


buyView : Shared.Model -> Model -> MarketProduct -> Html Msg
buyView shared model product =
    if not (marketEnabled shared model.host) then
        div [ class "market-tier-buy" ]
            [ button [ disabled True ] [ text "Buy" ]
            , p [ class "market-tier-buy-note" ] [ text "Market is not currently open." ]
            ]

    else if not (stripeConfigured shared model.host) then
        div [ class "market-tier-buy" ]
            [ button [ disabled True ] [ text "Buy" ]
            , p [ class "market-tier-buy-note" ] [ text "Stripe is not configured." ]
            ]

    else if not (signedIn shared model.host) then
        loginPromptView

    else
        let
            purchaseState : Market.PurchaseState
            purchaseState =
                Dict.get product.id model.purchases |> Maybe.withDefault Market.PurchaseIdle
        in
        div [ class "market-tier-buy" ]
            ((if product.type_ == PURCHASETYPERELLMHOSTING then
                [ hostingFormView product.id (Dict.get product.id model.hostingForms |> Maybe.withDefault Market.defaultHostingForm) ]

              else
                []
             )
                ++ [ button
                        [ onClick (BuyClicked product), disabled (purchaseState == Market.PurchaseSubmitting) ]
                        [ text
                            (if purchaseState == Market.PurchaseSubmitting then
                                "Starting checkout…"

                             else
                                "Buy"
                            )
                        ]
                   , case purchaseState of
                        Market.PurchaseErrored err ->
                            span [ class "market-purchase-error" ] [ text err ]

                        Market.PurchaseResumed ->
                            span [ class "market-purchase-resumed" ] [ text "Subscription resumed -- you'd already paid for this period, so nothing was charged." ]

                        _ ->
                            text ""
                   ]
            )


{-| Shown instead of a "Buy" button (and, for `RELLM_HOSTING`, its domain/contact/notes form) when
nobody's signed in -- mirrors `Components.ServerDependentView`'s own "connect to proceed" prompt
styling, but opens the Accounts Panel (the app's only Login/Create Account entry point -- there's no
dedicated route) rather than connecting a server.
-}
loginPromptView : Html Msg
loginPromptView =
    div [ class "market-tier-login-prompt" ]
        [ p [] [ text "Create Account or Login to proceed." ]
        , button [ onClick LoginClicked ] [ text "Login" ]
        ]


hostingFormView : String -> Market.HostingForm -> Html Msg
hostingFormView productId hostingForm =
    div [ class "market-hosting-form" ]
        [ input
            [ placeholder "Domain (e.g. myband.rellm.org)"
            , value hostingForm.domain
            , onInput (HostingFieldChanged productId (\f text -> { f | domain = text }))
            ]
            []
        , input
            [ placeholder "Contact Email"
            , value hostingForm.contactEmail
            , onInput (HostingFieldChanged productId (\f text -> { f | contactEmail = text }))
            ]
            []
        , textarea
            [ placeholder "Additional Information"
            , value hostingForm.additionalInformation
            , onInput (HostingFieldChanged productId (\f text -> { f | additionalInformation = text }))
            ]
            []
        ]


typeAndPeriodSelectors : ProductForm -> List (Html Msg)
typeAndPeriodSelectors form =
    [ select [ onInput AddFormTypeChanged ]
        (Market.allPurchaseTypes
            |> List.map (\t -> option [ value (purchaseTypeToString t), selected (form.type_ == t) ] [ text (Market.purchaseTypeLabel t) ])
        )
    , select [ onInput AddFormPeriodChanged ]
        [ option [ value (purchasePeriodToString PURCHASEPERIODMONTHLY), selected (form.period == PURCHASEPERIODMONTHLY) ] [ text "Monthly" ]
        , option [ value (purchasePeriodToString PURCHASEPERIODANNUAL), selected (form.period == PURCHASEPERIODANNUAL) ] [ text "Yearly" ]
        , option [ value (purchasePeriodToString PURCHASEPERIODINDEFINITE), selected (form.period == PURCHASEPERIODINDEFINITE) ] [ text "One-Time" ]
        ]
    ]


{-| The App Store product ID input (blank = not sold in the iOS app), with the price the server
expects the App Store listing to have: Apple keeps 15% of what it charges, so the target is 18%
above the regular price (`Market.appleTargetAmount`, mirroring the server's `apple_price`). The
server can set it for the admin ("Set App Store Price" on the product, with an App Store Connect API key saved on
the server's Market tab) or the admin picks the matching tier in App Store Connect by hand. Left blank, "Create In App Store" on the product
makes the in-app purchase and fills the ID in.
-}
appleProductIdField : ((ProductForm -> String -> ProductForm) -> String -> msg) -> ProductForm -> List (Html msg)
appleProductIdField change form =
    let
        amount : Int
        amount =
            Maybe.withDefault 0 (String.toInt form.amountText)
    in
    [ input
        [ placeholder "App Store product ID (blank = not sold there yet)"
        , value form.appleProductIdText
        , onInput (change (\f text -> { f | appleProductIdText = text }))
        ]
        []
    , if String.trim form.appleProductIdText /= "" && amount > 0 then
        small [ class "market-apple-price-hint" ]
            [ text
                ("Set the App Store price to "
                    ++ Market.formatAmount (Market.appleTargetAmount amount) form.currency
                    ++ " (18% above "
                    ++ Market.formatAmount amount form.currency
                    ++ ", to cover Apple's 15% fee)."
                )
            ]

      else
        text ""
    ]


{-| The fields common to every `ProductForm` use, whether creating (`AddFormFieldChanged`, no
`productId`) or editing an existing row (`RowEditFieldChanged productId`) -- `change` abstracts over
that difference, same shape as `AIProviderGrantForm`'s own per-provider `Dict` update helpers.
-}
productFormView : AiProvidersState -> ((ProductForm -> String -> ProductForm) -> String -> msg) -> ProductForm -> List (Html msg)
productFormView aiProviders change form =
    span [ class "market-form-price-row" ]
        [ input
            [ placeholder (Market.amountInputLabel form.currency)
            , value form.amountText
            , onInput (change (\f text -> { f | amountText = text }))
            ]
            []
        , select [ onInput (change (\f text -> { f | currency = String.toInt text |> Maybe.withDefault f.currency })) ]
            (Market.allCurrencies
                |> List.map
                    (\c ->
                        option [ value (String.fromInt c.code), selected (c.code == form.currency) ] [ text (Market.currencyLabel c.code) ]
                    )
            )
        ]
        :: input
            [ type_ "number"
            , placeholder "Available Slots (blank/0 = unlimited)"
            , value form.availableCountText
            , onInput (change (\f text -> { f | availableCountText = text }))
            ]
            []
        :: appleProductIdField change form
        ++ (case form.type_ of
                PURCHASETYPEMEDIASTORAGE ->
                    [ byteSizeSelectorView change
                        "Storage Allocation"
                        form
                        .mediaAllocationText
                        (\f text -> { f | mediaAllocationText = text })
                        .mediaAllocationUnit
                        (\f unit -> { f | mediaAllocationUnit = unit })
                    ]

                PURCHASETYPEAIGRANTS ->
                    aiGrantsFormView aiProviders change form

                PURCHASETYPERELLMHOSTING ->
                    [ byteSizeSelectorView change
                        "Database Size"
                        form
                        .hostingDbSizeText
                        (\f text -> { f | hostingDbSizeText = text })
                        .hostingDbSizeUnit
                        (\f unit -> { f | hostingDbSizeUnit = unit })
                    , byteSizeSelectorView change
                        "Object Storage Size"
                        form
                        .hostingObjectStorageSizeText
                        (\f text -> { f | hostingObjectStorageSizeText = text })
                        .hostingObjectStorageSizeUnit
                        (\f unit -> { f | hostingObjectStorageSizeUnit = unit })
                    , textarea
                        [ placeholder "Additional Description (Markdown, shown below the canned description)"
                        , value form.hostingAdditionalDescription
                        , onInput (change (\f text -> { f | hostingAdditionalDescription = text }))
                        ]
                        []
                    ]

                PURCHASETYPEPERMISSIONSACCESS ->
                    permissionsFormView change form

                PURCHASETYPESUBDOMAIN ->
                    [ p [ class "market-form-hint" ] [ text "A subdomain has no settings of its own -- the buyer's username becomes the subdomain." ] ]

                PurchaseTypeUnrecognized_ _ ->
                    []
           )


{-| The AI Access form fields: a `<select>` of the Admin's own `AIProvider`s (from
`Components.AIProviders.getAIProviders`, fetched once at `init` -- see `AiProvidersState`), then a
checkbox per `AIModel` that provider offers (multi-select, per Jon's own ask), then the Tokens
field. Replaces the old raw "AI Provider ID"/"Model Names (comma-separated)" text inputs -- an
Admin picks from what they actually have instead of hand-typing an id/name that has to match
exactly. Picking a different provider clears any already-checked models (a model name is only
meaningful relative to its own provider).
-}
aiGrantsFormView : AiProvidersState -> ((ProductForm -> String -> ProductForm) -> String -> msg) -> ProductForm -> List (Html msg)
aiGrantsFormView aiProviders change form =
    case aiProviders of
        AiProvidersNotLoaded ->
            [ p [ class "market-form-hint" ] [ text "AI providers aren't loaded." ] ]

        AiProvidersLoading ->
            [ p [ class "market-form-hint" ] [ text "Loading your AI providers…" ] ]

        AiProvidersErrored err ->
            [ p [ class "market-form-error" ] [ text ("Couldn't load AI providers: " ++ err) ] ]

        AiProvidersLoaded [] _ ->
            [ p [ class "market-form-hint" ] [ text "You have no AI providers configured yet -- add one on your profile first." ] ]

        AiProvidersLoaded providers aiModels ->
            [ select
                [ onInput (change (\f id -> { f | aiProviderId = id, aiModelNames = [] })) ]
                (option [ value "", selected (form.aiProviderId == "") ] [ text "Select an AI Provider" ]
                    :: (providers |> List.map (\provider -> option [ value provider.id, selected (provider.id == form.aiProviderId) ] [ text provider.name ]))
                )
            , if form.aiProviderId == "" then
                text ""

              else
                let
                    modelsForSelectedProvider : List AIModel
                    modelsForSelectedProvider =
                        aiModels |> List.filter (\m -> (m.provider |> Maybe.map .id) == Just form.aiProviderId)
                in
                if List.isEmpty modelsForSelectedProvider then
                    p [ class "market-form-hint" ] [ text "This provider has no models yet." ]

                else
                    div [ class "market-form-ai-models" ]
                        (modelsForSelectedProvider
                            |> List.map
                                (\aiModel ->
                                    label [ class "market-form-ai-model-option" ]
                                        [ input
                                            [ type_ "checkbox"
                                            , checked (List.member aiModel.modelName form.aiModelNames)
                                            , onClick (change (\f _ -> toggleAiModel aiModel.modelName f) "")
                                            ]
                                            []
                                        , text (Market.aiModelDisplayName aiModel.modelName)
                                        ]
                                )
                        )
            , input [ placeholder "Tokens", value form.aiTokens, onInput (change (\f text -> { f | aiTokens = text })) ] []
            ]


{-| Toggles `modelName` in `form.aiModelNames` -- add if absent, remove if present. Used by
`aiGrantsFormView`'s per-model checkboxes.
-}
toggleAiModel : String -> ProductForm -> ProductForm
toggleAiModel modelName form =
    { form
        | aiModelNames =
            if List.member modelName form.aiModelNames then
                List.filter ((/=) modelName) form.aiModelNames

            else
                form.aiModelNames ++ [ modelName ]
    }


{-| The Extra Features form -- a Name field and a Markdown Description field (both required
server-side: `CreateMarketProduct`/`UpdateMarketProduct` reject a blank `name` with `name_required`,
see `PermissionsAccessSubscriptionDetails.name`'s own proto doc), since unlike the other three
`PurchaseType`s' implicitly-computed display name/description (`Components.Market.productName`/
`productDescription`), a permissions bundle can be any admin-chosen set with no generically-derivable
name -- an admin has to author both by hand here. Followed by the permissions editor itself: the
same add-via-dropdown/remove-via-×-badge pattern `Components.Pages.UserProfilePage.permissionsSection`'s
edit mode uses (mirrors `permissionEditBadge`/the "Add Permission" `<select>`+button there almost
exactly), rather than the free-text comma-separated field this used to be -- picking from
`Components.Users.allPermissions` means an admin can't typo a permission name into something that
silently grants nothing.
-}
permissionsFormView : ((ProductForm -> String -> ProductForm) -> String -> msg) -> ProductForm -> List (Html msg)
permissionsFormView change form =
    [ input
        [ placeholder "Name (e.g. \"Facebook Sync Access\")"
        , value form.permissionsName
        , onInput (change (\f text -> { f | permissionsName = text }))
        ]
        []
    , textarea
        [ placeholder "Description (Markdown)"
        , value form.permissionsDescription
        , onInput (change (\f text -> { f | permissionsDescription = text }))
        ]
        []
    , div [ class "permission-badges" ]
        (form.permissions
            |> List.map
                (\permission ->
                    span [ class "permission-badge editable" ]
                        [ text (Users.permissionText permission)
                        , button
                            [ class "permission-remove"
                            , onClick (change (\f _ -> removePermission permission f) "")
                            , title ("Remove " ++ Users.permissionText permission)
                            ]
                            [ text "×" ]
                        ]
                )
        )
    , div [ class "market-form-permissions-add" ]
        [ select [ onInput (change (\f text -> { f | permissionAddSelection = Users.permissionFromText text })) ]
            (addablePermissions form.permissions
                |> List.map
                    (\permission ->
                        option
                            [ value (Users.permissionText permission), selected (form.permissionAddSelection == Just permission) ]
                            [ text (Users.permissionText permission) ]
                    )
            )
        , button
            [ onClick (change (\f _ -> addSelectedPermission f) "")
            , disabled (form.permissionAddSelection == Nothing)
            ]
            [ text "Add Permission" ]
        ]
    ]


{-| Mirrors `Components.Pages.UserProfilePage.resolveAddSelection`/`addablePermissions` exactly --
keeps the "Add Permission" `<select>`'s selection valid as `form.permissions` changes (falls back to
the first still-addable permission, `Nothing` once every permission's already added).
-}
removePermission : Permission -> ProductForm -> ProductForm
removePermission permission form =
    let
        remaining : List Permission
        remaining =
            List.filter ((/=) permission) form.permissions
    in
    { form | permissions = remaining, permissionAddSelection = resolveAddSelection form.permissionAddSelection remaining }


addSelectedPermission : ProductForm -> ProductForm
addSelectedPermission form =
    case form.permissionAddSelection of
        Just permission ->
            let
                updated : List Permission
                updated =
                    form.permissions ++ [ permission ]
            in
            { form | permissions = updated, permissionAddSelection = resolveAddSelection Nothing updated }

        Nothing ->
            form


addablePermissions : List Permission -> List Permission
addablePermissions pending =
    Users.allPermissions |> List.filter (\permission -> not (List.member permission pending))


resolveAddSelection : Maybe Permission -> List Permission -> Maybe Permission
resolveAddSelection current pending =
    let
        available : List Permission
        available =
            addablePermissions pending
    in
    case current of
        Just permission ->
            if List.member permission available then
                Just permission

            else
                List.head available

        Nothing ->
            List.head available


rowEditActionsView : MarketProduct -> ProductForm -> Html Msg
rowEditActionsView product edit =
    div [ class "market-form-actions" ]
        [ button [ onClick (RowEditSaveClicked product), disabled (edit.status == AccountsPanel.Submitting) ] [ text "Save" ]
        , button [ onClick (RowEditCancelClicked product.id) ] [ text "Cancel" ]
        , case edit.status of
            AccountsPanel.Errored err ->
                span [ class "market-form-error" ] [ text err ]

            _ ->
                text ""
        ]


subscriptions : Model -> Sub Msg
subscriptions =
    always Sub.none


fromShared : Shared.Msg -> Msg
fromShared =
    SharedMsgReceived
