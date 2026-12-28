#!/bin/bash
# deploys/native_app_links.sh and its manifest, native_apps.txt: the manifest stays in step with the brand sources (a package
# bundles only deploys/, so the script can't read them), and the script (run through the Makefile, as `rellm deploy
# native_app_links` does, with a stub kubectl) creates the right secrets and restarts the server.
. "$(dirname "$0")/lib.sh"
sandbox_init
begin "native app links"

manifest="$DEPLOYS_SRC/native_apps.txt"

# --- the manifest matches docs/branding/brands.txt, the iOS xcconfigs and the Android properties
manifest_brands="$(awk '!/^#/ && NF { print $1 }' "$manifest" | sort | tr '\n' ' ')"
list_brands="$(awk '!/^#/ && NF { print $1 }' "$REPO_ROOT/docs/branding/brands.txt" | sort | tr '\n' ' ')"
check_eq "native_apps.txt lists the brands of docs/branding/brands.txt" "$list_brands" "$manifest_brands"
while read -r brand host bundle package _; do
  case "${brand:-}" in ''|'#'*) continue ;; esac
  check_eq "$brand: host matches docs/branding/brands.txt" "$brand $host" "$(awk -v b="$brand" '$1 == b { print $1, $2 }' "$REPO_ROOT/docs/branding/brands.txt")"
  check_eq "$brand: iOS bundle ID matches its brand.xcconfig" "$bundle" \
    "$(sed -n 's/^BRAND_BUNDLE_ID[[:space:]]*=[[:space:]]*//p' "$REPO_ROOT/frontends/ios/Brands/$brand/brand.xcconfig" | tr -d '[:space:]')"
  check_eq "$brand: Android package matches its brand.properties" "$package" \
    "$(sed -n 's/^applicationId=//p' "$REPO_ROOT/frontends/android/brands/$brand/brand.properties" | tr -d '[:space:]')"
done < "$manifest"

# --- every server manifest hands the server those secrets (the central-data one, which CI applies, once didn't)
for m in "$DEPLOYS_SRC"/k8s/server_*.yaml; do
  case "$m" in *.generated.yaml) continue ;; esac
  for var in APPLE_APP_IDS ANDROID_APP_LINKS APNS_KEY_ID FCM_SERVICE_ACCOUNT_JSON APP_STORE_CONNECT_ISSUER_ID APP_STORE_CONNECT_KEY_ID APP_STORE_CONNECT_PRIVATE_KEY; do
    check_eq "$(basename "$m") sets $var" "1" "$(grep -c "name: $var\$" "$m")"
  done
done

# --- the script, through make (the way `rellm deploy native_app_links` runs it)
export KEYS_DIR="$SANDBOX/keys"
TEAM=ABCDE12345

mk native_app_links_plan TEAMID=$TEAM
check_status "native_app_links_plan needs no NAMESPACE and succeeds" 0 "$STATUS"
check_contains "plan names every brand's iOS app by default" "$OUT" \
  "$TEAM.org.rellm.app,$TEAM.org.rellm.bullcity,$TEAM.org.rellm.oakcity,$TEAM.org.rellm.jonline"
check_not_contains "plan touches no cluster" "$(stub_calls)" "kubectl"
check_eq "plan writes nothing at all (no key directory)" "absent" "$([[ -e "$KEYS_DIR" ]] && echo present || echo absent)"
mk native_app_links_plan TEAMID=$TEAM GENERATE_KEYS=1
check_status "plan with GENERATE_KEYS succeeds" 0 "$STATUS"
check_contains "... and only says it would generate keys" "$OUT" "would generate"
check_eq "... without generating or writing anything" "absent" "$([[ -e "$KEYS_DIR" ]] && echo present || echo absent)"

mk native_app_links_plan TEAMID=$TEAM BRAND=bullcity
check_status "plan with BRAND=bullcity succeeds" 0 "$STATUS"
check_contains "BRAND=bullcity names that app" "$OUT" "iOS app IDs:        $TEAM.org.rellm.bullcity"$'\n'
check_not_contains "BRAND=bullcity names no other app" "$OUT" "org.rellm.app"

mk native_app_links_plan TEAMID=$TEAM BRAND=nope
check_nonzero "an unknown brand is refused" "$STATUS"
check_contains "an unknown brand lists the valid ones" "$OUT" "unknown brand 'nope' (one of: rellm bullcity oakcity jonline)"

mk native_app_links_plan TEAMID=short
check_nonzero "a malformed TEAMID is refused" "$STATUS"
mk native_app_links_plan
check_nonzero "a missing TEAMID is refused" "$STATUS"
mk native_app_links TEAMID=$TEAM
check_nonzero "native_app_links needs a NAMESPACE" "$STATUS"
check_contains "... and says so" "$OUT" "NAMESPACE is required"

reset_stub_log
mk native_app_links NAMESPACE=my-site TEAMID=$TEAM BRAND=bullcity
check_status "native_app_links applies" 0 "$STATUS"
calls="$(stub_calls)"
check_contains "creates the iOS secret in the namespace" "$calls" "kubectl -n my-site create secret generic rellm-ios-app --from-literal=app-ids=$TEAM.org.rellm.bullcity --dry-run=client -o yaml"
check_contains "applies it" "$calls" "kubectl -n my-site apply -f -"
check_not_contains "no Android secret without any fingerprint" "$calls" "rellm-android-app"
check_contains "restarts the server" "$calls" "kubectl -n my-site rollout restart deployment rellm"
check_contains "waits for the rollout" "$calls" "kubectl -n my-site rollout status deployment rellm"

# A Play signing key (for one brand) goes into the Android secret.
fp="$(printf '%s:' 14 6D 3A 9F 01 02 03 04 05 06 07 08 09 0A 0B 0C 0D 0E 0F 10 11 12 13 14 15 16 17 18 19 1A 1B 1C | sed 's/:$//')"
mkdir -p "$KEYS_DIR/bullcity"; echo "$fp" > "$KEYS_DIR/bullcity/play-signing.sha256"
reset_stub_log
mk native_app_links NAMESPACE=my-site TEAMID=$TEAM
check_status "applies with a Play key" 0 "$STATUS"
check_contains "all-brands iOS secret" "$(stub_calls)" "app-ids=$TEAM.org.rellm.app,$TEAM.org.rellm.bullcity,$TEAM.org.rellm.oakcity,$TEAM.org.rellm.jonline"
check_contains "Android secret holds just the brand that has a key" "$(stub_calls)" "app-links=org.rellm.bullcity:$fp"
applied_ids="$(cat "$KEYS_DIR/ios-app-ids.txt" 2>/dev/null)"
check_contains "an apply records what the secrets now hold" "$applied_ids" "$TEAM.org.rellm.jonline"
# A later dry run for another brand must not overwrite that record: the cluster is untouched.
mk native_app_links_plan TEAMID=$TEAM BRAND=oakcity
check_status "a later plan succeeds" 0 "$STATUS"
check_eq "... and leaves the applied lists as they were" "$applied_ids" "$(cat "$KEYS_DIR/ios-app-ids.txt")"

# The default key directory is inside ~/.rellm; an environment *file* there is moved aside to ~/.rellm/env first.
unset KEYS_DIR
real_home="$HOME"; export HOME="$SANDBOX/home"; rm -rf "$HOME"; mkdir -p "$HOME"; echo "# env" > "$HOME/.rellm"
mk native_app_links_plan TEAMID=$TEAM
check_eq "a plan leaves a ~/.rellm file alone" "# env" "$(cat "$HOME/.rellm")"
mk native_app_links NAMESPACE=my-site TEAMID=$TEAM
check_status "applies with ~/.rellm a file" 0 "$STATUS"
check_eq "... moving it to ~/.rellm/env" "# env" "$(cat "$HOME/.rellm/env")"
check_eq "... and keeping the keys beside it" "present" "$([[ -d "$HOME/.rellm/native-app-keys" ]] && echo present || echo absent)"
# Keys in ~/.rellm-native-app-keys are read by a plan and moved in by an apply.
export HOME="$SANDBOX/old-home"; mkdir -p "$HOME/.rellm-native-app-keys/bullcity"; echo "$fp" > "$HOME/.rellm-native-app-keys/bullcity/play-signing.sha256"
mk native_app_links_plan TEAMID=$TEAM
check_contains "a plan reads keys in ~/.rellm-native-app-keys" "$OUT" "org.rellm.bullcity:$fp"
mk native_app_links NAMESPACE=my-site TEAMID=$TEAM
check_status "applies with keys in ~/.rellm-native-app-keys" 0 "$STATUS"
check_eq "... moving them into ~/.rellm" "$fp" "$(cat "$HOME/.rellm/native-app-keys/bullcity/play-signing.sha256")"
check_eq "... from the old directory" "absent" "$([[ -e "$HOME/.rellm-native-app-keys" ]] && echo present || echo absent)"
export HOME="$real_home"

finish
