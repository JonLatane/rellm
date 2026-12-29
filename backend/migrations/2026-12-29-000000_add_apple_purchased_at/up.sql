-- When Apple made the purchase (`purchaseDate` of its transaction): tells which of two purchases sharing one original transaction
-- ID is the newer, however late either is reported. NULL for Stripe's, and for App Store ones recorded before this.
ALTER TABLE market_purchases ADD COLUMN apple_purchased_at TIMESTAMP;
