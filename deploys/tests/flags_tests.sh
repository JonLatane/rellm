#!/bin/bash
# distributables.sh's _rellm_deploys_run, which both `rellm` launchers use for `rellm deploy`:
# kubectl-style flags become make variables, everything else is forwarded untouched. Runs it with a
# stub `make` that just records its arguments, under the system bash (3.2 on macOS) and `bash`.
. "$(dirname "$0")/lib.sh"
sandbox_init
begin "rellm deploy flag translation"

printf '#!/bin/bash\necho "make $*" >> "$STUB_LOG"\n' > "$SANDBOX/bin/make"
chmod +x "$SANDBOX/bin/make"

# deploy_args <args...>: the make invocation _rellm_deploys_run produces.
deploy_args() {
  reset_stub_log
  run "$SHELL_UNDER_TEST" -c 'set -euo pipefail; . "$1"; shift; _rellm_deploys_run /d "$@"' _ "$DEPLOYS_SRC/distributables.sh" "$@"
  STATUS_SAVED=$STATUS
  stub_calls
}

check_args() {
  local description="$1" expected="$2"
  shift 2
  local actual
  actual="$(deploy_args "$@")"
  check_eq "$description" "make --no-print-directory -C /d${expected:+ $expected}" "$actual"
}

for SHELL_UNDER_TEST in bash /bin/bash; do
  [ -x "$(command -v "$SHELL_UNDER_TEST")" ] || continue
  echo " ($SHELL_UNDER_TEST: $("$SHELL_UNDER_TEST" --version | head -n 1))"
  check_args "-n <ns>" "view_server_logs NAMESPACE=my-site" view_server_logs -n my-site
  check_args "--namespace <ns>" "view_server_logs NAMESPACE=my-site" view_server_logs --namespace my-site
  check_args "--namespace=<ns>" "view_server_logs NAMESPACE=my-site" view_server_logs --namespace=my-site
  check_args "-n<ns>" "view_server_logs NAMESPACE=my-site" view_server_logs -nmy-site
  check_args "-n=<ns>" "view_server_logs NAMESPACE=my-site" view_server_logs -n=my-site
  check_args "the flag may come first" "NAMESPACE=my-site create_backend_data create_internal_backend" -n my-site create_backend_data create_internal_backend
  check_args "--domain <d>" "add_ingress_domain NAMESPACE=x DOMAIN=a.example.com" add_ingress_domain -n x --domain a.example.com
  check_args "--domain=<d>" "add_ingress_domain NAMESPACE=x DOMAIN=a.example.com" add_ingress_domain -n x --domain=a.example.com
  check_args "--confirm <v>" "delete_backend_data_pvcs NAMESPACE=x CONFIRM=x" delete_backend_data_pvcs -n x --confirm x
  check_args "--confirm=<v>" "delete_backend_data_pvcs NAMESPACE=x CONFIRM=x" delete_backend_data_pvcs -n x --confirm=x
  check_args "--team-id <id>" "native_app_links NAMESPACE=x TEAMID=ABCDE12345" native_app_links -n x --team-id ABCDE12345
  check_args "--team-id=<id>" "native_app_links NAMESPACE=x TEAMID=ABCDE12345" native_app_links -n x --team-id=ABCDE12345
  check_args "--brand <b>" "native_app_links NAMESPACE=x BRAND=bullcity" native_app_links -n x --brand bullcity
  check_args "--brand=<b>" "native_app_links NAMESPACE=x BRAND=bullcity" native_app_links -n x --brand=bullcity
  check_args "--apns-key <file>" "native_push_keys PUSH_APNS_KEY=/k/A.p8" native_push_keys --apns-key /k/A.p8
  check_args "--apns-key=<file>, relative" "native_push_keys PUSH_APNS_KEY=$PWD/A.p8" native_push_keys --apns-key=A.p8
  check_args "--apns-sandbox-key and its ID" "native_push_keys PUSH_APNS_SANDBOX_KEY=/k/s.p8 PUSH_APNS_SANDBOX_KEY_ID=ABCDE12345" native_push_keys --apns-sandbox-key /k/s.p8 --apns-sandbox-key-id ABCDE12345
  check_args "--apns-sandbox-team-id" "native_push_keys PUSH_APNS_SANDBOX_TEAM_ID=ABCDE12345" native_push_keys --apns-sandbox-team-id ABCDE12345
  check_args "--apns-production-key(-id)=" "native_push_keys PUSH_APNS_PRODUCTION_KEY=/k/p.p8 PUSH_APNS_PRODUCTION_KEY_ID=ABCDE12345" native_push_keys --apns-production-key=/k/p.p8 --apns-production-key-id=ABCDE12345
  check_args "--fcm-key <file>" "native_push_keys PUSH_FCM_KEY=/k/f.json" native_push_keys --fcm-key /k/f.json
  check_args "--create-fcm-key <project>" "native_push_keys PUSH_CREATE_FCM_KEY=my-proj" native_push_keys --create-fcm-key my-proj
  check_args "--create-fcm-key=<project>" "native_push_keys PUSH_CREATE_FCM_KEY=my-proj" native_push_keys --create-fcm-key=my-proj
  check_args "--connect-key <file> and the issuer" "app_store_connect_key_plan CONNECT_KEY=/k/A.p8 CONNECT_ISSUER_ID=u-1" app_store_connect_key_plan --connect-key /k/A.p8 --connect-issuer-id u-1
  check_args "--connect-key=<file>, relative, and its ID" "app_store_connect_key_plan CONNECT_KEY=$PWD/A.p8 CONNECT_KEY_ID=ABCDE12345" app_store_connect_key_plan --connect-key=A.p8 --connect-key-id=ABCDE12345
  check_args "--tail" "view_job_logs NAMESPACE=x LOG_TAIL=1" view_job_logs -n x --tail
  check_args "--lines <n>" "view_job_logs NAMESPACE=x LOG_LINES=20" view_job_logs -n x --lines 20
  check_args "--lines=<n>" "view_job_logs NAMESPACE=x LOG_LINES=20" view_job_logs -n x --lines=20
  check_args "all log flags together" "view_tmux_logs NAMESPACE=x LOG_TAIL=1 LOG_LINES=5" view_tmux_logs -n x --tail --lines 5
  check_args "VAR=value arguments are forwarded as-is" "add_ingress_domain NAMESPACE=x CONFIRM=x DOMAIN=a.example.com" add_ingress_domain -n x CONFIRM=x DOMAIN=a.example.com
  check_args "NAMESPACE=<ns> still works" "get_backend_all NAMESPACE=x" get_backend_all NAMESPACE=x
  check_args "make's own long flags (--dry-run) are untouched" "--dry-run NAMESPACE=x get_backend_all" --dry-run -n x get_backend_all
  check_args "no arguments at all (empty array under set -u)" ""

  for flag in -n --namespace --lines --domain --confirm --team-id --brand --apns-key --apns-key-id --fcm-key --connect-key --connect-issuer-id; do
    deploy_args view_server_logs "$flag" > /dev/null
    check_nonzero "$flag without a value fails" "$STATUS_SAVED"
    check_contains "$flag without a value says so" "$OUT" "needs a value"
  done
done

finish
