#!/usr/bin/env bash
# Gives a Rellm server the App Store Connect API key it connects itself to its app, creates its Market products there and sets
# their prices with (the web app: Server Information -> Market, and the Market page), then restarts it so the new secret takes
# effect. Run it once per server (namespace/cluster) that sells through the App Store.
#
#   NAMESPACE=rellm deploys/app_store_connect_key.sh [--apply] --connect-key <AuthKey_....p8> --connect-issuer-id <UUID>
#   rellm deploy app_store_connect_key -n rellm --connect-key ~/Downloads/AuthKey_ABC123DEFG.p8 \
#       --connect-issuer-id 57246542-96fe-1a63-e053-0824d011072a       # same thing, from a package (`make -C deploys app_store_connect_key`)
#
# The key is a *Team Key*: App Store Connect -> Users and Access -> Integrations -> App Store Connect API -> Team Keys -> +,
# access "App Manager". Download the AuthKey_<key ID>.p8 (Apple offers it once); the issuer ID is shown above the list of keys.
# One key serves every app of the team, so every server. The key ID is read from the file name, or --connect-key-id.
# It is NOT the Apple Push key of native_push_keys.sh, although Apple names both files AuthKey_<key ID>.p8. (An "Individual Key"
# has no issuer ID and doesn't work here.)
#
# Without --apply it is a read-only dry run: it changes nothing -- not the cluster, not a file -- and prints what it would do and
# run. With --apply it keeps a copy of the key you pass (below), creates or updates `rellm-app-store-connect` in NAMESPACE on the
# *current kubectl context*, runs `kubectl rollout restart deployment rellm` and waits for the rollout.
# KUBECTL_FLAGS="--context my-cluster" picks another cluster. The key is passed to kubectl as a file, never as an argument, and
# never printed.
#
# Saved on --apply, so the next server needs only -n (mode 600/700, in $KEYS_DIR -- default ~/.rellm/native-app-keys, beside the
# push keys):
#   <KEYS_DIR>/app-store-connect/AuthKey_<key ID>.p8
#   <KEYS_DIR>/app-store-connect/issuer-id
# A newer key replaces the saved one (the old file is renamed to <name>.old).
#
# A key saved by an admin in the app (Market tab -> App Store Connect API) REPLACES this secret for that server. Use one way or
# the other.
set -euo pipefail

apply=0
namespace="${NAMESPACE:-}"
# Not APP_STORE_CONNECT_KEY_ID and friends: those are the *server's* variables, which ~/.rellm/env (sourced by the launchers) may hold.
connect_key="${CONNECT_KEY:-}"; connect_id="${CONNECT_KEY_ID:-}"; issuer_id="${CONNECT_ISSUER_ID:-}"
while [[ $# -gt 0 ]]; do
  option="$1"; value=""
  case "$option" in
    --apply) apply=1; shift; continue ;;
    -h|--help) sed -n '2,/^set -euo/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'; exit 0 ;;
    --*=*) value="${option#*=}"; option="${option%%=*}"; shift ;;
    --namespace|-n|--connect-key|--connect-key-id|--connect-issuer-id)
      [[ $# -ge 2 ]] || { echo "$option needs a value" >&2; exit 2; }
      value="$2"; shift 2 ;;
    *) echo "unknown option: $option (see --help)" >&2; exit 2 ;;
  esac
  case "$option" in
    --namespace|-n) namespace="$value" ;;
    --connect-key) connect_key="$value" ;;
    --connect-key-id) connect_id="$value" ;;
    --connect-issuer-id) issuer_id="$value" ;;
    *) echo "unknown option: $option (see --help)" >&2; exit 2 ;;
  esac
done
if (( apply )); then [[ -n "$namespace" ]] || { echo "set NAMESPACE (or --namespace): the namespace of the server; there is deliberately no default" >&2; exit 2; }; fi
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
old_keys_dir="$HOME/.rellm-native-app-keys"   # native_app_links.sh's old home; moved here first so it isn't left beside a new one
if (( apply )); then
  rellm_migrate_home
  if [[ -z "${KEYS_DIR:-}" && -d "$old_keys_dir" && ! -e "$keys_dir" ]]; then
    mv "$old_keys_dir" "$keys_dir"
    echo "Moved $old_keys_dir to $keys_dir."
  fi
fi
dir="$keys_dir/app-store-connect"

howto() {
  cat <<'HOWTO'
To make the key (Apple has no API for it, so this one is by hand):
  1. https://appstoreconnect.apple.com/access/integrations/api -> Team Keys -> +
     (the first time, the Account Holder has to request access on that page).
  2. Name it "Rellm Market", access "App Manager".
  3. Download AuthKey_<key ID>.p8 (offered only once) and pass it with --connect-key.
  4. Copy the Issuer ID shown above the list and pass it with --connect-issuer-id.
HOWTO
}

# --- The key: the one passed, else the saved one.
# `--connect-key=~/x` reaches us with the tilde unexpanded.
case "$connect_key" in "~/"*) connect_key="$HOME/${connect_key#"~/"}" ;; esac
key_file=""; key_new=0
if [[ -n "$connect_key" ]]; then
  [[ -f "$connect_key" ]] || { echo "--connect-key: no such file: $connect_key (with 'make -C deploys', give an absolute path)" >&2; exit 1; }
  key_file="$connect_key"; key_new=1
else
  count=0
  for candidate in "$dir"/AuthKey_*.p8; do
    if [[ -f "$candidate" ]]; then count=$((count + 1)); key_file="$candidate"; fi
  done
  (( count <= 1 )) || { echo "$dir holds more than one .p8 key; keep the one to use (or pass --connect-key)" >&2; exit 1; }
  # A corrected key ID is saved (as the file's name), so later runs don't go back to the wrong one.
  if [[ -n "$key_file" && -n "$connect_id" && "$(basename "$key_file")" != "AuthKey_$connect_id.p8" ]]; then key_new=1; fi
fi
if [[ -z "$key_file" ]]; then
  echo "No App Store Connect key: pass --connect-key <AuthKey_....p8> and --connect-issuer-id <UUID>; none is saved in $dir." >&2
  howto >&2
  exit 2
fi
if [[ -z "$connect_id" ]]; then
  name="$(basename "$key_file")"
  if [[ "$name" =~ ^AuthKey_([A-Za-z0-9]{10})\.p8$ ]]; then connect_id="${BASH_REMATCH[1]}"; fi
fi
[[ -n "$connect_id" ]] || { echo "--connect-key-id is required: $(basename "$key_file") isn't named AuthKey_<key ID>.p8" >&2; exit 2; }
[[ "$connect_id" =~ ^[A-Za-z0-9]{10}$ ]] || { echo "the key ID must be 10 letters/digits, got '$connect_id'" >&2; exit 2; }
grep -q -- '-----BEGIN PRIVATE KEY-----' "$key_file" && openssl ec -in "$key_file" -noout -text 2>/dev/null | grep -Eq 'prime256v1|P-256' \
  || { echo "$key_file is not an App Store Connect key (expected the P-256 .p8 file downloaded from Apple)" >&2; exit 1; }
# The two kinds of key look exactly alike, so the one mix-up that can be noticed is.
public="$(openssl ec -in "$key_file" -pubout 2>/dev/null)"
for candidate in "$keys_dir"/push/apns/AuthKey_*.p8 "$keys_dir"/push/apns/*/AuthKey_*.p8; do
  if [[ -f "$candidate" && "$(openssl ec -in "$candidate" -pubout 2>/dev/null || true)" == "$public" ]]; then
    echo "$key_file is your Apple Push key ($candidate), which can't be used here: App Store Connect needs one of its own." >&2
    howto >&2
    exit 1
  fi
done

# --- The issuer ID: the team's, so it outlives a replaced key.
issuer_new=0
if [[ -n "$issuer_id" ]]; then issuer_new=1
elif [[ -f "$dir/issuer-id" ]]; then issuer_id="$(tr -d '[:space:]' < "$dir/issuer-id")"; fi
[[ -n "$issuer_id" ]] || { echo "--connect-issuer-id is required: the Issuer ID shown above the keys at https://appstoreconnect.apple.com/access/integrations/api" >&2; exit 2; }
[[ "$issuer_id" =~ ^[0-9A-Fa-f]{8}(-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}$ ]] \
  || { echo "the issuer ID must look like 57246542-96fe-1a63-e053-0824d011072a, got '$issuer_id'" >&2; exit 2; }

echo "App Store Connect: key $connect_id, issuer $issuer_id"

# Printed last on every apply that leaves a key on this machine, whether or not the rest succeeded.
save_your_key() {
  local f
  for f in "$dir"/AuthKey_*.p8; do
    if [[ -f "$f" ]]; then
      echo
      echo "SAVE YOUR KEY: $f"
      echo "Copy it somewhere safe (a password manager). Apple will not let you download it again."
    fi
  done
}
if (( apply )); then trap save_your_key EXIT; fi

if (( key_new )); then
  saved="$dir/AuthKey_$connect_id.p8"
  if (( apply )); then
    mkdir -p "$dir"; chmod 700 "$keys_dir" "$dir"
    if ! [[ -e "$saved" && "$key_file" -ef "$saved" ]]; then
      cp "$key_file" "$saved.new"
      for old in "$dir"/AuthKey_*.p8; do
        [[ -f "$old" ]] || continue
        if ! cmp -s "$old" "$saved.new"; then mv "$old" "$old.old"; elif [[ "$old" != "$saved" ]]; then rm -f "$old"; fi
      done
      mv "$saved.new" "$saved"
    fi
    chmod 600 "$saved"
    key_file="$saved"
  else
    echo "would save a copy of $key_file as $saved"
  fi
fi
if (( issuer_new )); then
  if (( apply )); then
    mkdir -p "$dir"; chmod 700 "$keys_dir" "$dir"
    printf '%s\n' "$issuer_id" > "$dir/issuer-id"
  else
    echo "would save the issuer ID in $dir/issuer-id"
  fi
fi

# Created, or replaced whole (never merged with what an older one held).
kube() { kubectl ${kubectl_flags[@]+"${kubectl_flags[@]}"} -n "$namespace" "$@"; }
secret_args=(create secret generic rellm-app-store-connect "--from-literal=issuer-id=$issuer_id" "--from-literal=key-id=$connect_id" "--from-file=private-key=$key_file")
if (( ! apply )); then
  printf 'would run: kubectl %s -n %s' "${kubectl_flags[*]:-}" "${namespace:-<NAMESPACE>}"
  printf ' %q' "${secret_args[@]}"; echo ' | kubectl create -f - (or replace, if it exists)'
  echo "would run: kubectl ${kubectl_flags[*]:-} -n ${namespace:-<NAMESPACE>} rollout restart deployment rellm"
  echo "(dry run: nothing was changed. Run app_store_connect_key, with a namespace, to save the key, create the secret and restart.)"
  exit 0
fi
verb=create
if [[ -n "$(kube get secret rellm-app-store-connect --ignore-not-found -o name)" ]]; then verb=replace; fi
kube "${secret_args[@]}" --dry-run=client -o yaml | kube "$verb" -f -

# A namespace set up before these variables were added to the manifests would never read the secret.
if env_names="$(kube get deployment rellm -o 'jsonpath={.spec.template.spec.containers[*].env[*].name}')"; then
  missing=""
  for name in APP_STORE_CONNECT_ISSUER_ID APP_STORE_CONNECT_KEY_ID APP_STORE_CONNECT_PRIVATE_KEY; do
    if [[ " $env_names " != *" $name "* ]]; then missing="$missing $name"; fi
  done
  if [[ -n "$missing" ]]; then
    echo "WARNING: the rellm deployment in $namespace doesn't read$missing -- its manifest is out of date." >&2
    echo "         Update it, or the key isn't used: rellm deploy update_backend_manifest -n $namespace" >&2
  fi
else
  echo "WARNING: couldn't read the rellm deployment in $namespace, so its manifest wasn't checked for the key variables." >&2
fi

kube rollout restart deployment rellm
kube rollout status deployment rellm --timeout=300s
echo "Done. Next, on the site, as an admin: Server Information -> Market -> \"Connect to App Store Connect\", then \"Create In App Store\" on the Market page's products."
echo "A key saved in the site's Market settings (App Store Connect API) would replace this one; clear it there if you have one."
