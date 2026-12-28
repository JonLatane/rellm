#!/bin/bash
# The Homebrew and Linux `rellm` launchers, end to end, for their deploy-related commands: laid out like
# the real packages (see install_launchers in lib.sh), with the stub kubectl.
. "$(dirname "$0")/lib.sh"
sandbox_init
install_launchers

[ -f "$REPO_ROOT/docs/rellm_linux.sh" ] || { echo "(skipping launchers: docs/ not present)"; exit 0; }

# complete <words...>: the bash completions for `rellm <words...>`, one per line. The last word is the
# one being completed ("" for a bare TAB).
complete_bash() {
  local count=$#
  run bash -c '
    eval "$(rellm completion bash)"
    COMP_WORDS=(rellm "$@")
    COMP_CWORD=$#
    _rellm_complete
    printf "%s\n" ${COMPREPLY[@]+"${COMPREPLY[@]}"}' _ "$@"
}

# GitHub's releases list, deliberately out of order.
stub_releases() {
  cat > "$SANDBOX/bin/curl" <<'STUB'
#!/bin/bash
printf '[{"tag_name": "v0.5.553-20261201-aaa"},\n {"tag_name": "v0.5.554-20261222-ccc"},\n {"tag_name": "v0.5.554-20261221-bbb"}]\n'
STUB
  chmod +x "$SANDBOX/bin/curl"
}

for name in linux homebrew; do
  if [ "$name" = linux ]; then launcher="$LAUNCHER_LINUX"; else launcher="$LAUNCHER_HOMEBREW"; fi
  use_launcher "$launcher"
  begin "launcher: $name"

  # --- rellm deploy, end to end ---
  run bash "$launcher" deploy view_server_logs -n my-ns
  check_status "deploy view_server_logs -n my-ns" 0 "$STATUS"
  check_contains "deploy runs the bundled Makefile against kubectl" "$OUT" "[pod/rellm-a/rellm] first from a"
  run env KEYS_DIR="$SANDBOX/keys" bash "$launcher" deploy native_app_links_plan --team-id ABCDE12345 --brand bullcity
  check_status "deploy native_app_links_plan --team-id --brand" 0 "$STATUS"
  check_contains "the flags reach native_app_links.sh" "$OUT" "iOS app IDs:        ABCDE12345.org.rellm.bullcity"
  # A relative key path is relative to where `rellm` runs, not to the bundled deploys/ make runs in.
  mkdir -p "$SANDBOX/my keys"
  echo '{"type":"service_account","project_id":"p1","client_email":"a@p1","private_key":"k"}' > "$SANDBOX/my keys/fcm\$1.json"
  run bash -c 'cd "$1" && KEYS_DIR="$2" bash "$3" deploy native_push_keys_plan --fcm-key "my keys/fcm\$1.json"' _ "$SANDBOX" "$SANDBOX/keys" "$launcher"
  check_status "deploy native_push_keys_plan --fcm-key <relative path>" 0 "$STATUS"
  check_contains "the key file reaches native_push_keys.sh" "$OUT" "project p1"
  run bash "$launcher" deploy add_ingress_domain
  check_contains "deploy forwards make's errors (namespace required)" "$OUT" "NAMESPACE is required"

  # --- rellm help deploys ---
  run bash "$launcher" help deploys
  check_status "help deploys" 0 "$STATUS"
  check_eq "help deploys (stdout not a terminal) prints deploys/README.md" "$(cat "$DEPLOYS_SRC/README.md")" "$OUT"
  run bash "$launcher" help
  check_contains "plain help mentions help deploys" "$OUT" "rellm help deploys"
  check_contains "plain help: deploys guide is a copy of the GitHub page for this release" "$OUT" "https://github.com/JonLatane/rellm/blob/v$STUB_RELEASE/deploys/README.md"
  check_contains "plain help: ... as of this release" "$OUT" "as of release $STUB_RELEASE."
  run bash "$launcher" help bogus
  check_nonzero "help <unknown topic> fails" "$STATUS"
  check_contains "help <unknown topic> shows usage" "$OUT" "Usage: rellm help [deploys]"

  # --- namespace and target lists, as the completion scripts use them ---
  run bash "$launcher" --list-namespaces
  check_eq "--list-namespaces lists the cluster's namespaces" "default"$'\n'"my-site"$'\n'"my-other-site"$'\n'"rellm" "$OUT"
  run bash "$launcher" --list-deploy-targets
  check_contains "--list-deploy-targets lists targets" "$OUT" "view_server_logs"

  # --- bash completion ---
  complete_bash deploy view_server_logs -n ""
  check_eq "-n <TAB> completes namespaces" "default"$'\n'"my-site"$'\n'"my-other-site"$'\n'"rellm" "$OUT"
  complete_bash deploy view_server_logs --namespace my-
  check_eq "--namespace my-<TAB> completes matching namespaces" "my-site"$'\n'"my-other-site" "$OUT"
  complete_bash deploy create_ing
  check_eq "deploy cre<TAB> completes targets" "create_ingress" "$OUT"
  complete_bash deploy view_server_logs --
  check_eq "deploy -- <TAB> completes flags" "--namespace"$'\n'"--domain"$'\n'"--confirm"$'\n'"--team-id"$'\n'"--brand"$'\n'"--apns-key"$'\n'"--apns-key-id"$'\n'"--apns-sandbox-key"$'\n'"--apns-sandbox-key-id"$'\n'"--apns-sandbox-team-id"$'\n'"--apns-production-key"$'\n'"--apns-production-key-id"$'\n'"--apns-production-team-id"$'\n'"--fcm-key"$'\n'"--create-fcm-key"$'\n'"--connect-key"$'\n'"--connect-key-id"$'\n'"--connect-issuer-id"$'\n'"--tail"$'\n'"--lines" "$OUT"
  stub_releases
  complete_bash deploy set_backend_version 0.5.
  check_eq "set_backend_version <TAB> completes versions, newest first" "0.5.554-20261222-ccc"$'\n'"0.5.554-20261221-bbb"$'\n'"0.5.553-20261201-aaa" "$OUT"
  complete_bash deploy set_backend_version 0.5.554-20261222-ccc -n my-
  check_eq "namespaces still complete after a version" "my-site"$'\n'"my-other-site" "$OUT"
  complete_bash deploy set_backend_version 0.5.554-20261222-ccc monitor_backend_roll
  check_eq "targets complete again after a version" "monitor_backend_rollout" "$OUT"
  run bash "$launcher" deploy set_backend_version v0.5.554-20261222-ccc -n my-ns --dry-run
  check_contains "a bare version becomes VERSION=" "$OUT" 'set_backend_version.sh "my-ns" "0.5.554-20261222-ccc"'
  complete_bash help ""
  check_eq "help <TAB> completes topics" "deploys" "$OUT"
  complete_bash dep
  check_eq "rellm dep<TAB> completes commands" "deploy" "$OUT"

  # --- zsh completion script at least parses ---
  if command -v zsh > /dev/null 2>&1; then
    bash "$launcher" completion zsh > "$SANDBOX/_rellm"
    if zsh -n "$SANDBOX/_rellm" 2>/dev/null; then pass "zsh completion script parses"; else fail "zsh completion script has a syntax error" "$(zsh -n "$SANDBOX/_rellm" 2>&1)"; fi
  fi
done

# --- ~/.rellm: the config file becomes ~/.rellm/env ---
begin "launchers: ~/.rellm migration"
migration_block() { sed -n '/^# >>> rellm home migration/,/^# <<< rellm home migration/p' "$1"; }
block="$(migration_block "$REPO_ROOT/docs/rellm_linux.sh")"
check_contains "the Linux launcher has the migration" "$block" "rellm_migrate_home()"
check_eq "... as does the Homebrew one" "$block" "$(migration_block "$REPO_ROOT/docs/rellm_homebrew.sh")"
check_eq "... and native_app_links.sh" "$block" "$(migration_block "$DEPLOYS_SRC/native_app_links.sh")"
check_eq "... and native_push_keys.sh" "$block" "$(migration_block "$DEPLOYS_SRC/native_push_keys.sh")"
check_eq "... and app_store_connect_key.sh" "$block" "$(migration_block "$DEPLOYS_SRC/app_store_connect_key.sh")"
saved_home="$HOME"
for launcher in "$LAUNCHER_LINUX" "$LAUNCHER_HOMEBREW"; do
  export HOME="$SANDBOX/migrate"; rm -rf "$HOME"; mkdir -p "$HOME"
  run bash "$launcher" environment
  check_contains "a new install gets ~/.rellm/env" "$(cat "$HOME/.rellm/env")" "DATABASE_URL="
  rm -rf "$HOME/.rellm"; echo "DATABASE_URL=postgres://mine" > "$HOME/.rellm"
  run bash "$launcher" environment
  check_status "runs with a ~/.rellm file" 0 "$STATUS"
  check_eq "... which moves to ~/.rellm/env" "DATABASE_URL=postgres://mine" "$(cat "$HOME/.rellm/env")"
  check_contains "... and is what's loaded" "$OUT" "postgres://mine"
  # Loose permissions on an existing directory and file are tightened.
  chmod 755 "$HOME/.rellm"; chmod 644 "$HOME/.rellm/env"
  run bash "$launcher" environment
  check_eq "an existing ~/.rellm is made private" "drwx------ -rw-------" \
    "$(ls -ld "$HOME/.rellm" | cut -c1-10) $(ls -l "$HOME/.rellm/env" | cut -c1-10)"
  # The dry run moves nothing, through the launcher too.
  export HOME="$SANDBOX/plan"; rm -rf "$HOME"; mkdir -p "$HOME"; echo "DATABASE_URL=postgres://mine" > "$HOME/.rellm"
  run bash "$launcher" deploy native_app_links_plan --team-id ABCDE12345
  check_status "a plan runs with a ~/.rellm file" 0 "$STATUS"
  check_eq "... and leaves it where it was" "DATABASE_URL=postgres://mine" "$(cat "$HOME/.rellm")"
  run bash "$launcher" deploy native_push_keys_plan
  check_eq "a push key plan leaves it too" "DATABASE_URL=postgres://mine" "$(cat "$HOME/.rellm")"
  run bash "$launcher" deploy app_store_connect_key_plan
  check_eq "... and an App Store Connect key plan" "DATABASE_URL=postgres://mine" "$(cat "$HOME/.rellm")"
  # A dangling link moves too, and the default config is written through it as before.
  export HOME="$SANDBOX/dangling"; rm -rf "$HOME"; mkdir -p "$HOME"; ln -s dotfile "$HOME/.rellm"
  run bash "$launcher" environment
  check_status "runs with a dangling ~/.rellm link" 0 "$STATUS"
  check_contains "... writing the config where it pointed" "$(cat "$HOME/dotfile")" "DATABASE_URL="
  export HOME="$SANDBOX/migrate"
  # A move interrupted half way is finished, not replaced by the default config.
  mv "$HOME/.rellm/env" "$HOME/.rellm-env.migrating"
  run bash "$launcher" environment
  check_eq "an interrupted move is finished" "DATABASE_URL=postgres://mine" "$(cat "$HOME/.rellm/env")"
  # A relative link (dotfiles) still resolves afterwards.
  rm -rf "$HOME/.rellm"; echo "DATABASE_URL=postgres://linked" > "$HOME/dotfile"; ln -s dotfile "$HOME/.rellm"
  run bash "$launcher" environment
  check_eq "a linked config stays a link to the same file" "present DATABASE_URL=postgres://linked" \
    "$([[ -L "$HOME/.rellm/env" ]] && echo present) $(cat "$HOME/.rellm/env")"
done
export HOME="$saved_home"

# --- Outside a release package (no server binary to ask), help points at the main branch ---
begin "rellm help without a release"
rm -f "$SANDBOX"/linux_pkg/rellm-server-* "$SANDBOX/etc/rellm/rellm-server"
for launcher in "$LAUNCHER_LINUX" "$LAUNCHER_HOMEBREW"; do
  run bash "$launcher" help
  check_contains "help falls back to the main branch's README" "$OUT" "https://github.com/JonLatane/rellm/blob/main/deploys/README.md"
  check_contains "help says it isn't a release package" "$OUT" "as of the main branch (this isn't a release package)."
done

# --- _rellm_deploys_help: the pager ---
begin "rellm help deploys: pager"
stub_noop mypager less
readme="$SANDBOX/deploys/README.md"
pager_run() {
  # pager_run <PAGER value or empty>: runs _rellm_deploys_help as if stdout were a terminal.
  run env PAGER="$1" bash -c '. "$1"; _rellm_stdout_is_tty() { return 0; }; _rellm_deploys_help "$2"' _ "$DEPLOYS_SRC/distributables.sh" "$SANDBOX/deploys"
}
reset_stub_log
pager_run "mypager -x"
check_contains "uses \$PAGER (with its arguments) on a terminal" "$(stub_calls)" "mypager -x $readme"
reset_stub_log
pager_run ""
check_contains "falls back to less without \$PAGER" "$(stub_calls)" "less $readme"
reset_stub_log
pager_run "no-such-pager-xyz"
check_eq "falls back to plain output if \$PAGER doesn't exist" "$(cat "$readme")" "$OUT"
run bash -c '. "$1"; _rellm_deploys_help /nonexistent' _ "$DEPLOYS_SRC/distributables.sh"
check_nonzero "a missing README is an error" "$STATUS"

finish
