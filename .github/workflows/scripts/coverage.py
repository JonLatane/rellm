#!/usr/bin/env python3
"""Test coverage, counted the same way for every language, and the README's badges for it.

    coverage.py summarize <language> --out <summary.json> <report>...   a test run's own report -> our summary of it
    coverage.py publish --remote <git URL> <summary.json>...            summaries -> the `coverage-reports` branch

Each workflow measures what its own tests cover (Elm and Rust in server_ci_cd.yml, Swift in ios.yml, Kotlin in android.yml) and, on
main, publishes only that: a language whose workflow didn't run keeps the number of its last run. See "Test coverage" in
.github/workflows/README.md.

What is counted, for every language: lines of our own code (LANGUAGES says where it is; generated code and tests are left out) that can
run, and how many of them ran. The tools disagree about braces, blank lines and comments, so a line only counts if it has a letter or a
digit outside of a comment. Code that no report knows (`uncompiled`) counts as never run.

Standard library only; tested by test_coverage.py.
"""

import argparse
import datetime
import json
import os
import re
import subprocess
import sys
import tempfile
import time
import xml.etree.ElementTree as ElementTree
from pathlib import Path

REPOSITORY = Path(__file__).resolve().parents[3]
BRANCH = "coverage-reports"

# In the order they are listed. `sources`: the directories whose code counts, each a row of its own in the report. `exclude`: what in
# them doesn't. `uncompiled`: the `sources` of which the reports may lack whole files, with the extension of their files.
# `badges`: a badge (file name, label) for each of the `sources`, in place of one for the language.
LANGUAGES = {
    "elm": {
        "name": "Elm",
        "sources": ["frontends/elm-spa/src"],
        "exclude": ["frontends/elm-spa/src/Proto"],
    },
    "rust": {
        "name": "Rust",
        "sources": ["backend/src"],
        "exclude": ["backend/src/protos", "backend/src/internal_protos", "backend/src/tests"],
    },
    "swift": {
        "name": "iOS/Swift",
        "sources": ["frontends/ios/Sources/RellmCore", "frontends/ios/Sources/RellmApp"],
        "exclude": ["frontends/ios/Sources/RellmCore/Protos"],
        "badges": {
            "frontends/ios/Sources/RellmCore": ("swift-core", "iOS core"),
            "frontends/ios/Sources/RellmApp": ("swift-ui", "iOS UI"),
        },
        # SwiftUI: built by Xcode only. Counted from its source where no report has it (a file the UI tests' build leaves out).
        "uncompiled": {"frontends/ios/Sources/RellmApp": ".swift"},
    },
    "kotlin": {
        "name": "Android/Kotlin",
        "sources": ["frontends/android/core/src/main/kotlin/org/rellm/core", "frontends/android/app/src/main/java/org/rellm/app"],
        "exclude": [],
        "badges": {
            "frontends/android/core/src/main/kotlin/org/rellm/core": ("kotlin-core", "Android core"),
            "frontends/android/app/src/main/java/org/rellm/app": ("kotlin-ui", "Android UI"),
        },
        # Where the packages start, since a JaCoCo report names files by package.
        "package_roots": ["frontends/android/core/src/main/kotlin", "frontends/android/app/src/main/java"],
    },
}


def is_in(path, directory):
    return path.startswith(directory + "/")


def source_of(language, path):
    """The entry of `sources` that a repository path counts towards, or None if it doesn't count."""
    config = LANGUAGES[language]
    if any(is_in(path, excluded) for excluded in config["exclude"]):
        return None
    return next((source for source in config["sources"] if is_in(path, source)), None)


def code_lines(text, is_elm=False):
    """The numbers of the lines that have code: a letter or digit that isn't in a comment (one that starts its line)."""
    line_comment, block_start, block_end = ("--", "{-", "-}") if is_elm else ("//", "/*", "*/")
    lines, in_block = set(), False
    for number, line in enumerate(text.splitlines(), 1):
        line = line.strip()
        if in_block or line.startswith(block_start):
            # What follows a comment's end on the same line is as good as never code.
            in_block = block_end not in line
        elif not line.startswith(line_comment) and re.search(r"\w", line):
            lines.add(number)
    return lines


def read_lcov(text, root):
    """{repository path: {line: whether it ran}} of an LCOV report (LLVM's, or our Elm runner's)."""
    files, lines = {}, None
    for entry in text.splitlines():
        if entry.startswith("SF:"):
            path = os.path.relpath(os.path.join(root, entry[3:]), root)
            lines = files.setdefault(path, {})
        elif entry.startswith("DA:"):
            number, count = entry[3:].split(",")[:2]
            lines[int(number)] = lines.get(int(number), False) or int(count) > 0
    return files


def read_jacoco(text, root, package_roots):
    """The same of a JaCoCo XML report (Kover's), which names a file only by its package. Files that aren't
    under `package_roots` are generated ones."""
    files = {}
    for package in ElementTree.fromstring(text).iter("package"):
        for source_file in package.iter("sourcefile"):
            name = f"{package.get('name')}/{source_file.get('name')}"
            package_root = next((directory for directory in package_roots if Path(root, directory, name).is_file()), None)
            if package_root is None:
                continue
            lines = files.setdefault(f"{package_root}/{name}", {})
            for line in source_file.iter("line"):
                number = int(line.get("nr"))
                lines[number] = lines.get(number, False) or int(line.get("ci")) > 0
    return files


def summarize(language, reports, root=REPOSITORY):
    config = LANGUAGES[language]
    files = {}
    for report in reports:
        text = Path(report).read_text()
        read = read_jacoco(text, root, config["package_roots"]) if report.endswith(".xml") else read_lcov(text, root)
        for path, lines in read.items():
            merged = files.setdefault(path, {})
            for number, ran in lines.items():
                merged[number] = merged.get(number, False) or ran

    for directory, extension in config.get("uncompiled", {}).items():
        for path in Path(root, directory).rglob("*" + extension):
            text = path.read_text()
            statements = [number for number in code_lines(text) if not text.splitlines()[number - 1].startswith("import ")]
            files.setdefault(path.relative_to(root).as_posix(), {number: False for number in statements})

    sources = {source: {"covered": 0, "total": 0, "directories": {}} for source in config["sources"]}
    for path, lines in files.items():
        source = source_of(language, path)
        if source is None:
            continue
        code = code_lines(Path(root, path).read_text(), is_elm=path.endswith(".elm"))
        ran = [did_run for number, did_run in lines.items() if number in code]
        # Files directly in the source directory are listed together as ".".
        inside = Path(path).relative_to(source).parts
        directory = sources[source]["directories"].setdefault(inside[0] if len(inside) > 1 else ".", {"covered": 0, "total": 0})
        for count in (sources[source], directory):
            count["covered"] += sum(ran)
            count["total"] += len(ran)

    for source, count in sources.items():
        # A report that has nothing of a directory is a broken measurement (a moved directory, a wrong path), not 0%.
        if count["total"] == 0:
            raise SystemExit(f"coverage.py: the reports have no lines of {source}")
    return {
        "language": language,
        "covered": sum(count["covered"] for count in sources.values()),
        "total": sum(count["total"] for count in sources.values()),
        "sources": sources,
        "commit": os.environ.get("GITHUB_SHA", ""),
        "run_number": int(os.environ.get("GITHUB_RUN_NUMBER", "0")),
        "date": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%d"),
    }


def percent(count):
    # Cut, not rounded: 99.96% isn't 100%.
    return f"{int(1000 * count['covered'] / count['total']) / 10}%"


def badge(label, count):
    share = count["covered"] / count["total"]
    colors = [(0.9, "brightgreen"), (0.75, "green"), (0.6, "yellowgreen"), (0.4, "yellow"), (0.2, "orange"), (0, "red")]
    color = next(color for least, color in colors if share >= least)
    return {"schemaVersion": 1, "label": label, "message": percent(count), "color": color}


def badges_of(summary):
    """{file name: badge} of a language."""
    language = LANGUAGES[summary["language"]]
    if "badges" not in language:
        return {summary["language"]: badge(language["name"], summary)}
    return {name: badge(label, summary["sources"][source]) for source, (name, label) in language["badges"].items()}


def table_row(name, count):
    return f"| {name} | {percent(count) if count['total'] else '-'} | {count['covered']:,} | {count['total']:,} |"


def details(summary):
    rows = ["| | Coverage | Lines run | Lines |", "|---|---:|---:|---:|"]
    for source, count in summary["sources"].items():
        rows.append(table_row(f"**`{source}`**", count))
        rows += [table_row(f"`{name}`", part) for name, part in sorted(count["directories"].items())]
    return "\n".join(rows)


def report_page(summaries, overall):
    server = os.environ.get("GITHUB_SERVER_URL", "https://github.com")
    repository = os.environ.get("GITHUB_REPOSITORY", "JonLatane/rellm")
    page = [
        "# Test coverage",
        "Written by CI on every merge to `main` (`.github/workflows/scripts/coverage.py`); don't edit it. Each language is measured by its "
        "own workflow, which runs only when something it builds changes, so each says which commit it was last measured at. This "
        "branch's history is the history of these numbers. Generated code isn't counted; the user interfaces are.",
        "| | Coverage | Lines run | Lines | Measured |\n|---|---:|---:|---:|---|",
    ]
    for summary in summaries:
        commit = f"[`{summary['commit'][:7]}`]({server}/{repository}/commit/{summary['commit']})"
        page[-1] += f"\n{table_row(LANGUAGES[summary['language']]['name'], summary)} {summary['date']}, {commit} |"
    page[-1] += f"\n{table_row('**Overall**', overall)} |"
    for summary in summaries:
        page.append(f"## {LANGUAGES[summary['language']]['name']}\n\n{details(summary)}")
    return "\n\n".join(page) + "\n"


def update_branch_files(directory, new_summaries):
    """Writes the new summaries, and everything made from all of them, into a checkout of the branch."""
    for summary in new_summaries:
        path = Path(directory, f"{summary['language']}.json")
        # An older run that finishes late (or is run again) doesn't replace a newer one's numbers.
        if path.exists() and json.loads(path.read_text())["run_number"] > summary["run_number"]:
            print(f"{summary['language']}: a newer run has published already")
            continue
        path.write_text(json.dumps(summary, indent=2) + "\n")
    summaries = [json.loads(path.read_text()) for path in (Path(directory, f"{language}.json") for language in LANGUAGES) if path.exists()]
    overall = {key: sum(summary[key] for summary in summaries) for key in ("covered", "total")}
    badges = {name: content for summary in summaries for name, content in badges_of(summary).items()}
    badges["overall"] = badge("overall", overall)
    Path(directory, "badges").mkdir(exist_ok=True)
    for name, content in badges.items():
        Path(directory, "badges", f"{name}.json").write_text(json.dumps(content) + "\n")
    Path(directory, "README.md").write_text(report_page(summaries, overall))


def publish(remote, summary_paths, attempts=6):
    summaries = [json.loads(Path(path).read_text()) for path in summary_paths]
    for attempt in range(attempts):
        with tempfile.TemporaryDirectory() as directory:

            def git(*arguments, check=True):
                result = subprocess.run(["git", "-C", directory, *arguments], capture_output=True, text=True)
                if check and result.returncode:
                    raise SystemExit(f"coverage.py: git {arguments[0]} failed: {result.stderr}")
                return result

            git("init", "--quiet", "--initial-branch", BRANCH)
            # Told apart from a failure to reach the remote, which must not start the branch over.
            if git("ls-remote", "--heads", remote, BRANCH).stdout.strip():
                git("fetch", "--quiet", remote, BRANCH)
                git("reset", "--quiet", "--hard", "FETCH_HEAD")
            update_branch_files(directory, summaries)
            git("add", "--all")
            if not git("status", "--porcelain").stdout.strip():
                print("Nothing changed")
                return
            names = ", ".join(f"{LANGUAGES[summary['language']]['name']} {percent(summary)}" for summary in summaries)
            git(
                "-c", "user.name=github-actions[bot]", "-c", "user.email=41898282+github-actions[bot]@users.noreply.github.com",
                "commit", "--quiet", "-m", f"{names} at {summaries[0]['commit'][:7]}",
            )  # fmt: skip
            pushed = git("push", "--quiet", remote, f"HEAD:refs/heads/{BRANCH}", check=False)
            if pushed.returncode == 0:
                print(f"Published {names}")
                return
            # Most likely another workflow published in between: start again from what it left.
            print(pushed.stderr, file=sys.stderr)
        time.sleep(attempt * 2)
    raise SystemExit("coverage.py: couldn't push the coverage branch")


def main():
    parser = argparse.ArgumentParser()
    commands = parser.add_subparsers(dest="command", required=True)
    command = commands.add_parser("summarize")
    command.add_argument("language", choices=LANGUAGES)
    command.add_argument("--out", required=True)
    command.add_argument("reports", nargs="+")
    command = commands.add_parser("publish")
    command.add_argument("--remote", required=True)
    command.add_argument("summaries", nargs="+")
    arguments = parser.parse_args()

    if arguments.command == "publish":
        publish(arguments.remote, arguments.summaries)
        return
    summary = summarize(arguments.language, arguments.reports)
    Path(arguments.out).write_text(json.dumps(summary, indent=2) + "\n")
    text = f"### {LANGUAGES[arguments.language]['name']} test coverage: {percent(summary)}\n\n{details(summary)}\n"
    print(text)
    if os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as step_summary:
            step_summary.write(text)


if __name__ == "__main__":
    main()
