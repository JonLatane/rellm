#!/bin/bash
# deploys/native_push_keys.sh, run through the Makefile as `rellm deploy native_push_keys` does, with a stub kubectl: the right
# secrets and restart, keys saved for the next server, bad input refused before the cluster, a dry run that changes nothing.
. "$(dirname "$0")/lib.sh"
sandbox_init
begin "native push keys"

# Throwaway keys, made here: nothing secret is committed.
src="$SANDBOX/downloads"; mkdir -p "$src"
p8() { openssl ecparam -genkey -name prime256v1 -noout 2>/dev/null | openssl pkcs8 -topk8 -nocrypt > "$1"; }
apns="$src/AuthKey_AAAAAAAAAA.p8"; p8 "$apns"
sandbox_p8="$src/AuthKey_BBBBBBBBBB.p8"; p8 "$sandbox_p8"
fcm="$src/firebase.json"
printf '{\n  "type": "service_account",\n  "project_id": "my-proj",\n  "private_key": "PRIVATE",\n  "client_email": "fcm@my-proj.iam.gserviceaccount.com"\n}\n' > "$fcm"
export KEYS_DIR="$SANDBOX/keys"
TEAM=ABCDE12345
exists() { if [[ -e "$1" ]]; then echo present; else echo absent; fi; }
perms() { ls -l "$1" | cut -c1-10; }

mk native_push_keys_plan TEAMID=$TEAM PUSH_APNS_KEY="$apns" PUSH_FCM_KEY="$fcm"
check_status "plan needs no NAMESPACE and succeeds" 0 "$STATUS"
check_contains "plan names the Apple key" "$OUT" "key AAAAAAAAAA for sandbox and production"
check_contains "plan names the Firebase project" "$OUT" "project my-proj"
check_not_contains "plan prints no private key" "$OUT" "BEGIN PRIVATE KEY"
check_not_contains "plan touches no cluster" "$(stub_calls)" "kubectl"
check_eq "plan writes nothing" "absent" "$(exists "$KEYS_DIR")"

mk native_push_keys TEAMID=$TEAM PUSH_APNS_KEY="$apns"
check_nonzero "applying needs a NAMESPACE" "$STATUS"
mk native_push_keys NAMESPACE=my-site
check_nonzero "no keys at all is refused" "$STATUS"
check_contains "... saying where to make Apple's" "$OUT" "https://developer.apple.com/account/resources/authkeys/list"
check_contains "... and Firebase's" "$OUT" "https://console.firebase.google.com/project/_/settings/serviceaccounts/adminsdk"
mk native_push_keys NAMESPACE=my-site PUSH_APNS_KEY="$apns"
check_nonzero "an Apple key needs a TEAMID" "$STATUS"
mk native_push_keys NAMESPACE=my-site TEAMID=short PUSH_APNS_KEY="$apns"
check_nonzero "a malformed TEAMID is refused" "$STATUS"
echo "not a key" > "$src/AuthKey_CCCCCCCCCC.p8"
mk native_push_keys NAMESPACE=my-site TEAMID=$TEAM PUSH_APNS_KEY="$src/AuthKey_CCCCCCCCCC.p8"
check_nonzero "a file that isn't a .p8 key is refused" "$STATUS"
cp "$apns" "$src/renamed.p8"
mk native_push_keys NAMESPACE=my-site TEAMID=$TEAM PUSH_APNS_KEY="$src/renamed.p8"
check_nonzero "a renamed key needs its key ID" "$STATUS"
echo '{"project_info":{"project_id":"my-proj"}}' > "$src/google-services.json"
mk native_push_keys NAMESPACE=my-site PUSH_FCM_KEY="$src/google-services.json"
check_nonzero "google-services.json is refused" "$STATUS"
mk native_push_keys NAMESPACE=my-site PUSH_FCM_KEY="$src/missing.json"
check_nonzero "a missing file is refused" "$STATUS"
check_not_contains "none of those reached the cluster" "$(stub_calls)" "kubectl"

reset_stub_log
mk native_push_keys NAMESPACE=my-site TEAMID=$TEAM PUSH_APNS_KEY="$apns" PUSH_FCM_KEY="$fcm"
check_status "applies both keys" 0 "$STATUS"
calls="$(stub_calls)"
saved="$KEYS_DIR/push/apns/AuthKey_AAAAAAAAAA.p8"
check_contains "creates the Apple secret, the key as a file" "$calls" \
  "kubectl -n my-site create secret generic rellm-apns --from-literal=team-id=$TEAM --from-literal=key-id=AAAAAAAAAA --from-file=private-key=$saved --dry-run=client -o yaml"
check_contains "creates the Firebase secret" "$calls" \
  "kubectl -n my-site create secret generic rellm-fcm --from-file=service-account-json=$KEYS_DIR/push/fcm-service-account.json"
check_contains "restarts the server" "$calls" "kubectl -n my-site rollout restart deployment rellm"
check_contains "waits for the rollout" "$calls" "kubectl -n my-site rollout status deployment rellm"
check_not_contains "no private key in kubectl's arguments" "$calls" "BEGIN PRIVATE KEY"
check_eq "the saved keys are private" "-rw------- -rw-------" "$(perms "$saved") $(perms "$KEYS_DIR/push/fcm-service-account.json")"

# The next server needs no key files.
reset_stub_log
mk native_push_keys NAMESPACE=other TEAMID=$TEAM
check_status "applies the saved keys to another server" 0 "$STATUS"
check_contains "... Apple" "$(stub_calls)" "kubectl -n other create secret generic rellm-apns"
check_contains "... Firebase" "$(stub_calls)" "kubectl -n other create secret generic rellm-fcm"

# A sandbox-only key joins the shared one.
reset_stub_log
mk native_push_keys NAMESPACE=my-site TEAMID=$TEAM PUSH_APNS_SANDBOX_KEY="$sandbox_p8"
check_status "applies a sandbox key" 0 "$STATUS"
check_contains "... keeping the shared one in the secret" "$(stub_calls)" \
  "--from-literal=key-id=AAAAAAAAAA --from-file=private-key=$saved --from-literal=sandbox-key-id=BBBBBBBBBB"

# A newer key replaces the saved one, which is kept aside.
p8 "$src/AuthKey_DDDDDDDDDD.p8"
mk native_push_keys NAMESPACE=my-site TEAMID=$TEAM PUSH_APNS_KEY="$src/AuthKey_DDDDDDDDDD.p8"
check_status "applies a replacement key" 0 "$STATUS"
check_eq "... saved in the old one's place" "present absent present" \
  "$(exists "$KEYS_DIR/push/apns/AuthKey_DDDDDDDDDD.p8") $(exists "$saved") $(exists "$saved.old")"

# A scoped key from another team keeps its team ID, for later runs too.
mk native_push_keys NAMESPACE=my-site TEAMID=$TEAM PUSH_APNS_SANDBOX_TEAM_ID=FFFFFFFFFF
check_status "takes a sandbox team ID" 0 "$STATUS"
reset_stub_log
mk native_push_keys NAMESPACE=my-site TEAMID=$TEAM
check_contains "... and keeps it" "$(stub_calls)" "--from-literal=sandbox-team-id=FFFFFFFFFF"
mk native_push_keys NAMESPACE=my-site TEAMID=$TEAM PUSH_APNS_SANDBOX_TEAM_ID=bad
check_nonzero "a malformed one is refused" "$STATUS"
mk native_push_keys NAMESPACE=my-site TEAMID=$TEAM PUSH_APNS_PRODUCTION_TEAM_ID=FFFFFFFFFF
check_nonzero "a team ID with no key for it is refused" "$STATUS"

# The same key with other line endings is not a replacement.
awk '{ printf "%s\r\n", $0 }' "$sandbox_p8" > "$src/AuthKey_BBBBBBBBBB.crlf"   # (not sed: macOS's doesn't take \r)
mkdir -p "$src/crlf"; mv "$src/AuthKey_BBBBBBBBBB.crlf" "$src/crlf/AuthKey_BBBBBBBBBB.p8"
reset_stub_log
mk native_push_keys NAMESPACE=my-site TEAMID=$TEAM PUSH_APNS_SANDBOX_KEY="$src/crlf/AuthKey_BBBBBBBBBB.p8"
check_status "re-imports the same key with CRLF line endings" 0 "$STATUS"
check_contains "... keeping its team ID" "$(stub_calls)" "--from-literal=sandbox-team-id=FFFFFFFFFF"

# A replacement key doesn't inherit the old key's team ID.
p8 "$src/AuthKey_GGGGGGGGGG.p8"
reset_stub_log
mk native_push_keys NAMESPACE=my-site TEAMID=$TEAM PUSH_APNS_SANDBOX_KEY="$src/AuthKey_GGGGGGGGGG.p8"
check_status "applies a replacement sandbox key" 0 "$STATUS"
check_not_contains "... without the old key's team" "$(stub_calls)" "sandbox-team-id"
check_eq "... which is forgotten" "absent" "$(exists "$KEYS_DIR/push/apns/sandbox/team-id")"

# Fields `apply` never set would survive it: an existing secret is replaced whole.
cat > "$SANDBOX/bin/kubectl" <<'STUB'
#!/bin/bash
echo "kubectl $*" >> "$STUB_LOG"
case "$*" in *" -f -"*) cat > /dev/null ;; *"get secret"*) echo "secret/existing" ;; *"get deployment rellm"*) echo "APNS_TEAM_ID APNS_KEY_ID APNS_PRIVATE_KEY" ;; esac
exit 0
STUB
reset_stub_log
mk native_push_keys NAMESPACE=my-site TEAMID=$TEAM PUSH_APNS_SANDBOX_KEY="$sandbox_p8"
check_status "applies over existing secrets" 0 "$STATUS"
check_contains "... replacing them" "$(stub_calls)" "kubectl -n my-site replace -f -"
check_not_contains "... never merging into them" "$(stub_calls)" "apply -f -"
check_contains "... warning that the sandbox key won't be read" "$OUT" "APNS_SANDBOX_KEY_ID APNS_SANDBOX_PRIVATE_KEY"

# A corrected key ID is remembered.
mk native_push_keys NAMESPACE=my-site TEAMID=$TEAM PUSH_APNS_KEY_ID=EEEEEEEEEE
check_status "corrects a saved key's ID" 0 "$STATUS"
reset_stub_log
mk native_push_keys NAMESPACE=my-site TEAMID=$TEAM
check_contains "... for later runs too" "$(stub_calls)" "--from-literal=key-id=EEEEEEEEEE"
check_eq "... under its new name only" "present absent" \
  "$(exists "$KEYS_DIR/push/apns/AuthKey_EEEEEEEEEE.p8") $(exists "$KEYS_DIR/push/apns/AuthKey_DDDDDDDDDD.p8")"

# Firebase alone leaves the Apple secret alone.
export KEYS_DIR="$SANDBOX/fcm-only"
reset_stub_log
mk native_push_keys NAMESPACE=my-site PUSH_FCM_KEY="$fcm"
check_status "applies Firebase alone, with no TEAMID" 0 "$STATUS"
check_not_contains "... without touching rellm-apns" "$(stub_calls)" "rellm-apns"

# A namespace whose manifest predates the variables is called out.
cat > "$SANDBOX/bin/kubectl" <<'STUB'
#!/bin/bash
case "$*" in *" -f -"*) cat > /dev/null ;; *"get deployment rellm"*) echo "DATABASE_URL RUST_BACKTRACE" ;; esac
exit 0
STUB
mk native_push_keys NAMESPACE=my-site
check_status "applies to an outdated deployment" 0 "$STATUS"
check_contains "... warning that the key won't be read" "$OUT" "doesn't read FCM_SERVICE_ACCOUNT_JSON"

# The Firebase key can be made with gcloud (stubbed): once, saved, and said loudly.
stub_kubectl
cat > "$SANDBOX/bin/gcloud" <<'STUB'
#!/bin/bash
echo "gcloud $*" >> "$STUB_LOG"
case "$*" in
  "iam service-accounts describe"*) exit 1 ;;
  "iam service-accounts keys create"*)
    printf '{"type":"service_account","project_id":"made-proj","private_key":"k","client_email":"rellm-push@made-proj.iam.gserviceaccount.com"}' > "$5" ;;
esac
exit 0
STUB
chmod +x "$SANDBOX/bin/gcloud"
export KEYS_DIR="$SANDBOX/created"
made="$KEYS_DIR/push/fcm-service-account.json"
reset_stub_log
mk native_push_keys_plan PUSH_CREATE_FCM_KEY=made-proj
check_status "a plan to create a key succeeds" 0 "$STATUS"
check_contains "... saying what it would do" "$OUT" "would create a Firebase key for rellm-push@made-proj"
check_contains "... and how to make Apple's by hand" "$OUT" "developer.apple.com/account/resources/authkeys"
check_eq "... without gcloud or any file" " absent" "$(stub_calls) $(exists "$KEYS_DIR")"

mk native_push_keys NAMESPACE=my-site PUSH_CREATE_FCM_KEY=made-proj
check_status "creates a Firebase key" 0 "$STATUS"
calls="$(stub_calls)"
check_contains "... with a service account of its own" "$calls" "gcloud iam service-accounts create rellm-push"
check_contains "... that may only send messages" "$calls" "--role roles/firebasecloudmessaging.admin"
check_contains "... and gives it to the server" "$calls" "--from-file=service-account-json=$made"
check_eq "... saved privately" "-rw-------" "$(perms "$made")"
check_contains "... saying where it is" "$OUT" "    $made"
check_contains "... and to save it" "$OUT" "Copy them somewhere safe"

reset_stub_log
mk native_push_keys NAMESPACE=other PUSH_CREATE_FCM_KEY=made-proj
check_status "the next server reuses it" 0 "$STATUS"
check_not_contains "... making no second key" "$(stub_calls)" "gcloud"
reset_stub_log
mk native_push_keys NAMESPACE=other PUSH_CREATE_FCM_KEY=another-proj
check_nonzero "a saved key for another project is refused" "$STATUS"
check_not_contains "... before the cluster" "$(stub_calls)" "kubectl"

export KEYS_DIR="$SANDBOX/failed"
printf '#!/bin/bash\nexit 1\n' > "$SANDBOX/bin/kubectl"
mk native_push_keys NAMESPACE=my-site PUSH_CREATE_FCM_KEY=made-proj
check_nonzero "a cluster failure still fails" "$STATUS"
check_contains "... but the new key is still pointed out" "$OUT" "    $KEYS_DIR/push/fcm-service-account.json"

finish
