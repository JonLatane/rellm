ALTER TABLE apple_purchase_intents ADD COLUMN auto_renew_off BOOLEAN NOT NULL DEFAULT FALSE, ADD COLUMN auto_renew_signed_at TIMESTAMP;
UPDATE apple_purchase_intents i SET auto_renew_off = r.auto_renew_off, auto_renew_signed_at = r.signed_at
  FROM market_subscriptions s JOIN apple_renewal_settings r
    ON r.original_transaction_id = split_part(s.apple_original_transaction_id, ':', 1)
  WHERE s.id = i.subscription_id;
DROP TABLE apple_renewal_settings;
