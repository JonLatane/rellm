#!/usr/bin/env bash
# Tells a Rellm server which native apps may open its links (and, optionally, offer its saved logins), then restarts it so
# the new secrets take effect. Run it once per server (namespace/cluster).
#
#   TEAMID=ABCDE12345 NAMESPACE=rellm deploys/native_app_links.sh [--apply] [--brand <brand>] [--generate-keys] [--include-upload-keys]
#   rellm deploy native_app_links -n rellm --team-id ABCDE12345 [--brand bullcity]     # same thing, from a package (`make -C deploys native_app_links`)
#
# Which apps the server names:
#   * every brand's app (the default): all four apps open this server's links, and each app's saved-login autofill can offer this
#     server's logins in the sign-in form (the system hands a host's logins to an app only if that host's association file names
#     it). Every server gets the same lists.
#   * --brand <brand> / BRAND=<brand>: only that brand's app -- right for a server that is the brand's own site (bullcity.social
#     -> bullcity). Links and the browser sign-in's return link (https://<app host>/auth/app/...) need nothing more, and "Sign in
#     from <server>..." works for any server with no secrets at all; what the single-brand list gives up is other brands' apps
#     offering this server's saved logins inside their sign-in form.
#
# Without --apply it is a read-only dry run: it changes nothing -- not the cluster, not a file (no directories, no keystores, no
# lists) -- and prints what it would do and run. With --apply it creates (or updates) the two secrets in NAMESPACE on the *current
# kubectl context* and runs `kubectl rollout restart deployment rellm` (what `restart_backend` does), then waits for the rollout;
# the files below are written only then (the two lists only once both secrets were applied).
# KUBECTL_FLAGS="--context my-cluster" picks another cluster.
#
# What it reads: `native_apps.txt` next to this script (`<brand> <host> <iOS bundle ID> <Android package>`; it is in deploys/
# because a Homebrew/Linux package bundles only this directory -- a test keeps it in step with docs/branding/brands.txt, the iOS
# brand.xcconfig files and the Android brand.properties files). `rellm-ios-app` / `app-ids` = `<TEAMID>.<bundle id>` entries and
# `rellm-android-app` / `app-links` = `<package>:<SHA-256>` entries, comma-separated.
#
# Files (uniform names, one directory per brand, mode 600/700, in $KEYS_DIR -- default ~/.rellm/native-app-keys, outside any
# checkout or package. ~/.rellm was once the launcher's environment *file*: --apply moves such a file to ~/.rellm/env, and a
# ~/.rellm-native-app-keys directory to ~/.rellm/native-app-keys):
#   <KEYS_DIR>/<brand>/upload.jks            the Android upload keystore (only with --generate-keys *and* --apply, only if missing; or put your own
#                                            here with upload.storepass)
#   <KEYS_DIR>/<brand>/upload.storepass      its password (alias `upload`; the key shares the store's password)
#   <KEYS_DIR>/<brand>/upload.jks.base64     the value of the GitHub secret ANDROID_UPLOAD_KEYSTORE_BASE64
#   <KEYS_DIR>/<brand>/upload.sha256         the upload key's certificate fingerprint
#   <KEYS_DIR>/<brand>/play-signing.sha256   YOU put this one here: the key Google Play signs *installed* apps with
#   <KEYS_DIR>/ios-app-ids.txt, android-app-links.txt   what went into the two secrets
#
# THE ANDROID FINGERPRINT THAT MATTERS is Play's, not the upload key's: Play Console -> the app -> Test and release -> Setup ->
# App signing -> "App signing key certificate" SHA-256. Paste it into <KEYS_DIR>/<brand>/play-signing.sha256 (or export
# PLAY_SIGNING_SHA256_<BRAND>, e.g. PLAY_SIGNING_SHA256_BULLCITY=14:6D:...). With no Play key the script still works: a brand that
# has an upload keystore in its directory is listed by its *upload* key -- enough for builds signed with it (CI, sideloaded) but not
# for what Play installs; a brand with neither is left out, and if no brand has any fingerprint only the iOS secret is set (the
# Android secret is left untouched). Add the Play keys later and re-run. --include-upload-keys lists the upload key *as well* when a
# Play key is given. Nothing is generated unless you pass --generate-keys with --apply (a dry run only says it would).
#
# CAUTION: the four Android brands already upload to Play with keystores held in GitHub environment secrets. This script never
# overwrites a keystore, but do NOT put a freshly generated one in those secrets for an app Play already knows: Play would
# refuse the upload until you reset the upload key. Generate only for a brand you are setting up (see frontends/android/README.md).
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
apply=0; make_keys=0; include_upload=0
brand_only="${BRAND:-}"
while [[ $# -gt 0 ]]; do
  case "$1" in
    --apply) apply=1 ;;
    --generate-keys) make_keys=1 ;;
    --include-upload-keys) include_upload=1 ;;
    --brand) [[ $# -ge 2 ]] || { echo "--brand needs a value" >&2; exit 2; }; brand_only="$2"; shift ;;
    --brand=*) brand_only="${1#--brand=}" ;;
    --team-id) [[ $# -ge 2 ]] || { echo "--team-id needs a value" >&2; exit 2; }; TEAMID="$2"; shift ;;
    --team-id=*) TEAMID="${1#--team-id=}" ;;
    --namespace|-n) [[ $# -ge 2 ]] || { echo "$1 needs a value" >&2; exit 2; }; NAMESPACE="$2"; shift ;;
    --namespace=*) NAMESPACE="${1#--namespace=}" ;;
    -h|--help) sed -n '2,/^set -euo/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "unknown option: $1 (see --help)" >&2; exit 2 ;;
  esac
  shift
done

: "${TEAMID:?set TEAMID (or --team-id) to your Apple App ID Prefix: 10 letters/digits, from the App ID page in the developer portal}"
[[ "$TEAMID" =~ ^[A-Za-z0-9]{10}$ ]] || { echo "TEAMID must be 10 letters/digits, got '$TEAMID'" >&2; exit 2; }
if (( apply )); then : "${NAMESPACE:?set NAMESPACE (or --namespace): the namespace of the server; there is deliberately no default}"; fi
kubectl_flags=(${KUBECTL_FLAGS:-})
# >>> rellm home migration (identical in docs/rellm_linux.sh, docs/rellm_homebrew.sh, deploys/native_app_links.sh, native_push_keys.sh and app_store_connect_key.sh)
# ~/.rellm is a directory (`env`, native app keys). It used to be the config file itself, which this moves to
# ~/.rellm/env. Safe to run twice, or from two processes at once: unlike `mv`, `ln` and `rm -f` leave a directory alone.
rellm_migrate_home() {
  local home_dir="$HOME/.rellm" moving="$HOME/.rellm-env.migrating" target
  if [ -L "$home_dir" ] && [ ! -d "$home_dir" ]; then
    # A linked config (dotfiles), dangling or not, stays a link; a relative one is made absolute, as it moves a directory down.
    target="$(readlink "$home_dir" || true)"
    if [ -n "$target" ]; then
      case "$target" in /*) ;; *) target="$HOME/$target" ;; esac
      ln -s "$target" "$moving" 2>/dev/null || true
      if [ "$(readlink "$moving" || true)" = "$target" ]; then rm -f "$home_dir" 2>/dev/null || true; fi
    fi
  elif [ -f "$home_dir" ]; then
    ln "$home_dir" "$moving" 2>/dev/null || true
    if [ "$home_dir" -ef "$moving" ]; then rm -f "$home_dir" 2>/dev/null || true; fi
  fi
  if [ -f "$home_dir" ] || { [ -L "$home_dir" ] && [ ! -d "$home_dir" ]; }; then
    echo "Could not move $home_dir to $home_dir/env (is $moving in the way?). Please move it by hand." >&2
    return 1
  fi
  mkdir -p "$home_dir"
  # Every time, not only when creating them: it holds credentials and signing keys.
  chmod 700 "$home_dir" 2>/dev/null || true
  if [ -e "$moving" ] || [ -L "$moving" ]; then
    if [ -e "$home_dir/env" ]; then
      echo "Both $home_dir/env and $moving exist; using the former. Check the latter, then delete it." >&2
    elif mv "$moving" "$home_dir/env" 2>/dev/null; then
      echo "Moved $home_dir to $home_dir/env." >&2
    fi
  fi
  if [ -f "$home_dir/env" ] && [ ! -L "$home_dir/env" ]; then chmod 600 "$home_dir/env" 2>/dev/null || true; fi
}
# <<< rellm home migration

umask 077
keys_dir="${KEYS_DIR:-$HOME/.rellm/native-app-keys}"
old_keys_dir="$HOME/.rellm-native-app-keys"
if (( apply )); then
  rellm_migrate_home
  if [[ -z "${KEYS_DIR:-}" && -d "$old_keys_dir" ]]; then
    if [[ ! -e "$keys_dir" ]]; then
      mv "$old_keys_dir" "$keys_dir"
      echo "Moved $old_keys_dir to $keys_dir."
    else
      echo "Using $keys_dir; $old_keys_dir also exists: merge anything you need from it, then delete it." >&2
    fi
  fi
elif [[ -z "${KEYS_DIR:-}" && ! -e "$keys_dir" && -d "$old_keys_dir" ]]; then
  keys_dir="$old_keys_dir"   # a dry run moves nothing
fi
if (( apply )); then mkdir -p "$keys_dir"; chmod 700 "$keys_dir"; fi

brands=(); hosts=(); bundles=(); packages=()
while read -r brand host bundle package _; do
  [[ -z "${brand:-}" || "$brand" == \#* ]] && continue
  [[ -n "${package:-}" ]] || { echo "$here/native_apps.txt: '$brand' needs <brand> <host> <iOS bundle ID> <Android package>" >&2; exit 1; }
  brands+=("$brand"); hosts+=("$host"); bundles+=("$bundle"); packages+=("$package")
done < "$here/native_apps.txt"
(( ${#brands[@]} )) || { echo "no brands in $here/native_apps.txt" >&2; exit 1; }
if [[ -n "$brand_only" ]]; then
  found=0; for b in "${brands[@]}"; do [[ "$b" == "$brand_only" ]] && found=1; done
  (( found )) || { echo "unknown brand '$brand_only' (one of: ${brands[*]})" >&2; exit 2; }
  echo "Naming only the $brand_only app (--brand): other brands' apps won't offer this server's saved logins in their sign-in form."
else
  echo "Naming every brand's app: ${brands[*]}"
fi

ios_ids=(); android_links=(); summary=()
for i in "${!brands[@]}"; do
  brand="${brands[$i]}"; bundle="${bundles[$i]}"; package="${packages[$i]}"
  [[ -z "$brand_only" || "$brand" == "$brand_only" ]] || continue
  dir="$keys_dir/$brand"
  if (( apply )); then mkdir -p "$dir"; chmod 700 "$dir"; fi

  # --- iOS: <TEAMID>.<bundle id>
  ios_ids+=("$TEAMID.$bundle")

  # --- Android: package + fingerprints
  if (( make_keys && ! apply )) && [[ ! -e "$dir/upload.jks" ]]; then
    echo "would generate $dir/upload.jks (only with --apply)"
  fi
  if (( make_keys && apply )) && [[ ! -e "$dir/upload.jks" ]]; then
    openssl rand -base64 24 | tr -d '\n=/+' > "$dir/upload.storepass"
    keytool -genkeypair -keystore "$dir/upload.jks" -alias upload -keyalg RSA -keysize 4096 -validity 10000 \
      -storepass "$(cat "$dir/upload.storepass")" -keypass "$(cat "$dir/upload.storepass")" \
      -dname "CN=$brand upload, O=Rellm" >/dev/null 2>&1
    base64 -w0 "$dir/upload.jks" 2>/dev/null > "$dir/upload.jks.base64" || base64 -i "$dir/upload.jks" | tr -d '\n' > "$dir/upload.jks.base64"
    echo "generated $dir/upload.jks (new key: see the CAUTION in this script's header before using it for an existing Play app)"
  fi
  upload=""
  if [[ -e "$dir/upload.jks" && -e "$dir/upload.storepass" ]]; then
    upload="$(keytool -list -v -keystore "$dir/upload.jks" -alias upload -storepass "$(cat "$dir/upload.storepass")" 2>/dev/null \
      | sed -n 's/^[[:space:]]*SHA256:[[:space:]]*//p' | head -1 | tr -d '[:space:]')" || upload=""
    if (( apply )) && [[ -n "$upload" ]]; then echo "$upload" > "$dir/upload.sha256"; fi
  fi
  [[ -n "$upload" || ! -s "$dir/upload.sha256" ]] || upload="$(tr -d '[:space:]' < "$dir/upload.sha256")"   # one put here by hand

  upper="$(echo "$brand" | tr '[:lower:]-' '[:upper:]_')"; var="PLAY_SIGNING_SHA256_$upper"
  play="${!var:-}"; [[ -z "$play" && -s "$dir/play-signing.sha256" ]] && play="$(tr -d '[:space:]' < "$dir/play-signing.sha256")"
  fingerprints=()
  if [[ -n "$play" ]]; then
    [[ "$play" =~ ^([0-9A-Fa-f]{2}:){31}[0-9A-Fa-f]{2}$ ]] || { echo "$brand: '$play' is not a SHA-256 fingerprint (32 colon-separated hex pairs)" >&2; exit 1; }
    fingerprints+=("$(echo "$play" | tr 'a-f' 'A-F')")
    if (( include_upload )) && [[ -n "$upload" ]]; then fingerprints+=("$upload"); fi
    status="Play signing key"
    if (( include_upload )) && [[ -n "$upload" ]]; then status="$status + upload key"; fi
  elif [[ -n "$upload" ]]; then
    # No Play key: the upload key still verifies builds signed with it (CI builds, sideloaded APKs), just not what Play
    # installs, since Play re-signs those. Add the Play key later and re-run; nothing else changes.
    fingerprints+=("$upload")
    status="UPLOAD key only (builds installed from Play won't verify until you add $dir/play-signing.sha256 or \$$var)"
  else
    status="left out of the Android list (no Play signing key and no upload key)"
  fi
  for fp in ${fingerprints[@]+"${fingerprints[@]}"}; do android_links+=("$package:$fp"); done
  summary+=("  $brand ($package): $status")
done

# (bash 3.2 on macOS: an empty array is "unbound" under set -u, hence the ${a[@]+"${a[@]}"} spelling throughout)
join() { local IFS=,; echo "$*"; }
ios_value="$(join ${ios_ids[@]+"${ios_ids[@]}"})"; android_value="$(join ${android_links[@]+"${android_links[@]}"})"
echo "iOS app IDs:        $ios_value"
echo "Android app links:  ${android_value:-(none: iOS only this time)}"
echo "Android, per brand:"; printf '%s\n' ${summary[@]+"${summary[@]}"}

run() { if (( apply )); then "$@"; else printf 'would run:'; printf ' %q' "$@"; echo; fi; }
secret() {  # secret <name> <key> <value>: create or update
  if (( apply )); then
    kubectl ${kubectl_flags[@]+"${kubectl_flags[@]}"} -n "$NAMESPACE" create secret generic "$1" --from-literal="$2=$3" --dry-run=client -o yaml \
      | kubectl ${kubectl_flags[@]+"${kubectl_flags[@]}"} -n "$NAMESPACE" apply -f -
  else
    echo "would run: kubectl ${kubectl_flags[*]:-} -n \${NAMESPACE} create secret generic $1 --from-literal=$2=<value> | kubectl apply -f -"
  fi
}
secret rellm-ios-app app-ids "$ios_value"
if [[ -n "$android_value" ]]; then secret rellm-android-app app-links "$android_value"
else echo "no Android fingerprints: rellm-android-app is left as it is (assetlinks.json unchanged); the iOS secret and restart still go ahead"; fi
# What the secrets now hold, recorded only once they were applied (`set -e` stops before this if either failed).
if (( apply )); then
  echo "$ios_value" > "$keys_dir/ios-app-ids.txt"
  if [[ -n "$android_value" ]]; then echo "$android_value" > "$keys_dir/android-app-links.txt"; fi
fi
# The secrets are read when a pod starts: restart the server so it serves the new association files.
run kubectl ${kubectl_flags[@]+"${kubectl_flags[@]}"} -n "${NAMESPACE:-<NAMESPACE>}" rollout restart deployment rellm
if (( apply )); then
  kubectl ${kubectl_flags[@]+"${kubectl_flags[@]}"} -n "$NAMESPACE" rollout status deployment rellm --timeout=300s
  echo "Check:  curl -i https://<server>/.well-known/apple-app-site-association   (200, application/json, no redirect)"
  echo "        curl -i https://<server>/.well-known/assetlinks.json"
else
  echo "(dry run: nothing was changed in the cluster. Add --apply, with NAMESPACE set, to create the secrets and restart.)"
fi
