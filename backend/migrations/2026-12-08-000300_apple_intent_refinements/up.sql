-- A pre-redemption refund remembers the refunded *transaction* (not the whole subscription), so a different, still-paid period
-- of the same subscription can still be redeemed; and a renewal-setting notice only wins over an older one.
ALTER TABLE apple_purchase_intents RENAME COLUMN revoked_original_transaction_id TO revoked_transaction_id;
ALTER TABLE apple_purchase_intents ADD COLUMN auto_renew_signed_at TIMESTAMP;
-- `count_open_apple_intents`: unredeemed attempts of one product, newest first.
CREATE INDEX apple_purchase_intents_open_by_product ON apple_purchase_intents (product_id, created_at) WHERE subscription_id IS NULL;
