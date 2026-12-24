#!/bin/bash
# .github/workflows/scripts/update_dockerhub_descriptions.py: the checks on docs/dockerhub, and publishing it
# against a fake Docker Hub.
. "$(dirname "$0")/lib.sh"
sandbox_init
begin "Docker Hub descriptions"

script="$REPO_ROOT/.github/workflows/scripts/update_dockerhub_descriptions.py"
if [ ! -f "$script" ]; then echo "  (skipping: $script not present)"; finish; exit; fi

run "$script" --check
check_eq "docs/dockerhub can be published as it is" "" "$OUT"
check_status "... and the check says so" 0 "$STATUS"

docs="$SANDBOX/dockerhub"
mkdir -p "$docs"
long="$(printf 'x%.0s' $(seq 101))"
printf '| [`jonlatane/one`](u) | [`one.md`](./one.md) | `%s` |\n| [`jonlatane/two`](u) | [`two.md`](./two.md) | `Two` |\n' "$long" > "$docs/README.md"
echo 'See [this](./other.md) and [that](#here).' > "$docs/one.md"
echo 'Three' > "$docs/three.md"
run env DOCKERHUB_DOCS="$docs" "$script" --check
check_nonzero "bad pages are refused" "$STATUS"
check_contains "... a long short description" "$OUT" "one: short description is 101 characters"
check_contains "... a relative link" "$OUT" "the relative link ./other.md"
check_not_contains "... but not a link within the page" "$OUT" "#here"
check_contains "... a row with no page" "$OUT" "two: no two.md"
check_contains "... a page with no row" "$OUT" "three: no short description"

printf '| [`jonlatane/one`](u) | [`one.md`](./one.md) | `One` |\n| [`jonlatane/two`](u) | [`two.md`](./two.md) | `Two` |\n' > "$docs/README.md"
echo '# One "é"' > "$docs/one.md"
echo '# Two' > "$docs/two.md"
rm "$docs/three.md"
cat > "$SANDBOX/fake_hub.py" <<'PY'
import json, sys
from http.server import BaseHTTPRequestHandler, HTTPServer
port_file, log, refuse = sys.argv[1:4]
class Hub(BaseHTTPRequestHandler):
    def answer(self):
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        status, reply = 200, body
        if self.path == "/v2/auth/token":
            status, reply = (200, {"access_token": "short-lived"}) if body["secret"] == "hub-secret" else (401, {})
        elif self.headers["Authorization"] != "Bearer short-lived" or self.path.endswith(refuse + "/"):
            status = 403
        else:
            with open(log, "a") as f:
                f.write(f"{self.command} {self.path} {json.dumps(body, ensure_ascii=False)}\n")
        self.send_response(status); self.end_headers(); self.wfile.write(json.dumps(reply).encode())
    do_POST = do_PATCH = answer
    def log_message(self, *args): pass
server = HTTPServer(("127.0.0.1", 0), Hub)
with open(port_file, "w") as f: f.write(str(server.server_port))
server.serve_forever()
PY
publish() { # <token> <image to refuse>
  rm -f "$SANDBOX/port" "$SANDBOX/hub.log"; touch "$SANDBOX/hub.log"
  python3 "$SANDBOX/fake_hub.py" "$SANDBOX/port" "$SANDBOX/hub.log" "$2" & local hub=$!
  for _ in $(seq 50); do [ ! -s "$SANDBOX/port" ] || break; sleep 0.1; done
  run env NO_PROXY=127.0.0.1 no_proxy=127.0.0.1 DOCKERHUB_URL="http://127.0.0.1:$(cat "$SANDBOX/port")" DOCKERHUB_DOCS="$docs" \
    DOCKERHUB_USERNAME=someone DOCKERHUB_TOKEN="$1" "$script"
  kill "$hub"; wait "$hub" 2>/dev/null
}

publish hub-secret none
check_status "publishing" 0 "$STATUS"
check_contains "sends both texts" "$(cat "$SANDBOX/hub.log")" 'PATCH /v2/repositories/someone/one/ {"description": "One", "full_description": "# One \"é\"\n"}'
check_contains "... for every image" "$(cat "$SANDBOX/hub.log")" "/v2/repositories/someone/two/"

publish hub-secret one
check_nonzero "a refused image fails the job" "$STATUS"
check_contains "... and says what the token needs" "$OUT" 'one: Docker Hub answered 403 (does DOCKERHUB_TOKEN have the "Read, Write, Delete" scope?)'
check_contains "... but the others are still updated" "$OUT" "Updated two"

publish wrong none
check_nonzero "a wrong token fails" "$STATUS"
check_contains "... saying so" "$OUT" "Couldn't sign in to Docker Hub: 401"
check_not_contains "... without printing it" "$OUT" "wrong"

finish
