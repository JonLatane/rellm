#!/usr/bin/env python3
"""Uploads an Android App Bundle to a Google Play track through the Play Developer API (edits).

    play_upload.py --package org.rellm.app --bundle app-release.aab --track internal [--status completed|draft] [--mapping mapping.txt]

The service-account JSON key comes from the PLAY_SERVICE_ACCOUNT_JSON environment variable (never a file argument, so it never
lands in a process listing). Needs `pip install google-auth requests`. Prints only package, version code and track -- no secrets.
"""
import argparse
import json
import os
import sys

import requests
from google.auth.transport.requests import Request
from google.oauth2 import service_account

API = "https://androidpublisher.googleapis.com/androidpublisher/v3/applications"
UPLOAD = "https://androidpublisher.googleapis.com/upload/androidpublisher/v3/applications"


def fail(message: str) -> None:
    print(f"::error::{message}")
    sys.exit(1)


def check(response: requests.Response, what: str) -> dict:
    if not response.ok:
        # Google's error body names the problem ("Package not found", "APK specifies a version code that has already been used") and holds no secrets.
        try:
            detail = response.json().get("error", {}).get("message", "")
        except ValueError:
            detail = ""
        fail(f"{what} failed (HTTP {response.status_code}): {detail}")
    return response.json() if response.content else {}


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--package", required=True)
    parser.add_argument("--bundle", required=True)
    parser.add_argument("--track", default="internal")
    parser.add_argument("--status", default="completed", choices=["completed", "draft"])
    parser.add_argument("--mapping")
    args = parser.parse_args()

    raw = os.environ.get("PLAY_SERVICE_ACCOUNT_JSON", "")
    if not raw:
        fail("PLAY_SERVICE_ACCOUNT_JSON is empty")
    try:
        info = json.loads(raw)
    except ValueError:
        fail("PLAY_SERVICE_ACCOUNT_JSON is not JSON (paste the whole key file)")
    credentials = service_account.Credentials.from_service_account_info(info, scopes=["https://www.googleapis.com/auth/androidpublisher"])
    credentials.refresh(Request())
    headers = {"Authorization": f"Bearer {credentials.token}"}
    base = f"{API}/{args.package}"

    edit = check(requests.post(f"{base}/edits", headers=headers, json={}, timeout=60), "Opening a Play edit")["id"]
    with open(args.bundle, "rb") as f:
        bundle = check(requests.post(
            f"{UPLOAD}/{args.package}/edits/{edit}/bundles?uploadType=media",
            headers={**headers, "Content-Type": "application/octet-stream"}, data=f, timeout=900), "Uploading the bundle")
    code = bundle["versionCode"]
    if args.mapping and os.path.exists(args.mapping):
        with open(args.mapping, "rb") as f:
            check(requests.post(
                f"{UPLOAD}/{args.package}/edits/{edit}/apks/{code}/deobfuscationFiles/proguard?uploadType=media",
                headers={**headers, "Content-Type": "application/octet-stream"}, data=f, timeout=300), "Uploading the mapping file")
    release = {"versionCodes": [str(code)], "status": args.status}
    check(requests.put(f"{base}/edits/{edit}/tracks/{args.track}", headers=headers,
                       json={"track": args.track, "releases": [release]}, timeout=60), f"Assigning the bundle to the {args.track} track")
    check(requests.post(f"{base}/edits/{edit}:commit", headers=headers, timeout=120), "Committing the edit")
    print(f"Uploaded {args.package} version code {code} to the {args.track} track ({args.status}).")


if __name__ == "__main__":
    main()
