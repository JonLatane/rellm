#!/usr/bin/env python3
"""Uploads an Android App Bundle to a Google Play track through the Play Developer API (edits).

    play_upload.py --package org.rellm.app --bundle app-release.aab --track internal [--status completed|draft] [--mapping mapping.txt]
                   [--notes release-notes.txt]

`--notes` is the release's "What's new" (en-US; Play shows at most 500 characters, so a longer file is cut at a line). A `completed`
release that Play refuses because the app's setup in Play Console is unfinished (it accepts only drafts then) is uploaded again as a `draft`.
A temporary failure (HTTP 429/5xx, or a dropped or timed-out connection) is waited out and tried again, as a whole new edit.

The service-account JSON key comes from the PLAY_SERVICE_ACCOUNT_JSON environment variable (never a file argument, so it never lands
in a process listing). Standard library only (plus the `openssl` command-line tool the runner already has, which signs the OAuth
assertion), so nothing is downloaded while the key is in the environment. Prints only package, version code and track -- no secrets.
"""
import argparse
import base64
import http.client
import json
import os
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request

API = "https://androidpublisher.googleapis.com/androidpublisher/v3/applications"
UPLOAD = "https://androidpublisher.googleapis.com/upload/androidpublisher/v3/applications"
# The key is only ever sent here, whatever `token_uri` the key file claims.
TOKEN_URL = "https://oauth2.googleapis.com/token"
SCOPE = "https://www.googleapis.com/auth/androidpublisher"
TRACKS = ("internal", "alpha", "beta")
NOTES_LANGUAGE = "en-US"
NOTES_LIMIT = 500  # Play's limit on one language's release notes
TRANSIENT_STATUSES = (429, 500, 502, 503, 504)
RETRY_DELAYS = (30, 60, 120, 240)  # seconds before each further try; well inside the job's timeout


def fail(message: str) -> None:
    print(f"::error::{message}")
    sys.exit(1)


def b64url(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


def signed_assertion(info: dict, now: int) -> str:
    """The service account's JWT bearer assertion (RS256), signed with the openssl command line tool."""
    email, key = info.get("client_email"), info.get("private_key")
    if not email or not key:
        fail("PLAY_SERVICE_ACCOUNT_JSON has no client_email/private_key (paste the whole key file)")
    header = b64url(json.dumps({"alg": "RS256", "typ": "JWT"}).encode())
    claims = b64url(json.dumps({"iss": email, "scope": SCOPE, "aud": TOKEN_URL, "iat": now, "exp": now + 3000}).encode())
    signing_input = f"{header}.{claims}".encode()
    # The private key goes to a 0600 file for the one openssl call and is removed straight after.
    fd, path = tempfile.mkstemp(prefix="play-key-")
    try:
        os.chmod(path, 0o600)
        with os.fdopen(fd, "w") as f:
            f.write(key)
        result = subprocess.run(["openssl", "dgst", "-sha256", "-sign", path], input=signing_input, capture_output=True)
    finally:
        try:
            os.remove(path)
        except OSError:
            pass
    if result.returncode != 0 or not result.stdout:
        fail("Signing the service-account assertion failed (is private_key a valid RSA key?)")
    return f"{header}.{claims}.{b64url(result.stdout)}"


class PlayError(Exception):
    """A Play API call that failed, with what was being done and Google's own message (no secrets)."""

    def __init__(self, what: str, detail: str, code: int | None = None):
        super().__init__(f"{what} failed (HTTP {code}): {detail}" if code else f"{what} failed: {detail}")
        self.detail = detail
        # No status means the connection failed or timed out.
        self.transient = code is None or code in TRANSIENT_STATUSES
        # Set when committing this version code failed: Play may have applied the commit all the same.
        self.committing = None


def with_retries(action):
    """Runs `action`, waiting and running it again while it fails with a temporary error."""
    for delay in RETRY_DELAYS:
        try:
            return action()
        except PlayError as error:
            if not error.transient:
                raise
            print(f"::warning::{error}. Trying again in {delay} seconds.", flush=True)
            time.sleep(delay)
    return action()


def release_notes(path: str | None) -> list:
    """The `releaseNotes` of a release: the file's text, cut to Play's limit at a line (or word) boundary."""
    if not path:
        return []
    with open(path, encoding="utf-8") as f:
        text = f.read().strip()
    if len(text) > NOTES_LIMIT:
        text = text[:NOTES_LIMIT]
        cut = max(text.rfind("\n"), text.rfind(" "))
        text = text[:cut if cut > 0 else NOTES_LIMIT].rstrip()
    return [{"language": NOTES_LANGUAGE, "text": text}] if text else []


def call(method: str, url: str, what: str, headers: dict, body: bytes | None = None, timeout: int = 120) -> dict:
    request = urllib.request.Request(url, data=body, method=method, headers=headers)
    try:
        with urllib.request.urlopen(request, timeout=timeout) as response:
            text = response.read()
    except urllib.error.HTTPError as error:
        # Google's error body names the problem ("Package not found", "APK specifies a version code that has already been used") and holds no secrets.
        try:
            detail = json.loads(error.read()).get("error", {})
            detail = detail.get("message", "") if isinstance(detail, dict) else str(detail)
        except (ValueError, OSError, http.client.HTTPException):  # the connection can drop while the body is read too
            detail = ""
        raise PlayError(what, detail, error.code)
    except (OSError, http.client.HTTPException) as error:  # URLError and TimeoutError are OSErrors
        raise PlayError(what, str(getattr(error, "reason", error)))
    return json.loads(text) if text else {}


def access_token(info: dict) -> str:
    form = urllib.parse.urlencode({"grant_type": "urn:ietf:params:oauth:grant-type:jwt-bearer", "assertion": signed_assertion(info, int(time.time()))}).encode()
    token = call("POST", TOKEN_URL, "Getting an access token", {"Content-Type": "application/x-www-form-urlencoded"}, form, 60).get("access_token")
    if not token:
        fail("Getting an access token returned no token")
    return token


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--package", required=True)
    parser.add_argument("--bundle", required=True)
    parser.add_argument("--track", default="internal", choices=TRACKS)
    parser.add_argument("--status", default="completed", choices=["completed", "draft"])
    parser.add_argument("--mapping")
    parser.add_argument("--notes", help="a text file with the release's \"What's new\"")
    args = parser.parse_args()

    if args.notes and not os.path.isfile(args.notes):
        fail(f"--notes {args.notes} is not a file: the release would go out without its notes")
    raw = os.environ.get("PLAY_SERVICE_ACCOUNT_JSON", "")
    if not raw:
        fail("PLAY_SERVICE_ACCOUNT_JSON is empty")
    try:
        info = json.loads(raw)
    except ValueError:
        fail("PLAY_SERVICE_ACCOUNT_JSON is not JSON (paste the whole key file)")
    if not isinstance(info, dict):
        fail("PLAY_SERVICE_ACCOUNT_JSON is not a key file")
    try:
        headers = {"Authorization": f"Bearer {with_retries(lambda: access_token(info))}"}
        notes = release_notes(args.notes)
        try:
            code = publish_with_retries(args, headers, args.status, notes)
        except PlayError as error:
            # Play accepts only drafts for an app whose setup in Play Console is unfinished: send this one as a draft rather than lose it.
            if args.status != "completed" or "draft" not in error.detail.lower():
                raise
            print(f"::notice title=Uploaded as a draft::Play refused a completed release ({error.detail}); finish the app's setup in Play Console, "
                  "then roll the draft out from there.")
            args.status = "draft"
            code = publish_with_retries(args, headers, "draft", notes)
    except PlayError as error:
        fail(str(error))
    print(f"Uploaded {args.package} version code {code} to the {args.track} track ({args.status}).")


def publish_with_retries(args: argparse.Namespace, headers: dict, status: str, notes: list) -> int:
    """`publish`, tried again after a temporary failure. After a failed commit, looks first whether it went through after all: uploading
    that version code again would be refused."""
    committing = None

    def attempt() -> int:
        nonlocal committing
        if committing is not None and on_track(args, headers, committing):
            return committing
        try:
            return publish(args, headers, status, notes)
        except PlayError as error:
            committing = error.committing or committing
            raise

    return with_retries(attempt)


def on_track(args: argparse.Namespace, headers: dict, code: int) -> bool:
    """Whether the version code is on the track already (read through a fresh edit, which is never committed)."""
    base = f"{API}/{urllib.parse.quote(args.package, safe='')}"
    edit = call("POST", f"{base}/edits", "Opening a Play edit", {**headers, "Content-Type": "application/json"}, b"{}")["id"]
    track = call("GET", f"{base}/edits/{edit}/tracks/{args.track}", f"Reading the {args.track} track", headers, timeout=60)
    return any(str(code) in release.get("versionCodes", []) for release in track.get("releases", []))


def publish(args: argparse.Namespace, headers: dict, status: str, notes: list) -> int:
    """One whole edit: upload the bundle (and mapping file), put it on the track with `status`, commit. Returns the version code."""
    base = f"{API}/{urllib.parse.quote(args.package, safe='')}"
    upload = f"{UPLOAD}/{urllib.parse.quote(args.package, safe='')}"
    json_headers = {**headers, "Content-Type": "application/json"}
    binary_headers = {**headers, "Content-Type": "application/octet-stream"}

    edit = call("POST", f"{base}/edits", "Opening a Play edit", json_headers, b"{}")["id"]
    with open(args.bundle, "rb") as f:
        bundle = call("POST", f"{upload}/edits/{edit}/bundles?uploadType=media", "Uploading the bundle", binary_headers, f.read(), 900)
    code = bundle["versionCode"]
    if args.mapping and os.path.exists(args.mapping):
        with open(args.mapping, "rb") as f:
            call("POST", f"{upload}/edits/{edit}/apks/{code}/deobfuscationFiles/proguard?uploadType=media", "Uploading the mapping file", binary_headers, f.read(), 300)
    release = {"versionCodes": [str(code)], "status": status}
    if notes:
        release["releaseNotes"] = notes
    call("PUT", f"{base}/edits/{edit}/tracks/{args.track}", f"Assigning the bundle to the {args.track} track", json_headers,
         json.dumps({"track": args.track, "releases": [release]}).encode(), 60)
    try:
        call("POST", f"{base}/edits/{edit}:commit", "Committing the edit", headers, b"", 120)
    except PlayError as error:
        if error.transient:
            error.committing = code
        raise
    return code


if __name__ == "__main__":
    main()
