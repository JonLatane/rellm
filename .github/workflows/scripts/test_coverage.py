"""Tests of coverage.py: python3 -m unittest discover -s .github/workflows/scripts -p 'test_*.py'"""

import json
import subprocess
import tempfile
import unittest
from pathlib import Path

import coverage


class CoverageTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)

    def write(self, path, text):
        file = self.root / path
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_text(text)
        return str(file)

    def counts(self, summary):
        return summary["covered"], summary["total"]

    def test_only_lines_with_code_are_counted(self):
        text = "fn a() {\n\n    // note\n    /* one\n       two */\n    b(); // after\n}\n"
        self.assertEqual(coverage.code_lines(text), {1, 6})
        self.assertEqual(coverage.code_lines("{-| doc\n-}\n-- note\na =\n    1\n", is_elm=True), {4, 5})

    def test_lcov_leaves_out_tests_generated_code_and_other_code(self):
        source = "fn a() {\n    b();\n}\n"
        report = ""
        for path in ["backend/src/a.rs", "backend/src/tests/a.rs", "backend/src/protos/a.rs", "elsewhere/a.rs"]:
            report += f"SF:{self.write(path, source)}\nDA:1,4\nDA:2,0\nDA:3,4\nend_of_record\n"
        summary = coverage.summarize("rust", [self.write("report.lcov", report)], self.root)
        self.assertEqual(self.counts(summary), (1, 2))

    def test_a_line_that_ran_in_any_report_ran(self):
        path = self.write("backend/src/logic/a.rs", "a();\nb();\n")
        first = self.write("1.lcov", f"SF:{path}\nDA:1,1\nDA:2,0\nend_of_record\n")
        second = self.write("2.lcov", f"SF:{path}\nDA:1,0\nDA:2,1\nend_of_record\n")
        summary = coverage.summarize("rust", [first, second], self.root)
        self.assertEqual(self.counts(summary), (2, 2))
        self.assertEqual(summary["sources"]["backend/src"]["directories"], {"logic": {"covered": 2, "total": 2}})

    def test_an_app_has_a_badge_for_its_core_and_one_for_its_ui(self):
        core, ui = coverage.LANGUAGES["swift"]["sources"]
        summary = {"language": "swift", "covered": 95, "total": 200, "sources": {core: {"covered": 90, "total": 100}, ui: {"covered": 5, "total": 100}}}
        badges = {name: (badge["label"], badge["message"]) for name, badge in coverage.badges_of(summary).items()}
        self.assertEqual(badges, {"swift-core": ("iOS core", "90.0%"), "swift-ui": ("iOS UI", "5.0%")})

    def test_uncompiled_code_counts_as_never_run(self):
        core = self.write("frontends/ios/Sources/RellmCore/A.swift", "a()\n")
        self.write("frontends/ios/Sources/RellmApp/Native/B.swift", "import SwiftUI\n\n// A view\nstruct B {\n    var b = 1\n}\n")
        summary = coverage.summarize("swift", [self.write("r.lcov", f"SF:{core}\nDA:1,1\nend_of_record\n")], self.root)
        self.assertEqual(self.counts(summary), (1, 3))

    def test_jacoco_files_are_found_by_package_and_generated_ones_ignored(self):
        for directory, module in zip(coverage.LANGUAGES["kotlin"]["package_roots"], ("core", "app")):
            self.write(f"{directory}/org/rellm/{module}/A.kt", "a()\nb()\n")
        lines = '<line nr="1" mi="0" ci="3"/><line nr="2" mi="2" ci="0"/>'
        reports = [
            self.write(
                f"{module}.xml",
                f'<report name="r"><package name="org/rellm/{module}"><sourcefile name="A.kt">{lines}</sourcefile>'
                f'<sourcefile name="Generated.java">{lines}</sourcefile></package></report>',
            )
            for module in ("core", "app")
        ]
        self.assertEqual(self.counts(coverage.summarize("kotlin", reports, self.root)), (2, 4))

    def test_a_report_with_nothing_of_a_source_directory_is_an_error(self):
        with self.assertRaises(SystemExit):
            coverage.summarize("rust", [self.write("empty.lcov", "")], self.root)

    def test_percentages_are_cut_and_colored(self):
        self.assertEqual(coverage.badge("Rust", {"covered": 9999, "total": 10000})["message"], "99.9%")
        self.assertEqual(coverage.badge("Rust", {"covered": 0, "total": 10})["color"], "red")
        self.assertEqual(coverage.badge("Rust", {"covered": 75, "total": 100})["color"], "green")

    def summary(self, language, covered, run_number, total=100):
        count = {"covered": covered, "total": total}
        content = {"language": language, **count, "sources": {source: {**count, "directories": {"a": count}} for source in coverage.LANGUAGES[language]["sources"]}}
        content.update(commit="0123456789", run_number=run_number, date="2027-01-01")
        return self.write(f"{language}-{covered}.json", json.dumps(content))

    def published(self, remote, path):
        show = ["git", "-C", remote, "show", f"{coverage.BRANCH}:{path}"]
        return subprocess.run(show, check=True, capture_output=True, text=True).stdout

    def test_publishing_one_language_keeps_the_others(self):
        remote = str(self.root / "remote.git")
        subprocess.run(["git", "init", "--quiet", "--bare", remote], check=True)
        coverage.publish(remote, [self.summary("elm", 20, 7), self.summary("rust", 80, 7)])
        coverage.publish(remote, [self.summary("kotlin", 50, 3)])
        coverage.publish(remote, [self.summary("rust", 90, 8)])
        coverage.publish(remote, [self.summary("rust", 10, 6)])  # an older run, finishing late
        messages = {name: json.loads(self.published(remote, f"badges/{name}.json"))["message"] for name in ("elm", "rust", "kotlin-core", "kotlin-ui", "overall")}
        self.assertEqual(messages, {"elm": "20.0%", "rust": "90.0%", "kotlin-core": "50.0%", "kotlin-ui": "50.0%", "overall": "53.3%"})
        self.assertIn("## Android/Kotlin", self.published(remote, "README.md"))
        log = subprocess.run(["git", "-C", remote, "rev-list", "--count", coverage.BRANCH], capture_output=True, text=True)
        self.assertEqual(log.stdout.strip(), "3")

    def test_an_unreachable_remote_is_an_error(self):
        with self.assertRaises(SystemExit):
            coverage.publish(str(self.root / "nowhere.git"), [self.summary("elm", 20, 7)])


if __name__ == "__main__":
    unittest.main()
