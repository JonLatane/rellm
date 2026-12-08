-- What a purchase attempt must remember until its first transaction is redeemed:
-- * `apple_product_id`: the App Store product the attempt was made for. The catalog may change before (or while) the buyer pays;
--   what Apple charged for is judged against what was promised when the attempt began, not against today's mapping.
-- * `revoked_original_transaction_id`: Apple told the server this purchase was refunded/revoked before anything redeemed it, so
--   the (still validly signed) original receipt must not fulfill it afterwards.
-- * `auto_renew_off`: the buyer turned auto-renew off before the first transaction was redeemed; the subscription is created
--   already canceled (but paid up to the end of its period).
ALTER TABLE apple_purchase_intents ADD COLUMN apple_product_id VARCHAR NOT NULL DEFAULT '';
ALTER TABLE apple_purchase_intents ALTER COLUMN apple_product_id DROP DEFAULT;
ALTER TABLE apple_purchase_intents ADD COLUMN revoked_original_transaction_id VARCHAR;
ALTER TABLE apple_purchase_intents ADD COLUMN auto_renew_off BOOLEAN NOT NULL DEFAULT FALSE;
