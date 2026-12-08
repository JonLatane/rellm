-- Every transaction Apple refunded or revoked (remembered whether or not the server had recorded it yet), so that no signed copy of
-- it -- from the app or a notification, as a first purchase or a renewal -- is ever recorded as paid. A reversed refund removes it.
CREATE TABLE apple_revoked_transactions (
    transaction_id VARCHAR PRIMARY KEY,
    original_transaction_id VARCHAR NOT NULL,
    created_at TIMESTAMP NOT NULL DEFAULT NOW()
);
ALTER TABLE apple_purchase_intents DROP COLUMN revoked_transaction_id;
