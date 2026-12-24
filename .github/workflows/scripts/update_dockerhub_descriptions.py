#!/usr/bin/env python3
"""Publishes docs/dockerhub to the images' Docker Hub pages: each `<image>.md` as the overview, and the short
descriptions from the table in its README.md.

    update_dockerhub_descriptions.py --check   # only checks the files (deploys/tests/dockerhub_tests.sh runs this)
    update_dockerhub_descriptions.py           # publishes; needs DOCKERHUB_USERNAME and DOCKERHUB_TOKEN

The token needs the "Read, Write, Delete" scope: Docker Hub refuses description changes from a "Read & Write" one.
"""
import json
import os
import re
import sys
import urllib.error
import urllib.request
from pathlib import Path

HUB = os.environ.get("DOCKERHUB_URL", "https://hub.docker.com")  # specs use a fake one
DOCS = Path(os.environ.get("DOCKERHUB_DOCS", Path(__file__).resolve().parents[3] / "docs/dockerhub"))
SHORT_LIMIT, FULL_LIMIT = 100, 25_000


def pages():
    """{image: (short description, overview)}; exits with every problem if Docker Hub would refuse or garble any."""
    table = (DOCS / "README.md").read_text()
    shorts = dict(re.findall(r"^\| \[`jonlatane/([\w-]+)`\].*\| `([^`]+)` \|$", table, re.M))
    files = {path.stem: path.read_text() for path in DOCS.glob("*.md") if path.name != "README.md"}
    problems = [f"{image}: no short description in README.md" for image in files.keys() - shorts.keys()]
    problems += [f"{image}: no {image}.md" for image in shorts.keys() - files.keys()]
    if not shorts:
        problems.append("README.md: no table of images")
    for image, short in shorts.items():
        if len(short) > SHORT_LIMIT:
            problems.append(f"{image}: short description is {len(short)} characters, over {SHORT_LIMIT}")
    for image, full in files.items():
        if len(full.encode()) > FULL_LIMIT:
            problems.append(f"{image}.md: {len(full.encode())} bytes, over {FULL_LIMIT}")
        for link in re.findall(r"\]\((?!https?://|#|mailto:)([^)]*)\)", full):
            problems.append(f"{image}.md: Docker Hub can't follow the relative link {link}")
    if problems:
        sys.exit("\n".join(sorted(problems)))
    return {image: (shorts[image], files[image]) for image in sorted(shorts)}


def call(method, path, body, token=None):
    headers = {"Content-Type": "application/json", "User-Agent": "rellm-ci"}
    if token:
        headers["Authorization"] = f"Bearer {token}"
    request = urllib.request.Request(HUB + path, json.dumps(body).encode(), headers, method=method)
    with urllib.request.urlopen(request, timeout=30) as response:
        return json.load(response)


def main():
    to_publish = pages()
    if sys.argv[1:] == ["--check"]:
        return
    user = os.environ["DOCKERHUB_USERNAME"]
    try:
        token = call("POST", "/v2/auth/token", {"identifier": user, "secret": os.environ["DOCKERHUB_TOKEN"]})["access_token"]
    except urllib.error.URLError as e:
        sys.exit(f"Couldn't sign in to Docker Hub: {getattr(e, 'code', '') or e.reason}")
    failed = False
    for image, (short, full) in to_publish.items():
        try:
            saved = call("PATCH", f"/v2/repositories/{user}/{image}/", {"description": short, "full_description": full}, token)
            # Docker Hub may trim the ends of the text.
            if (saved.get("description") or "").strip() != short or (saved.get("full_description") or "").strip() != full.strip():
                raise ValueError("Docker Hub didn't keep the new text")
            print(f"Updated {image}")
        except urllib.error.HTTPError as e:
            hint = ' (does DOCKERHUB_TOKEN have the "Read, Write, Delete" scope?)' if e.code in (401, 403) else ""
            print(f"::error::{image}: Docker Hub answered {e.code}{hint}")
            failed = True
        except (urllib.error.URLError, ValueError) as e:
            print(f"::error::{image}: {e}")
            failed = True
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
