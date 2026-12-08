#!/usr/bin/env bash
#
# Regenerates Sources/RellmCore/Protos/*.pb.swift from ../../protos/*.proto (committed, like the Elm bindings).
#
#   scripts/generate-protos.sh
#
# Needs `protoc` at the version in protos/PROTOC_VERSION (the Elm bindings need the same one) and a Swift toolchain
# (the plugin, `protoc-gen-swift`, is built from the exact swift-protobuf version Package.swift pins, so the
# generated code always matches the runtime library it is compiled against).
#
# Only the messages the native app uses -- and what they import -- are generated; add a root below to use more.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
protos="$(cd "$root/../../protos" && pwd)"
out="$root/Sources/RellmCore/Protos"

"$protos/check_protoc_version.sh"

roots=(authentication.proto posts.proto events.proto users.proto server_configuration.proto groups.proto inbox.proto contact_integrations.proto)

# The import closure of the roots (google/protobuf/* ships with protoc's Swift runtime, SwiftProtobuf).
closure=()
queue=("${roots[@]}")
while ((${#queue[@]})); do
  file="${queue[0]}"; queue=("${queue[@]:1}")
  [[ " ${closure[*]:-} " == *" $file "* ]] && continue
  closure+=("$file")
  while read -r dep; do
    [[ -n "$dep" && "$dep" != google/* ]] && queue+=("$dep")
  done < <(sed -n 's/^import "\([^"]*\)";.*/\1/p' "$protos/$file")
done

# Resolve the package so the plugin is built from the pinned checkout.
(cd "$root" && swift package resolve >/dev/null)
checkout="$root/.build/checkouts/swift-protobuf"
[[ -d "$checkout" ]] || { echo "error: swift-protobuf checkout not found at $checkout" >&2; exit 1; }
(cd "$checkout" && swift build -c release --product protoc-gen-swift >/dev/null)
plugin="$checkout/.build/release/protoc-gen-swift"

rm -f "$out"/*.pb.swift
mkdir -p "$out"
protoc -I"$protos" --plugin=protoc-gen-swift="$plugin" \
  --swift_out="$out" --swift_opt=Visibility=Internal,FileNaming=PathToUnderscores \
  "${closure[@]/#/$protos/}"
echo "generated ${#closure[@]} files into ${out#"$root"/}"
