#!/bin/bash
# deploys/app_store_connect_key.sh, run through the Makefile as `rellm deploy app_store_connect_key` does, with a stub kubectl:
# the right secret and restart, the key saved for the next server, bad input refused before the cluster, a dry run that changes
# nothing.
. "$(dirname "$0")/lib.sh"
sandbox_init
begin "App Store Connect key"

src="$SANDBOX/downloads"; mkdir -p "$src"
p8() { openssl ecparam -genkey -name prime256v1 -noout 2>/dev/null | openssl pkcs8 -topk8 -nocrypt > "$1"; }
key="$src/AuthKey_AAAAAAAAAA.p8"; p8 "$key"
export KEYS_DIR="$SANDBOX/keys"
ISSUER=57246542-96fe-1a63-e053-0824d011072a
exists() { if [[ -e "$1" ]]; then echo present; else echo absent; fi; }
perms() { ls -ld "$1" | cut -c1-10; }

mk app_store_connect_key_plan CONNECT_KEY="$key" CONNECT_ISSUER_ID=$ISSUER
check_status "plan needs no NAMESPACE and succeeds" 0 "$STATUS"
check_contains "plan names the key and issuer" "$OUT" "key AAAAAAAAAA, issuer $ISSUER"
check_contains "plan shows the secret" "$OUT" "create secret generic rellm-app-store-connect"
check_not_contains "plan prints no private key" "$OUT" "BEGIN PRIVATE KEY"
check_not_contains "plan touches no cluster" "$(stub_calls)" "kubectl"
check_eq "plan writes nothing" "absent" "$(exists "$KEYS_DIR")"

mk app_store_connect_key CONNECT_KEY="$key" CONNECT_ISSUER_ID=$ISSUER
check_nonzero "applying needs a NAMESPACE" "$STATUS"
mk app_store_connect_key NAMESPACE=my-site
check_nonzero "no key at all is refused" "$STATUS"
check_contains "... saying where to make one" "$OUT" "https://appstoreconnect.apple.com/access/integrations/api"
mk app_store_connect_key NAMESPACE=my-site CONNECT_KEY="$key"
check_nonzero "a key needs an issuer ID" "$STATUS"
mk app_store_connect_key NAMESPACE=my-site CONNECT_KEY="$key" CONNECT_ISSUER_ID=ABCDE12345
check_nonzero "a malformed issuer ID (a team ID, say) is refused" "$STATUS"
echo "not a key" > "$src/AuthKey_CCCCCCCCCC.p8"
mk app_store_connect_key NAMESPACE=my-site CONNECT_KEY="$src/AuthKey_CCCCCCCCCC.p8" CONNECT_ISSUER_ID=$ISSUER
check_nonzero "a file that isn't a .p8 key is refused" "$STATUS"
cp "$key" "$src/renamed.p8"
mk app_store_connect_key NAMESPACE=my-site CONNECT_KEY="$src/renamed.p8" CONNECT_ISSUER_ID=$ISSUER
check_nonzero "a renamed key needs its key ID" "$STATUS"
mk app_store_connect_key NAMESPACE=my-site CONNECT_KEY="$src/missing.p8" CONNECT_ISSUER_ID=$ISSUER
check_nonzero "a missing file is refused" "$STATUS"
check_not_contains "none of those reached the cluster" "$(stub_calls)" "kubectl"
mkdir -p "$KEYS_DIR/push/apns"; cp "$key" "$KEYS_DIR/push/apns/"
mk app_store_connect_key NAMESPACE=my-site CONNECT_KEY="$key" CONNECT_ISSUER_ID=$ISSUER
check_nonzero "the saved Apple Push key is refused" "$STATUS"
check_contains "... by name" "$OUT" "is your Apple Push key"
rm -rf "$KEYS_DIR"

reset_stub_log
mk app_store_connect_key NAMESPACE=my-site CONNECT_KEY="$key" CONNECT_ISSUER_ID=$ISSUER
check_status "applies the key" 0 "$STATUS"
calls="$(stub_calls)"
saved="$KEYS_DIR/app-store-connect/AuthKey_AAAAAAAAAA.p8"
check_contains "creates the secret, the key as a file" "$calls" \
  "kubectl -n my-site create secret generic rellm-app-store-connect --from-literal=issuer-id=$ISSUER --from-literal=key-id=AAAAAAAAAA --from-file=private-key=$saved --dry-run=client -o yaml"
check_contains "... in the cluster" "$calls" "kubectl -n my-site create -f -"
check_contains "restarts the server" "$calls" "kubectl -n my-site rollout restart deployment rellm"
check_contains "waits for the rollout" "$calls" "kubectl -n my-site rollout status deployment rellm"
check_not_contains "no private key in the output or kubectl's arguments" "$calls$OUT" "BEGIN PRIVATE KEY"
check_eq "the saved key is private" "-rw------- drwx------" "$(perms "$saved") $(perms "$KEYS_DIR/app-store-connect")"
# (The stub cluster's deployment has no variables at all.)
check_contains "an out-of-date manifest is pointed out" "$OUT" "rellm deploy update_backend_manifest -n my-site"

# The next server needs only its namespace.
reset_stub_log
mk app_store_connect_key NAMESPACE=other
check_status "applies the saved key to another server" 0 "$STATUS"
check_contains "... with the saved issuer ID" "$(stub_calls)" "kubectl -n other create secret generic rellm-app-store-connect --from-literal=issuer-id=$ISSUER --from-literal=key-id=AAAAAAAAAA"

# A newer key replaces the saved one, which is kept aside; the issuer ID stays.
p8 "$src/AuthKey_DDDDDDDDDD.p8"
mk app_store_connect_key NAMESPACE=my-site CONNECT_KEY="$src/AuthKey_DDDDDDDDDD.p8"
check_status "applies a replacement key" 0 "$STATUS"
check_eq "... saved in the old one's place" "present absent present" \
  "$(exists "$KEYS_DIR/app-store-connect/AuthKey_DDDDDDDDDD.p8") $(exists "$saved") $(exists "$saved.old")"
# A corrected key ID renames the saved key.
mk app_store_connect_key NAMESPACE=my-site CONNECT_KEY_ID=EEEEEEEEEE
check_eq "a corrected key ID is saved" "0 present absent" \
  "$STATUS $(exists "$KEYS_DIR/app-store-connect/AuthKey_EEEEEEEEEE.p8") $(exists "$KEYS_DIR/app-store-connect/AuthKey_DDDDDDDDDD.p8")"

# An existing secret is replaced whole.
cat > "$SANDBOX/bin/kubectl" <<'STUB'
#!/bin/bash
echo "kubectl $*" >> "$STUB_LOG"
case "$*" in
  *"get secret"*) echo secret/rellm-app-store-connect ;;
  *"get deployment"*) echo APP_STORE_CONNECT_ISSUER_ID APP_STORE_CONNECT_KEY_ID APP_STORE_CONNECT_PRIVATE_KEY ;;
  *" -f -"*) cat > /dev/null ;;
esac
STUB
reset_stub_log
mk app_store_connect_key NAMESPACE=my-site
check_contains "an existing secret is replaced" "$(stub_calls)" "kubectl -n my-site replace -f -"
check_not_contains "an up-to-date manifest gets no warning" "$OUT" "WARNING"
finish
