#!/usr/bin/env bash
# Gives a Rellm server the keys it needs to send push notifications to the native apps (Apple Push for iOS/macOS, Firebase
# Cloud Messaging for Android), then restarts it so the new secrets take effect. Run it once per server (namespace/cluster).
#
#   NAMESPACE=rellm TEAMID=ABCDE12345 deploys/native_push_keys.sh [--apply] [--apns-key <AuthKey_....p8>] [--fcm-key <service-account.json>]
#   rellm deploy native_push_keys -n rellm --team-id ABCDE12345 --apns-key ~/Downloads/AuthKey_ABC123DEFG.p8 \
#       --fcm-key ~/Downloads/my-project-firebase-adminsdk.json        # same thing, from a package (`make -C deploys native_push_keys`)
#
# The two keys (either alone is fine; only the secret for what you have is touched):
#   * Apple: developer portal -> Certificates, Identifiers & Profiles -> Keys -> + -> "Apple Push Notifications service (APNs)",
#     environment "Sandbox & Production". Download the AuthKey_<key ID>.p8 (Apple offers it once). One key serves every brand's
#     app of the team. --apns-key <file>; --team-id is required with it; the key ID is read from the file name, or --apns-key-id.
#     A key Apple limited to ONE environment can't sign for the other: give each its own with --apns-sandbox-key (builds run from
#     Xcode) and/or --apns-production-key (TestFlight and App Store), with --apns-sandbox-key-id / --apns-production-key-id.
#     If such a key belongs to a different team than --team-id: --apns-sandbox-team-id / --apns-production-team-id (remembered
#     with the key; delete <KEYS_DIR>/push/apns/<environment>/team-id to go back to the shared one).
#   * Firebase: console -> Project settings -> Service accounts -> Generate new private key (a .json file; *not*
#     google-services.json). --fcm-key <file>. A server only notifies apps registered in that key's Firebase project.
#     **Or let this script make it**: --create-fcm-key <firebase project ID> (needs `gcloud`, signed in with `gcloud auth login`
#     to an Owner of the project). With --apply, and only if no Firebase key is saved yet, it enables the FCM API, makes a
#     `rellm-push` service account that may only send messages, and saves a new key for it.
#   * Apple has no API or tool that can create an APNs key: that one is always made by hand, as above.
#
# Without --apply it is a read-only dry run: it changes nothing -- not the cluster, not a file -- and prints what it would do and
# run. With --apply it keeps a copy of each key you pass (below), creates or updates `rellm-apns` / `rellm-fcm` in NAMESPACE on the
# *current kubectl context*, runs `kubectl rollout restart deployment rellm` and waits for the rollout.
# KUBECTL_FLAGS="--context my-cluster" picks another cluster. Keys are passed to kubectl as files, never as arguments, and never
# printed.
#
# Keys are saved on --apply, so the next server needs no --apns-key/--fcm-key (mode 600/700, in $KEYS_DIR -- default
# ~/.rellm/native-app-keys, beside native_app_links.sh's per-brand directories):
#   <KEYS_DIR>/push/apns/AuthKey_<key ID>.p8             the "Sandbox & Production" key
#   <KEYS_DIR>/push/apns/sandbox/AuthKey_<key ID>.p8     a sandbox-only key
#   <KEYS_DIR>/push/apns/production/AuthKey_<key ID>.p8  a production-only key
#   <KEYS_DIR>/push/fcm-service-account.json
# A newer key for a slot replaces the saved one (the old file is renamed to <name>.old).
#
# Each secret is written whole from what is saved plus what you pass: a key this machine doesn't have is not in it afterwards.
# Run it from the machine that holds your keys (or copy <KEYS_DIR>/push there).
#
# A key saved by an admin in the app (Sign In & Contact -> Apple Push (APNs) / Firebase Push (FCM)) REPLACES these secrets for
# that server. Use one way or the other.
set -euo pipefail

apply=0
namespace="${NAMESPACE:-}"
team_id="${TEAMID:-}"
# Not APNS_KEY_ID and friends: those are the *server's* variables, which ~/.rellm/env (sourced by the launchers) may hold.
apns_key="${PUSH_APNS_KEY:-}";                   apns_id="${PUSH_APNS_KEY_ID:-}"
apns_sandbox_key="${PUSH_APNS_SANDBOX_KEY:-}";   apns_sandbox_id="${PUSH_APNS_SANDBOX_KEY_ID:-}"
sandbox_team="${PUSH_APNS_SANDBOX_TEAM_ID:-}";  production_team="${PUSH_APNS_PRODUCTION_TEAM_ID:-}"
apns_production_key="${PUSH_APNS_PRODUCTION_KEY:-}"; apns_production_id="${PUSH_APNS_PRODUCTION_KEY_ID:-}"
fcm_key="${PUSH_FCM_KEY:-}"
fcm_project="${PUSH_CREATE_FCM_KEY:-}"
while [[ $# -gt 0 ]]; do
  option="$1"; value=""
  case "$option" in
    --apply) apply=1; shift; continue ;;
    -h|--help) sed -n '2,/^set -euo/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'; exit 0 ;;
    --*=*) value="${option#*=}"; option="${option%%=*}"; shift ;;
    --team-id|--namespace|-n|--apns-key|--apns-key-id|--apns-sandbox-key|--apns-sandbox-key-id|--apns-sandbox-team-id|--apns-production-key|--apns-production-key-id|--apns-production-team-id|--fcm-key|--create-fcm-key)
      [[ $# -ge 2 ]] || { echo "$option needs a value" >&2; exit 2; }
      value="$2"; shift 2 ;;
    *) echo "unknown option: $option (see --help)" >&2; exit 2 ;;
  esac
  case "$option" in
    --team-id) team_id="$value" ;;
    --namespace|-n) namespace="$value" ;;
    --apns-key) apns_key="$value" ;;
    --apns-key-id) apns_id="$value" ;;
    --apns-sandbox-key) apns_sandbox_key="$value" ;;
    --apns-sandbox-key-id) apns_sandbox_id="$value" ;;
    --apns-sandbox-team-id) sandbox_team="$value" ;;
    --apns-production-key) apns_production_key="$value" ;;
    --apns-production-key-id) apns_production_id="$value" ;;
    --apns-production-team-id) production_team="$value" ;;
    --fcm-key) fcm_key="$value" ;;
    --create-fcm-key) fcm_project="$value" ;;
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
push_dir="$keys_dir/push"

# `--apns-key=~/x` reaches us with the tilde unexpanded.
expand() { case "$1" in "~/"*) printf '%s' "$HOME/${1#"~/"}" ;; *) printf '%s' "$1" ;; esac; }
is_apple_id() { [[ "$1" =~ ^[A-Za-z0-9]{10}$ ]]; }

# apns_slot <label> <flag> <given file> <given key ID> <saved directory>
# Sets slot_file (empty when this slot has no key), slot_id and slot_new (1 when the file was given and should be saved).
apns_slot() {
  local label="$1" flag="$2" given id="$4" dir="$5" name candidate count=0 found=""
  given="$(expand "$3")"
  slot_file=""; slot_id=""; slot_new=0
  if [[ -n "$given" ]]; then
    [[ -f "$given" ]] || { echo "$flag: no such file: $given (with 'make -C deploys', give an absolute path)" >&2; exit 1; }
    slot_file="$given"; slot_new=1
  else
    # Counted by hand: macOS's bash 3.2 can't be trusted with indexes into an appended-to empty array.
    for candidate in "$dir"/AuthKey_*.p8; do
      if [[ -f "$candidate" ]]; then count=$((count + 1)); found="$candidate"; fi
    done
    (( count <= 1 )) || { echo "$dir holds more than one .p8 key; keep the one to use (or pass $flag)" >&2; exit 1; }
    slot_file="$found"
    # A corrected key ID is saved (as the file's name), so later runs don't go back to the wrong one.
    if [[ -n "$found" && -n "$id" && "$(basename "$found")" != "AuthKey_$id.p8" ]]; then slot_new=1; fi
  fi
  if [[ -z "$slot_file" ]]; then
    [[ -z "$id" ]] || { echo "$flag-id was given, but there is no $label key: pass $flag <file>" >&2; exit 2; }
    return 0
  fi
  if [[ -z "$id" ]]; then
    name="$(basename "$slot_file")"
    if [[ "$name" =~ ^AuthKey_([A-Za-z0-9]{10})\.p8$ ]]; then id="${BASH_REMATCH[1]}"; fi
  fi
  [[ -n "$id" ]] || { echo "$flag-id is required: $(basename "$slot_file") isn't named AuthKey_<key ID>.p8" >&2; exit 2; }
  is_apple_id "$id" || { echo "the $label key ID must be 10 letters/digits, got '$id'" >&2; exit 2; }
  grep -q -- '-----BEGIN PRIVATE KEY-----' "$slot_file" && openssl ec -in "$slot_file" -noout -text 2>/dev/null | grep -Eq 'prime256v1|P-256' \
    || { echo "$slot_file is not an APNs key (expected the P-256 .p8 file downloaded from Apple)" >&2; exit 1; }
  slot_id="$id"
}

apns_slot "APNs" --apns-key "$apns_key" "$apns_id" "$push_dir/apns"
shared_file="$slot_file"; shared_id="$slot_id"; shared_new="$slot_new"
apns_slot "sandbox APNs" --apns-sandbox-key "$apns_sandbox_key" "$apns_sandbox_id" "$push_dir/apns/sandbox"
sandbox_file="$slot_file"; sandbox_id="$slot_id"; sandbox_new="$slot_new"
apns_slot "production APNs" --apns-production-key "$apns_production_key" "$apns_production_id" "$push_dir/apns/production"
production_file="$slot_file"; production_id="$slot_id"; production_new="$slot_new"

# slot_team_id <label> <flag> <given team ID> <key file> <saved directory>: sets slot_team (empty: the shared team) and
# slot_team_new (1 when it was given and should be saved) and slot_team_stale (1 when a saved one belongs to a replaced key).
slot_team_id() {
  local label="$1" flag="$2" file="$4" dir="$5"
  slot_team="$3"; slot_team_new=0; slot_team_stale=0
  local candidate same_key=0 public
  if [[ -n "$slot_team" ]]; then
    [[ -n "$file" ]] || { echo "$flag was given, but there is no $label key" >&2; exit 2; }
    slot_team_new=1
  elif [[ -n "$file" && -f "$dir/team-id" ]]; then
    # A saved team ID goes with the saved key, never with a different one. Compared by public key, not bytes: the same
    # key renamed, or re-exported with other line endings, is still that key.
    public="$(openssl ec -in "$file" -pubout 2>/dev/null)"
    for candidate in "$dir"/AuthKey_*.p8; do
      if [[ -f "$candidate" && "$(openssl ec -in "$candidate" -pubout 2>/dev/null || true)" == "$public" ]]; then same_key=1; fi
    done
    if (( same_key )); then slot_team="$(tr -d '[:space:]' < "$dir/team-id")"; else slot_team_stale=1; fi
  fi
  [[ -z "$slot_team" ]] || is_apple_id "$slot_team" || { echo "the $label team ID must be 10 letters/digits, got '$slot_team'" >&2; exit 2; }
}
slot_team_id "sandbox APNs" --apns-sandbox-team-id "$sandbox_team" "$sandbox_file" "$push_dir/apns/sandbox"
sandbox_team="$slot_team"; sandbox_team_new="$slot_team_new"; sandbox_team_stale="$slot_team_stale"
slot_team_id "production APNs" --apns-production-team-id "$production_team" "$production_file" "$push_dir/apns/production"
production_team="$slot_team"; production_team_new="$slot_team_new"; production_team_stale="$slot_team_stale"

have_apns=0
if [[ -n "$shared_file$sandbox_file$production_file" ]]; then
  have_apns=1
  # Not needed if every key has a team of its own.
  if [[ -n "$shared_file" || ( -n "$sandbox_file" && -z "$sandbox_team" ) || ( -n "$production_file" && -z "$production_team" ) ]]; then
    [[ -n "$team_id" ]] || { echo "TEAMID (or --team-id) is required with an APNs key: your Apple team ID, 10 letters/digits" >&2; exit 2; }
  fi
  [[ -z "$team_id" ]] || is_apple_id "$team_id" || { echo "TEAMID must be 10 letters/digits, got '$team_id'" >&2; exit 2; }
fi

apns_howto() {
  cat <<'HOWTO'
To make the Apple key (Apple has no API for it, so this one is by hand):
  1. https://developer.apple.com/account/resources/authkeys/list -> +
  2. Check "Apple Push Notifications service (APNs)", environment "Sandbox & Production".
  3. Download AuthKey_<key ID>.p8 (offered only once) and pass it with --apns-key.
  --team-id is your Team ID: https://developer.apple.com/account#MembershipDetailsCard
HOWTO
}
fcm_howto() {
  cat <<'HOWTO'
To make the Firebase key, either let this command do it: --create-fcm-key <Firebase project ID> (needs gcloud).
Or by hand:
  1. https://console.firebase.google.com/project/_/settings/serviceaccounts/adminsdk -> pick the project
     (no project yet? https://console.firebase.google.com/ -> create one).
  2. "Generate new private key", and pass the downloaded .json with --fcm-key.
HOWTO
}

# Printed last on every apply that leaves keys on this machine, whether or not the rest succeeded.
save_your_keys() {
  local files=() f
  for f in "$push_dir"/apns/AuthKey_*.p8 "$push_dir"/apns/*/AuthKey_*.p8 "$push_dir/fcm-service-account.json"; do
    [[ -f "$f" ]] && files+=("$f")
  done
  (( ${#files[@]} )) || return 0
  cat <<'BANNER'

################################################################################
 ####    ###   #   #  #####     #   #   ###   #   #  ####
#       #   #  #   #  #          # #   #   #  #   #  #   #
 ###    #####  #   #  ####        #    #   #  #   #  ####
    #   #   #   # #   #           #    #   #  #   #  #  #
####    #   #    #    #####       #     ###    ###   #   #

                    #   #  #####  #   #   ####
                    #  #   #       # #   #
                    ###    ####     #     ###
                    #  #   #        #        #
                    #   #  #####    #    ####
################################################################################
BANNER
  echo "Your push notification keys are here:"
  for f in "${files[@]}"; do echo "    $f"; done
  echo "Copy them somewhere safe (a password manager). Apple will not let you download its key again."
}

# --- Firebase
# The first string value of a top-level-looking field; enough to check and name a Google key file without needing jq.
json_field() { tr -d '\r\n' < "$1" | grep -o "\"$2\"[[:space:]]*:[[:space:]]*\"[^\"]*\"" | head -1 | sed 's/.*:[[:space:]]*"//; s/"$//' || true; }
create_fcm=0
if [[ -n "$fcm_project" ]]; then
  [[ -z "$fcm_key" ]] || { echo "pass --fcm-key or --create-fcm-key, not both" >&2; exit 2; }
  [[ "$fcm_project" =~ ^[a-z][a-z0-9-]{4,28}[a-z0-9]$ ]] || { echo "--create-fcm-key needs a Firebase project ID (as in the console's Project settings), got '$fcm_project'" >&2; exit 2; }
  if [[ -f "$push_dir/fcm-service-account.json" ]]; then
    saved_project="$(json_field "$push_dir/fcm-service-account.json" project_id)"
    [[ "$saved_project" == "$fcm_project" ]] || { echo "the saved Firebase key ($push_dir/fcm-service-account.json) is for project '$saved_project', not '$fcm_project': move it away to make a new one, or drop --create-fcm-key to use it" >&2; exit 1; }
    echo "A Firebase key is already saved at $push_dir/fcm-service-account.json: using it (move it away to make a new one)."
  else
    command -v gcloud >/dev/null 2>&1 || { echo "--create-fcm-key needs gcloud (brew install --cask google-cloud-sdk; then gcloud auth login)" >&2; exit 1; }
    create_fcm=1
  fi
fi
if (( apply )); then trap save_your_keys EXIT; fi
if (( create_fcm )); then
  account="rellm-push@$fcm_project.iam.gserviceaccount.com"
  if (( apply )); then
    echo "Creating a Firebase key in $fcm_project..."
    gcloud services enable fcm.googleapis.com iam.googleapis.com --project "$fcm_project"
    if ! gcloud iam service-accounts describe "$account" --project "$fcm_project" >/dev/null 2>&1; then
      gcloud iam service-accounts create rellm-push --display-name "Rellm push notifications" --project "$fcm_project"
    fi
    # A service account made a moment ago may not be visible yet.
    for attempt in 1 2 3 4 5; do
      gcloud projects add-iam-policy-binding "$fcm_project" --member "serviceAccount:$account" \
        --role roles/firebasecloudmessaging.admin --condition None >/dev/null && break
      (( attempt < 5 )) || { echo "couldn't let $account send messages in $fcm_project (see the error above)" >&2; exit 1; }
      sleep "${PUSH_RETRY_SECONDS:-5}"
    done
    mkdir -p "$push_dir"; chmod 700 "$keys_dir" "$push_dir"
    gcloud iam service-accounts keys create "$push_dir/fcm-service-account.json.new" --iam-account "$account" --project "$fcm_project"
    mv "$push_dir/fcm-service-account.json.new" "$push_dir/fcm-service-account.json"
    chmod 600 "$push_dir/fcm-service-account.json"
  else
    echo "would create a Firebase key for $account (enabling the FCM API) and save it as $push_dir/fcm-service-account.json"
  fi
fi
fcm_file="$(expand "$fcm_key")"; fcm_new=0
if [[ -n "$fcm_file" ]]; then
  [[ -f "$fcm_file" ]] || { echo "--fcm-key: no such file: $fcm_file (with 'make -C deploys', give an absolute path)" >&2; exit 1; }
  fcm_new=1
elif [[ -f "$push_dir/fcm-service-account.json" ]]; then
  fcm_file="$push_dir/fcm-service-account.json"
fi
if [[ -n "$fcm_file" ]]; then
  [[ "$(json_field "$fcm_file" type)" == service_account && -n "$(json_field "$fcm_file" project_id)" && -n "$(json_field "$fcm_file" client_email)" && -n "$(json_field "$fcm_file" private_key)" ]] \
    || { echo "$fcm_file is not a Firebase service account key (Project settings -> Service accounts -> Generate new private key; google-services.json is a different file)" >&2; exit 1; }
fi

# (A dry run that would create the Firebase key has something to show, though no file yet.)
if (( ! have_apns && ! create_fcm )) && [[ -z "$fcm_file" ]]; then
  echo "No push keys: pass --apns-key <AuthKey_....p8> and/or --fcm-key <service-account.json> (or --create-fcm-key <project>); none are saved in $push_dir." >&2
  apns_howto >&2
  fcm_howto >&2
  exit 2
fi

if (( have_apns )); then
  echo "Apple Push (team ${team_id:-per key}):"
  [[ -z "$shared_file" ]] || echo "  key $shared_id for sandbox and production"
  [[ -z "$sandbox_file" ]] || echo "  key $sandbox_id for sandbox only${sandbox_team:+ (team $sandbox_team)}"
  [[ -z "$production_file" ]] || echo "  key $production_id for production only${production_team:+ (team $production_team)}"
  if [[ -z "$shared_file" && -z "$production_file" ]]; then echo "  NOTE: no production key -- TestFlight and App Store installs get no pushes."; fi
  if [[ -z "$shared_file" && -z "$sandbox_file" ]]; then echo "  NOTE: no sandbox key -- builds run from Xcode get no pushes."; fi
else
  echo "Apple Push: no key; rellm-apns is left as it is."
  apns_howto
fi
if [[ -n "$fcm_file" ]]; then echo "Firebase (Android): project $(json_field "$fcm_file" project_id), $(json_field "$fcm_file" client_email)"
elif (( create_fcm )); then echo "Firebase (Android): a new key for project $fcm_project"
else echo "Firebase (Android): no key; rellm-fcm is left as it is."; fcm_howto; fi

# save <given file> <destination directory> <name> <glob of the keys it replaces>: sets saved_as to the file to use from now on.
save() {
  local from="$1" dir="$2" name="$3" glob="$4" old
  saved_as="$from"
  if (( ! apply )); then echo "would save a copy of $from as $dir/$name"; return 0; fi
  mkdir -p "$dir"; chmod 700 "$keys_dir" "$push_dir" "$dir"
  if ! [[ -e "$dir/$name" && "$from" -ef "$dir/$name" ]]; then
    cp "$from" "$dir/$name.new"
    for old in "$dir"/$glob; do
      [[ -f "$old" ]] || continue
      if ! cmp -s "$old" "$dir/$name.new"; then mv "$old" "$old.old"; elif [[ "$old" != "$dir/$name" ]]; then rm -f "$old"; fi
    done
    mv "$dir/$name.new" "$dir/$name"
  fi
  chmod 600 "$dir/$name"
  saved_as="$dir/$name"
}
if (( shared_new )); then save "$shared_file" "$push_dir/apns" "AuthKey_$shared_id.p8" 'AuthKey_*.p8'; shared_file="$saved_as"; fi
if (( sandbox_new )); then save "$sandbox_file" "$push_dir/apns/sandbox" "AuthKey_$sandbox_id.p8" 'AuthKey_*.p8'; sandbox_file="$saved_as"; fi
if (( production_new )); then save "$production_file" "$push_dir/apns/production" "AuthKey_$production_id.p8" 'AuthKey_*.p8'; production_file="$saved_as"; fi
save_team() {  # save_team <team ID> <slot directory>
  if (( ! apply )); then echo "would save the team ID $1 in $2/team-id"; return 0; fi
  mkdir -p "$2"; chmod 700 "$keys_dir" "$push_dir" "$2"
  printf '%s\n' "$1" > "$2/team-id"
}
if (( sandbox_team_new )); then save_team "$sandbox_team" "$push_dir/apns/sandbox"; fi
if (( production_team_new )); then save_team "$production_team" "$push_dir/apns/production"; fi
forget_team() {  # forget_team <slot directory>: its saved team ID was for the key just replaced
  if (( apply )); then rm -f "$1/team-id"; else echo "would forget the team ID saved for the replaced key in $1"; fi
}
if (( sandbox_team_stale )); then forget_team "$push_dir/apns/sandbox"; fi
if (( production_team_stale )); then forget_team "$push_dir/apns/production"; fi
if (( fcm_new )); then save "$fcm_file" "$push_dir" fcm-service-account.json fcm-service-account.json; fcm_file="$saved_as"; fi

# secret <name> <--from-literal=... | --from-file=...>...: create, or replace whole. Not `apply` over an existing one: that keeps
# fields it didn't set itself, and an old sandbox/production key left in rellm-apns would still be the one the server uses.
secret() {
  local name="$1" existing verb=create; shift
  if (( apply )); then
    existing="$(kubectl ${kubectl_flags[@]+"${kubectl_flags[@]}"} -n "$namespace" get secret "$name" --ignore-not-found -o name)"
    if [[ -n "$existing" ]]; then verb=replace; fi
    kubectl ${kubectl_flags[@]+"${kubectl_flags[@]}"} -n "$namespace" create secret generic "$name" "$@" --dry-run=client -o yaml \
      | kubectl ${kubectl_flags[@]+"${kubectl_flags[@]}"} -n "$namespace" "$verb" -f -
  else
    printf 'would run: kubectl %s -n %s create secret generic %s' "${kubectl_flags[*]:-}" "${namespace:-<NAMESPACE>}" "$name"
    printf ' %q' "$@"; echo ' | kubectl create -f - (or replace, if it exists)'
  fi
}
if (( have_apns )); then
  args=()
  if [[ -n "$team_id" ]]; then args+=("--from-literal=team-id=$team_id"); fi
  if [[ -n "$shared_file" ]]; then args+=("--from-literal=key-id=$shared_id" "--from-file=private-key=$shared_file"); fi
  if [[ -n "$sandbox_file" ]]; then args+=("--from-literal=sandbox-key-id=$sandbox_id" "--from-file=sandbox-private-key=$sandbox_file"); fi
  if [[ -n "$sandbox_team" ]]; then args+=("--from-literal=sandbox-team-id=$sandbox_team"); fi
  if [[ -n "$production_file" ]]; then args+=("--from-literal=production-key-id=$production_id" "--from-file=production-private-key=$production_file"); fi
  if [[ -n "$production_team" ]]; then args+=("--from-literal=production-team-id=$production_team"); fi
  secret rellm-apns "${args[@]}"
fi
if [[ -n "$fcm_file" ]]; then secret rellm-fcm "--from-file=service-account-json=$fcm_file"
elif (( create_fcm )); then secret rellm-fcm "--from-file=service-account-json=$push_dir/fcm-service-account.json"; fi

# A namespace set up before these variables were added to the manifests would never read the secrets.
if (( apply )); then
  if env_names="$(kubectl ${kubectl_flags[@]+"${kubectl_flags[@]}"} -n "$namespace" get deployment rellm \
      -o 'jsonpath={.spec.template.spec.containers[*].env[*].name}')"; then
    needed=()
    if [[ -n "$team_id" ]] && (( have_apns )); then needed+=(APNS_TEAM_ID); fi
    if [[ -n "$sandbox_team" ]]; then needed+=(APNS_SANDBOX_TEAM_ID); fi
    if [[ -n "$production_team" ]]; then needed+=(APNS_PRODUCTION_TEAM_ID); fi
    if [[ -n "$shared_file" ]]; then needed+=(APNS_KEY_ID APNS_PRIVATE_KEY); fi
    if [[ -n "$sandbox_file" ]]; then needed+=(APNS_SANDBOX_KEY_ID APNS_SANDBOX_PRIVATE_KEY); fi
    if [[ -n "$production_file" ]]; then needed+=(APNS_PRODUCTION_KEY_ID APNS_PRODUCTION_PRIVATE_KEY); fi
    if [[ -n "$fcm_file" ]]; then needed+=(FCM_SERVICE_ACCOUNT_JSON); fi
    missing=""
    for name in ${needed[@]+"${needed[@]}"}; do
      if [[ " $env_names " != *" $name "* ]]; then missing="$missing $name"; fi
    done
    if [[ -n "$missing" ]]; then
      echo "WARNING: the rellm deployment in $namespace doesn't read$missing -- its manifest is out of date." >&2
      echo "         Update it, or nothing is sent with those: rellm deploy update_backend_manifest -n $namespace" >&2
    fi
  else
    echo "WARNING: couldn't read the rellm deployment in $namespace, so its manifest wasn't checked for the key variables." >&2
  fi
fi

run() { if (( apply )); then "$@"; else printf 'would run:'; printf ' %q' "$@"; echo; fi; }
run kubectl ${kubectl_flags[@]+"${kubectl_flags[@]}"} -n "${namespace:-<NAMESPACE>}" rollout restart deployment rellm
if (( apply )); then
  kubectl ${kubectl_flags[@]+"${kubectl_flags[@]}"} -n "$namespace" rollout status deployment rellm --timeout=300s
  echo "Done. A key saved in this server's Sign In & Contact settings would replace these; remove it there if you have one."
else
  echo "(dry run: nothing was changed. Add --apply, with NAMESPACE set, to save the keys, create the secrets and restart.)"
fi
