-- Whether auto-renew is off belongs to Apple's subscription (one original transaction ID), not to the purchase attempt it was
-- stored on: one attempt can be paid for by two Apple Accounts, and one subscription can have several attempts. `signed_at` is
-- when Apple signed the latest notice of it (or made the latest purchase, which turns it on): an older one changes nothing.
CREATE TABLE apple_renewal_settings (
  original_transaction_id VARCHAR PRIMARY KEY,
  auto_renew_off BOOLEAN NOT NULL,
  signed_at TIMESTAMP NOT NULL
);
INSERT INTO apple_renewal_settings (original_transaction_id, auto_renew_off, signed_at)
  SELECT DISTINCT ON (1) split_part(s.apple_original_transaction_id, ':', 1), i.auto_renew_off, i.auto_renew_signed_at
  FROM apple_purchase_intents i JOIN market_subscriptions s ON s.id = i.subscription_id
  WHERE s.apple_original_transaction_id IS NOT NULL AND i.auto_renew_signed_at IS NOT NULL
  ORDER BY 1, i.auto_renew_signed_at DESC;
ALTER TABLE apple_purchase_intents DROP COLUMN auto_renew_off, DROP COLUMN auto_renew_signed_at;
