#!/usr/bin/env bash
# Tells a Rellm server which native apps -- every brand's, so each brand's app works against every server and they sign
# in to each other -- may open its links and offer its saved logins, then restarts it so the new secrets take effect.
#
#   TEAMID=ABCDE12345 NAMESPACE=rellm deploys/native_app_links.sh [--apply] [--no-keys] [--include-upload-keys]
#
# Without --apply nothing touches the cluster: it generates files and prints what it would run. With --apply it creates
# (or updates) the two secrets in NAMESPACE on the *current kubectl context* and runs `kubectl rollout restart` on the
# `rellm` deployment (what `make restart_backend` does). Run it once per server (namespace/cluster) -- every server gets
# the same lists. `KUBECTL_FLAGS="--context my-cluster"` picks another cluster.
#
# What it reads (nothing is hard-coded, so a new brand is one line in docs/branding/brands.txt + its brand directories):
#   docs/branding/brands.txt                     the brands
#   frontends/ios/Brands/<brand>/brand.xcconfig  BRAND_BUNDLE_ID -> rellm-ios-app / app-ids  (<TEAMID>.<bundle id>, comma-separated)
#   frontends/android/brands/<brand>/brand.properties  applicationId -> rellm-android-app / app-links (<package>:<SHA-256>, comma-separated)
#
# Files (uniform names, one directory per brand, mode 600/700, git-ignored; default $KEYS_DIR = deploys/native-app-keys):
#   <KEYS_DIR>/<brand>/upload.jks            the Android upload keystore (only generated if missing; --no-keys skips it)
#   <KEYS_DIR>/<brand>/upload.storepass      its password (alias `upload`; the key shares the store's password)
#   <KEYS_DIR>/<brand>/upload.jks.base64     the value of the GitHub secret ANDROID_UPLOAD_KEYSTORE_BASE64
#   <KEYS_DIR>/<brand>/upload.sha256         the upload key's certificate fingerprint
#   <KEYS_DIR>/<brand>/play-signing.sha256   YOU put this one here: the key Google Play signs *installed* apps with
#   <KEYS_DIR>/ios-app-ids.txt, android-app-links.txt   what went into the two secrets
#
# THE ANDROID FINGERPRINT THAT MATTERS is Play's, not the upload key's: Play Console -> the app -> Test and release -> Setup ->
# App signing -> "App signing key certificate" SHA-256. Paste it into <KEYS_DIR>/<brand>/play-signing.sha256 (or export
# PLAY_SIGNING_SHA256_<BRAND>, e.g. PLAY_SIGNING_SHA256_BULLCITY=14:6D:...). A brand without one is left out of the Android list
# (iOS doesn't need anything of the kind). --include-upload-keys also lists each upload key, for builds you sideload.
#
# CAUTION: the four Android brands already upload to Play with keystores held in GitHub environment secrets. This script never
# overwrites a keystore, but do NOT put a freshly generated one in those secrets for an app Play already knows: Play would
# refuse the upload until you reset the upload key. Generate only for a brand you are setting up (see frontends/android/README.md).
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
apply=0; make_keys=1; include_upload=0
for arg in "$@"; do
  case "$arg" in
    --apply) apply=1 ;;
    --no-keys) make_keys=0 ;;
    --include-upload-keys) include_upload=1 ;;
    -h|--help) sed -n '2,/^set -euo/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "unknown option: $arg (see --help)" >&2; exit 2 ;;
  esac
done

: "${TEAMID:?set TEAMID to your Apple App ID Prefix (10 letters/digits, from the App ID page in the developer portal)}"
[[ "$TEAMID" =~ ^[A-Za-z0-9]{10}$ ]] || { echo "TEAMID must be 10 letters/digits, got '$TEAMID'" >&2; exit 2; }
if (( apply )); then : "${NAMESPACE:?set NAMESPACE (the namespace of the server; there is deliberately no default)}"; fi
keys_dir="${KEYS_DIR:-$root/deploys/native-app-keys}"
kubectl_flags=(${KUBECTL_FLAGS:-})
umask 077
mkdir -p "$keys_dir"; chmod 700 "$keys_dir"

brands=()
while read -r brand host _; do
  [[ -z "${brand:-}" || "$brand" == \#* ]] && continue
  [[ -n "${host:-}" ]] || { echo "docs/branding/brands.txt: '$brand' has no host" >&2; exit 1; }
  brands+=("$brand")
done < "$root/docs/branding/brands.txt"
(( ${#brands[@]} )) || { echo "no brands in docs/branding/brands.txt" >&2; exit 1; }

ios_ids=(); android_links=()
for brand in "${brands[@]}"; do
  dir="$keys_dir/$brand"; mkdir -p "$dir"; chmod 700 "$dir"

  # --- iOS: <TEAMID>.<bundle id> from the brand's xcconfig
  bundle="$(sed -n 's/^[[:space:]]*BRAND_BUNDLE_ID[[:space:]]*=[[:space:]]*\([^[:space:]]*\).*/\1/p' "$root/frontends/ios/Brands/$brand/brand.xcconfig" | head -1)"
  if [[ -n "$bundle" ]]; then ios_ids+=("$TEAMID.$bundle"); else echo "warning: no BRAND_BUNDLE_ID for $brand; left out of the iOS list" >&2; fi

  # --- Android: package + fingerprints
  package="$(sed -n 's/^applicationId=\(.*\)$/\1/p' "$root/frontends/android/brands/$brand/brand.properties" | head -1 | tr -d '[:space:]')"
  [[ -n "$package" ]] || { echo "warning: no applicationId for $brand; left out of the Android list" >&2; continue; }

  if (( make_keys )) && [[ ! -e "$dir/upload.jks" ]]; then
    openssl rand -base64 24 | tr -d '\n=/+' > "$dir/upload.storepass"
    keytool -genkeypair -keystore "$dir/upload.jks" -alias upload -keyalg RSA -keysize 4096 -validity 10000 \
      -storepass "$(cat "$dir/upload.storepass")" -keypass "$(cat "$dir/upload.storepass")" \
      -dname "CN=$brand upload, O=Rellm" >/dev/null 2>&1
    base64 -w0 "$dir/upload.jks" 2>/dev/null > "$dir/upload.jks.base64" || base64 -i "$dir/upload.jks" | tr -d '\n' > "$dir/upload.jks.base64"
    echo "generated $dir/upload.jks (new key: see the CAUTION in this script's header before using it for an existing Play app)"
  fi
  if [[ -e "$dir/upload.jks" && -e "$dir/upload.storepass" ]]; then
    keytool -list -v -keystore "$dir/upload.jks" -alias upload -storepass "$(cat "$dir/upload.storepass")" 2>/dev/null \
      | sed -n 's/^[[:space:]]*SHA256:[[:space:]]*//p' | head -1 > "$dir/upload.sha256"
  fi

  upper="$(echo "$brand" | tr '[:lower:]-' '[:upper:]_')"; var="PLAY_SIGNING_SHA256_$upper"
  play="${!var:-}"; [[ -z "$play" && -s "$dir/play-signing.sha256" ]] && play="$(tr -d '[:space:]' < "$dir/play-signing.sha256")"
  if [[ -n "$play" ]]; then
    [[ "$play" =~ ^([0-9A-Fa-f]{2}:){31}[0-9A-Fa-f]{2}$ ]] || { echo "$brand: '$play' is not a SHA-256 fingerprint (32 colon-separated hex pairs)" >&2; exit 1; }
    android_links+=("$package:$(echo "$play" | tr 'a-f' 'A-F')")
  else
    echo "warning: $brand has no Play signing fingerprint ($dir/play-signing.sha256 or \$$var): its app is left out of assetlinks.json" >&2
  fi
  if (( include_upload )) && [[ -s "$dir/upload.sha256" ]]; then android_links+=("$package:$(tr -d '[:space:]' < "$dir/upload.sha256")"); fi
done

join() { local IFS=,; echo "$*"; }
ios_value="$(join "${ios_ids[@]}")"; android_value="$(join "${android_links[@]:-}")"
echo "$ios_value" > "$keys_dir/ios-app-ids.txt"; echo "$android_value" > "$keys_dir/android-app-links.txt"
echo "iOS app IDs:        $ios_value"
echo "Android app links:  ${android_value:-(none yet: add the Play signing fingerprints)}"

run() { if (( apply )); then "$@"; else printf 'would run:'; printf ' %q' "$@"; echo; fi; }
secret() {  # secret <name> <key> <value>: create or update
  if (( apply )); then
    kubectl "${kubectl_flags[@]}" -n "$NAMESPACE" create secret generic "$1" --from-literal="$2=$3" --dry-run=client -o yaml \
      | kubectl "${kubectl_flags[@]}" -n "$NAMESPACE" apply -f -
  else
    echo "would run: kubectl ${kubectl_flags[*]:-} -n \${NAMESPACE} create secret generic $1 --from-literal=$2=<value> | kubectl apply -f -"
  fi
}
secret rellm-ios-app app-ids "$ios_value"
[[ -n "$android_value" ]] && secret rellm-android-app app-links "$android_value"
# The secrets are read when a pod starts: restart the server so it serves the new association files.
run kubectl "${kubectl_flags[@]}" -n "${NAMESPACE:-<NAMESPACE>}" rollout restart deployment rellm
if (( apply )); then
  kubectl "${kubectl_flags[@]}" -n "$NAMESPACE" rollout status deployment rellm --timeout=300s
  echo "Check:  curl -i https://<server>/.well-known/apple-app-site-association   (200, application/json, no redirect)"
  echo "        curl -i https://<server>/.well-known/assetlinks.json"
else
  echo "(dry run: nothing was changed in the cluster. Add --apply, with NAMESPACE set, to create the secrets and restart.)"
fi
