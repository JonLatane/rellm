#!/usr/bin/env bash
# Keeps src/schema.rs and diesel/schema.patch honest. Needs `diesel_cli` ~2.4 (it must match the `diesel` crate: other
# versions print different code, e.g. 2.3 no generated enum types) and a database with every migration applied (the test DB after a
# `cargo test` run, or `diesel migration run`).
#
#   diesel/schema.sh check          print the schema with the patch applied and require it to equal src/schema.rs
#   diesel/schema.sh update-patch   after a migration made `check` fail ("error applying hunk"): edit src/schema.rs the way you
#                                   want it (usually just add the new tables/columns), then rewrite the patch from the raw
#                                   output to src/schema.rs; `check` runs afterwards
#
# DATABASE_URL defaults to TEST_DATABASE_URL from backend/.env.
set -euo pipefail
cd "$(dirname "$0")/.."
if [ -z "${DATABASE_URL:-}" ]; then
  set -a; [ -f .env ] && . ./.env; set +a
  DATABASE_URL="${TEST_DATABASE_URL:?set DATABASE_URL (a migrated database)}"
fi
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT

check() {
  if ! diesel print-schema --database-url "$DATABASE_URL" > "$tmp/patched.rs" 2> "$tmp/err.txt"; then
    cat "$tmp/err.txt" >&2; return 1
  fi
  if grep -q "Failed to apply patch" "$tmp/err.txt"; then
    echo "diesel/schema.patch no longer applies (a migration changed what it touches): run 'diesel/schema.sh update-patch'." >&2
    grep "Failed to apply patch" "$tmp/err.txt" >&2; return 1
  fi
  if ! diff -u src/schema.rs "$tmp/patched.rs"; then
    echo "src/schema.rs differs from the patched output above: run 'diesel/schema.sh update-patch' (or fix src/schema.rs)." >&2
    return 1
  fi
  echo "schema OK: diesel print-schema (with diesel/schema.patch) reproduces src/schema.rs"
}

update_patch() {
  grep -v '^patch_file' diesel.toml > "$tmp/diesel.toml"
  diesel print-schema --config-file "$tmp/diesel.toml" --database-url "$DATABASE_URL" > "$tmp/a_schema.rs" 2> /dev/null
  cp src/schema.rs "$tmp/b_schema.rs"
  # `diff` exits 1 when the files differ, which is the point.
  diff -u --label a/schema.rs --label b/schema.rs "$tmp/a_schema.rs" "$tmp/b_schema.rs" > diesel/schema.patch || true
  echo "rewrote diesel/schema.patch ($(wc -l < diesel/schema.patch) lines)"
  check
}

case "${1:-check}" in
  check) check ;;
  update-patch) update_patch ;;
  *) echo "usage: $0 [check|update-patch]" >&2; exit 2 ;;
esac
