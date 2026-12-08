-- App Store (StoreKit) purchases for the Market, bought in the native iOS/macOS app (`PAYMENT_PROVIDER_APPLE`, `market.proto`).
--
-- * `market_products.apple_product_id`: the product's in-app purchase identifier in App Store Connect (NULL = not sold there).
-- * `market_subscriptions.apple_original_transaction_id`: Apple's id of the subscription's first transaction, the same on
--   every renewal -- what makes a subscription "billed by Apple" and what later transactions/notifications find it by.
-- * `market_purchases.apple_transaction_id`: one per billing event (a purchase or a renewal); unique, so redeeming or
--   being notified of the same transaction twice records it once.
-- * `market_payments.apple_transaction_id`: which transaction a payment (or its refund) is for.
-- * `apple_purchase_intents`: a purchase attempt handed out by `MakeMarketPurchase`. Its `token` is a random UUID the app gives
--   StoreKit as the purchase's `appAccountToken`; Apple repeats it in every transaction of the purchase, so it is how a signed
--   transaction is tied to the buyer, the product and (for hosting) the details the buyer entered -- including renewals that
--   arrive from Apple's notifications while the app isn't running.
ALTER TABLE market_products ADD COLUMN apple_product_id VARCHAR;
CREATE UNIQUE INDEX market_products_apple_product_id_key
    ON market_products (apple_product_id) WHERE apple_product_id IS NOT NULL;

ALTER TABLE market_subscriptions ADD COLUMN apple_original_transaction_id VARCHAR;
CREATE UNIQUE INDEX market_subscriptions_apple_original_transaction_id_key
    ON market_subscriptions (apple_original_transaction_id) WHERE apple_original_transaction_id IS NOT NULL;

ALTER TABLE market_purchases ADD COLUMN apple_transaction_id VARCHAR;
CREATE UNIQUE INDEX market_purchases_apple_transaction_id_key
    ON market_purchases (apple_transaction_id) WHERE apple_transaction_id IS NOT NULL;

ALTER TABLE market_payments ADD COLUMN apple_transaction_id VARCHAR;

CREATE TABLE apple_purchase_intents (
    token VARCHAR PRIMARY KEY,
    buyer_id BIGINT NOT NULL REFERENCES users (id) ON DELETE CASCADE,
    product_id BIGINT NOT NULL REFERENCES market_products (id) ON DELETE CASCADE,
    -- `RellmHostingPurchaseDetails`, for a hosting product.
    hosting_details JSONB,
    -- Set once a transaction redeemed it: the subscription it became (NULL while the attempt is still open).
    subscription_id BIGINT REFERENCES market_subscriptions (id) ON DELETE SET NULL,
    created_at TIMESTAMP NOT NULL DEFAULT NOW()
);
CREATE INDEX apple_purchase_intents_buyer_id_idx ON apple_purchase_intents (buyer_id);
