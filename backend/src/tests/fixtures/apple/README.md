Test-only certificates standing in for Apple's chain (`logic::market::apple_jws`), valid for 100 years:

* `root.der` (P-384, self-signed) -> `inter.der` (P-384, carries Apple's intermediate marker OID `1.2.840.113635.100.6.2.1`)
  -> `leaf.der` (P-256, carries the leaf marker OID `1.2.840.113635.100.6.11.1`); `leaf_key.pk8` is the leaf's private key
  (PKCS#8), used by the specs to sign transactions. `leaf_unmarked.der` is the same leaf key certified *without* the marker.
* `evil_root.der` is an unrelated self-signed root with the same subject name as `root.der`.

Generated once with `openssl`; the private keys of the root and intermediate were discarded (nothing needs them again).
These are public test fixtures, not secrets.
