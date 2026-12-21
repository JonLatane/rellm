"""Tests for the Play Store image scripts that need no emulator: `python3 -m unittest discover -s frontends/android/scripts/store`.
The capture test runs capture.py against a fake `adb` that serves a canned phone screen."""
import io
import json
import os
import stat
import subprocess
import sys
import tempfile
import textwrap
import types
import unittest

sys.path.insert(0, os.path.dirname(__file__))
import capture  # noqa: E402
import storelib  # noqa: E402

HERE = os.path.dirname(os.path.abspath(__file__))


def node(text, bounds, desc="", clickable="true", rid=""):
    l, t, r, b = bounds
    return f'<node text="{text}" content-desc="{desc}" resource-id="{rid}" clickable="{clickable}" bounds="[{l},{t}][{r},{b}]" />'


# A 1080 x 2400 phone: the top bar's title ("Events" repeats the selected tab), the page, and the bottom bar's tabs (Compose merges a tab's
# label and icon description into one comma-separated string).
PHONE = '<?xml version="1.0"?><hierarchy rotation="0">' + "".join([
    node("Events", (150, 120, 500, 200), clickable="false"),
    node("Hello world", (40, 400, 1040, 600), clickable="false"),
    node("Home", (30, 2150, 250, 2300), desc="Home, Home"),
    node("Posts", (260, 2150, 480, 2300), desc="Posts, Posts"),
    node("Events", (490, 2150, 710, 2300), desc="Events, Events"),
    node("People", (720, 2150, 940, 2300)),
]) + "</hierarchy>"

# The same phone on a server that renamed its tabs: the titles are its own, the resource IDs are the pages the tabs open.
RENAMED = '<?xml version="1.0"?><hierarchy rotation="0">' + "".join([
    node("Hello world", (40, 400, 1040, 600), clickable="false"),
    node("Start", (30, 2150, 250, 2300), rid="tab-home"),
    node("Happenings", (260, 2150, 480, 2300), rid="tab-events"),
    node("The Feed", (490, 2150, 710, 2300), rid="tab-posts"),
    node("", (720, 2150, 940, 2300), rid="tab-people"),
]) + "</hierarchy>"

RAIL = '<?xml version="1.0"?><hierarchy rotation="0">' + "".join([
    node("Home", (0, 300, 200, 420)),
    node("Posts", (0, 430, 200, 550)),
    node("Posts", (500, 100, 900, 200), clickable="false"),
]) + "</hierarchy>"


class ParseTests(unittest.TestCase):
    def test_bottom_bar_tab_wins_over_the_heading(self):
        nodes = capture.parse_nodes(PHONE)
        events = capture.pick_tab(nodes, ["events"])
        self.assertEqual(events.center, (600, 2225))  # not the "Events" title at the top

    def test_merged_labels_and_case(self):
        nodes = capture.parse_nodes(PHONE)
        self.assertEqual(capture.pick_tab(nodes, ["HOME"]).center, (140, 2225))
        self.assertEqual(capture.pick_tab(nodes, ["Media", "People"]).center, (830, 2225))

    def test_missing_tab_is_none(self):
        self.assertIsNone(capture.pick_tab(capture.parse_nodes(PHONE), ["Market"]))

    def test_rail_on_a_wide_screen(self):
        xml = RAIL.replace("</hierarchy>", node("filler", (0, 0, 1600, 2560), clickable="false") + "</hierarchy>")
        nodes = capture.parse_nodes(xml)
        picked = capture.pick_tab(nodes, ["Posts"])
        self.assertEqual(picked.bounds[0], 0)  # the rail's, not the heading to its right

    def test_empty_and_invisible_nodes_are_skipped(self):
        xml = '<hierarchy>' + node("", (0, 0, 10, 10)) + node("x", (5, 5, 5, 9)) + node("ok", (0, 0, 10, 10)) + "</hierarchy>"
        self.assertEqual([n.text for n in capture.parse_nodes(xml)], ["ok"])


class PageIdTests(unittest.TestCase):
    def test_a_renamed_tab_is_found_by_its_page(self):
        nodes = capture.parse_nodes(RENAMED)
        self.assertEqual(capture.pick(nodes, ["events"], ["Events"]).center, (370, 2225))  # "Happenings"
        self.assertEqual(capture.pick(nodes, ["people"], ["People"]).center, (830, 2225))  # no label at all
        self.assertEqual(capture.pick(nodes, ["media", "video"], ["Media"]), None)  # not in the tab set

    def test_ids_win_over_a_title_that_happens_to_match(self):
        nodes = capture.parse_nodes(RENAMED.replace("The Feed", "Events"))
        self.assertEqual(capture.pick(nodes, ["posts"], ["Events"]).center, (600, 2225))

    def test_without_ids_it_falls_back_to_titles(self):
        nodes = capture.parse_nodes(PHONE)
        self.assertEqual(capture.pick(nodes, ["events"], ["Events"]).center, (600, 2225))

    def test_resource_ids_may_be_prefixed_and_others_are_ignored(self):
        xml = '<hierarchy>' + node("x", (0, 2150, 100, 2300), rid="org.rellm.app:id/tab-posts") + node("y", (0, 0, 50, 50), rid="something-else") + "</hierarchy>"
        nodes = capture.parse_nodes(xml)
        self.assertEqual([n.rid for n in nodes], ["tab-posts", ""])

    def test_the_labels_shown_in_a_message_include_the_pages(self):
        self.assertIn("page:events", capture.visible_labels(capture.parse_nodes(RENAMED)))


class ListingTests(unittest.TestCase):
    def test_every_brand_loads_and_substitutes_its_name(self):
        for brand in sorted(os.listdir(storelib.BRANDS_DIR)):
            listing = storelib.load_listing(brand)
            name = storelib.brand_properties(brand)["appName"]
            self.assertIn(name, listing["shots"][0]["headline"])
            self.assertNotIn("{app}", json.dumps(listing))
            self.assertEqual(listing["shots"][0]["page"], "home", "the first shot is Home: capture waits for it")
            for shot in listing["shots"]:
                self.assertTrue(shot.get("page"), f"{brand}/{shot['id']} names no page")
            self.assertFalse(listing["shots"][0].get("optional"))

    def test_devices_fit_plays_limits(self):
        for name, device in storelib.DEVICES.items():
            w, h = device["frame"]
            self.assertTrue(320 <= min(w, h) and max(w, h) <= 3840 and max(w, h) <= 2 * min(w, h), name)


class DemoPanelTests(unittest.TestCase):
    """The Accounts-panel shot: demo accounts (made-up, labeled in the app), the Accounts button found by its resource ID."""

    BUTTON = node("", (900, 60, 1040, 200), rid="org.example.test:id/accounts-button")
    PANEL = '<?xml version="1.0"?><hierarchy rotation="0">' + "".join([
        node("Accounts", (40, 300, 300, 380), clickable="false"),
        node("DEMO", (310, 310, 400, 370), clickable="false"),
        node("Demo accounts: made up for this picture. None of them is a real account.", (40, 400, 1040, 520), clickable="false"),
    ]) + "</hierarchy>"

    def test_the_accounts_button_is_found_by_its_id_and_is_not_a_tab(self):
        nodes = capture.parse_nodes('<?xml version="1.0"?><hierarchy>' + self.BUTTON + node("Start", (30, 2150, 250, 2300), rid="tab-home") + "</hierarchy>")
        self.assertEqual(capture.pick_accounts_button(nodes).center, (970, 130))
        self.assertIsNone(capture.pick_page(nodes, ["accounts-button"]), "the button is not a tab")
        self.assertEqual([n.rid for n in nodes], ["accounts-button", "tab-home"])

    def test_a_screen_with_only_the_button_has_no_page_ids(self):
        nodes = capture.parse_nodes('<?xml version="1.0"?><hierarchy>' + self.BUTTON + node("Home", (30, 2150, 250, 2300)) + "</hierarchy>")
        self.assertFalse(capture.has_page_ids(nodes))
        self.assertIsNotNone(capture.pick(nodes, ["home"], ["Home"]), "tabs are then found by title as before")

    def test_the_demo_label_is_recognised_and_a_real_panel_has_none(self):
        self.assertTrue(capture.shows_demo_label(capture.parse_nodes(self.PANEL)))
        real = '<?xml version="1.0"?><hierarchy>' + node("Accounts", (40, 300, 300, 380)) + node("Alex Demonstrator", (40, 400, 500, 460)) + "</hierarchy>"
        self.assertFalse(capture.shows_demo_label(capture.parse_nodes(real)))

    def test_the_marker_is_made_and_removed_in_the_apps_private_files(self):
        adb = StubAdb(["x"], "")
        self.assertTrue(capture.set_demo(adb, "org.example.test", True))
        self.assertTrue(capture.set_demo(adb, "org.example.test", False))
        self.assertIn("run-as org.example.test sh -c 'mkdir -p files && touch files/rellm-screenshot-demo'", adb.commands)
        self.assertIn("run-as org.example.test rm -f files/rellm-screenshot-demo", adb.commands)

    def run_panel(self, dumps, run_as_ok=True, launched=True):
        """capture_panel against a stub device whose UI dumps are `dumps` (the last one repeats)."""
        shot = {"id": "accounts", "panel": "accounts"}
        device = storelib.DEVICES["phone"]

        class Adb(StubAdb):
            def shell(self_, command, **kw):
                result = StubAdb.shell(self_, command, **kw)
                if command.startswith("run-as") and "touch" in command and not run_as_ok:
                    result.returncode = 1
                return result

            def dump(self_, attempts=6, timeout=60):
                return dumps.pop(0) if len(dumps) > 1 else dumps[0]

            def screenshot(self_):
                return b"\x89PNG\r\n\x1a\n" + b"\0" * 20

        adb = Adb(["x"], "")
        real_launch, real_sleep, real_portrait = capture.launch_app, capture.time.sleep, capture.ensure_portrait
        capture.launch_app, capture.time.sleep, capture.ensure_portrait = (lambda *a: launched), (lambda s: None), (lambda *a: True)
        try:
            with tempfile.TemporaryDirectory() as tmp:
                return adb, capture.capture_panel(adb, "org.example.test", device, shot, "02-accounts", tmp, tmp, 0)
        finally:
            capture.launch_app, capture.time.sleep, capture.ensure_portrait = real_launch, real_sleep, real_portrait

    def test_the_panel_is_shot_once_it_says_demo_and_the_marker_is_always_removed(self):
        home = '<?xml version="1.0"?><hierarchy>' + self.BUTTON + "</hierarchy>"
        adb, (png, why) = self.run_panel([home, self.PANEL])
        self.assertIsNotNone(png, why)
        self.assertEqual(adb.taps, [(970, 130)])
        self.assertIn("run-as org.example.test rm -f files/rellm-screenshot-demo", adb.commands)

    def test_an_unlabeled_panel_is_never_kept(self):
        home = '<?xml version="1.0"?><hierarchy>' + self.BUTTON + "</hierarchy>"
        plain = '<?xml version="1.0"?><hierarchy>' + node("Accounts", (40, 300, 300, 380)) + "</hierarchy>"
        adb, (png, why) = self.run_panel([home, plain])
        self.assertIsNone(png)
        self.assertIn("Demo accounts", why)
        self.assertIn("run-as org.example.test rm -f files/rellm-screenshot-demo", adb.commands)

    def test_a_build_that_cant_be_written_to_is_skipped_with_a_reason(self):
        adb, (png, why) = self.run_panel(["<hierarchy/>"], run_as_ok=False)
        self.assertIsNone(png)
        self.assertIn("run-as", why)

    def test_the_listing_has_the_accounts_shot_second_and_marks_it_a_panel(self):
        shots = storelib.load_listing("rellm")["shots"]
        self.assertEqual([s["id"] for s in shots][:2], ["home", "accounts"])
        self.assertEqual(shots[1]["panel"], "accounts")
        self.assertIn("Connect to any Rellm, Mastodon or Bluesky server", shots[1]["headline"])


class StripTests(unittest.TestCase):
    def test_locates_the_bar_and_the_rail_and_names_what_is_in_it(self):
        bar = capture.parse_nodes(PHONE)
        kind, at, width, height = capture.locate_strip(bar)
        self.assertEqual((kind, at), ("bar", 2225))
        self.assertEqual(capture.visible_labels(bar), ["Events", "Home", "People", "Posts"])
        wide = capture.parse_nodes(RAIL.replace("</hierarchy>", node("f", (0, 0, 1600, 2560), clickable="false") + "</hierarchy>"))
        self.assertEqual(capture.locate_strip(wide)[0], "rail")

    def test_a_missed_tab_pans_the_strip_back(self):
        swipes = []

        class FakeAdb:
            def dump(self):
                return PHONE

            def swipe(self, *a):
                swipes.append(a)

        with tempfile.TemporaryDirectory() as tmp:
            state = {"offset": 0}
            orig_sleep = capture.time.sleep
            capture.time.sleep = lambda s: orig_sleep(min(s, 0.01))
            real_time = capture.time.time
            clock = [real_time()]
            capture.time.time = lambda: clock.__setitem__(0, clock[0] + 1.5) or clock[0]
            try:
                node_, seen = capture.find_with_scroll(FakeAdb(), ["market"], ["Market"], 30, tmp, "x", state)
            finally:
                capture.time.sleep, capture.time.time = orig_sleep, real_time
        self.assertIsNone(node_)
        self.assertIn("Home", seen)
        forward = [s for s in swipes if s[0] > s[2]]
        back = [s for s in swipes if s[0] < s[2]]
        self.assertEqual(len(forward), 4)
        self.assertGreaterEqual(len(back), len(forward), "the strip is left where it started")


class WorkflowTests(unittest.TestCase):
    def test_workflow_uses_the_emulator_profiles_and_device_names_of_the_table(self):
        with open(os.path.join(storelib.ANDROID_DIR, "..", "..", ".github", "workflows", "android-store-images.yml"), encoding="utf-8") as f:
            workflow = f.read()
        for name, device in storelib.DEVICES.items():
            self.assertIn(f"profile: {device['profile']}\n", workflow, name)
            self.assertIn(f"--device {name}\n", workflow, name)

    def test_the_store_images_are_manual_only_and_android_yml_no_longer_has_them(self):
        workflows = os.path.join(storelib.ANDROID_DIR, "..", "..", ".github", "workflows")
        with open(os.path.join(workflows, "android-store-images.yml"), encoding="utf-8") as f:
            images = f.read()
        triggers = images[images.index("\non:\n"):images.index("\npermissions:")]
        self.assertIn("workflow_dispatch:", triggers)
        for event in ("push:", "pull_request:", "schedule:", "workflow_run:"):
            self.assertNotIn(event, triggers)
        with open(os.path.join(workflows, "android.yml"), encoding="utf-8") as f:
            main = f.read()
        self.assertNotIn("store_assets", main)
        self.assertNotIn("emulator-runner", main)

    def test_a_pr_that_only_edits_the_image_workflow_still_runs_its_tests(self):
        # Qodo: WorkflowTests read android-store-images.yml but android.yml's filters didn't list it, so such a PR skipped them. Only the PR filter lists it:
        # a push to main runs the Play upload, which an edit to the image workflow must not trigger. (Plain text, not YAML: the runner needs no PyYAML.)
        workflows = os.path.join(storelib.ANDROID_DIR, "..", "..", ".github", "workflows")
        with open(os.path.join(workflows, "android.yml"), encoding="utf-8") as f:
            main = f.read()
        triggers = main[main.index("\non:\n"):main.index("\n  workflow_dispatch:")]
        push, pull_request = triggers.split("  pull_request:")
        self.assertNotIn("android-store-images.yml", push)
        self.assertIn(".github/workflows/android-store-images.yml", pull_request)

    def test_image_runs_of_different_brands_do_not_share_a_concurrency_group(self):
        # Qodo: a group keeps one running and one pending run, so a group per ref let a third dispatch cancel the second brand's pending run.
        workflows = os.path.join(storelib.ANDROID_DIR, "..", "..", ".github", "workflows")
        with open(os.path.join(workflows, "android-store-images.yml"), encoding="utf-8") as f:
            images = f.read()
        concurrency = images[images.index("\nconcurrency:\n"):images.index("\njobs:")]
        group = [line for line in concurrency.splitlines() if line.strip().startswith("group:")]
        self.assertEqual(len(group), 1)
        self.assertIn("inputs.brand", group[0])
        self.assertIn("cancel-in-progress: false", concurrency)


ANR = '<?xml version="1.0"?><hierarchy rotation="0">' + "".join([
    node("Wallpaper &amp; style", (470, 700, 1040, 830), clickable="true"),
    node("Pixel Launcher isn't responding", (130, 1070, 900, 1130), clickable="false"),
    node("Close app", (280, 1200, 700, 1270), clickable="false"),
    node("Wait", (280, 1330, 700, 1390), clickable="false"),
]) + "</hierarchy>"


class StubAdb:
    """Just enough of `Adb` for the settle logic: scripted `mCurrentFocus` answers, a fixed UI dump, and a record of what was tapped or sent."""

    def __init__(self, focuses, dump):
        self.focuses, self.xml, self.taps, self.commands, self.dump_timeouts = list(focuses), dump, [], [], []

    def shell(self, command, **kw):
        self.commands.append(command)
        out = (self.focuses.pop(0) if len(self.focuses) > 1 else self.focuses[0]) if "mCurrentFocus" in command else ""
        return types.SimpleNamespace(stdout=out.encode(), stderr=b"", returncode=0)

    def dump(self, attempts=6, timeout=60):
        self.dump_timeouts.append(timeout)
        return self.xml

    def tap(self, x, y):
        self.taps.append((x, y))


class LauncherAnrTests(unittest.TestCase):
    """The second CI run: the launcher stopped responding on the slow emulator and its dialog kept the focus from the app."""

    def setUp(self):
        # Time only passes when the code sleeps (or an adb call "takes" time), so the wall-clock budget is testable without waiting.
        self.now = 0.0
        self._sleep, self._clock = capture.time.sleep, capture.clock
        capture.time.sleep = lambda s: setattr(self, "now", self.now + s)
        capture.clock = lambda: self.now
        self.addCleanup(lambda: (setattr(capture.time, "sleep", self._sleep), setattr(capture, "clock", self._clock)))

    def test_an_isnt_responding_dialog_is_answered_with_wait(self):
        button = capture.error_dialog_button(capture.parse_nodes(ANR))
        self.assertEqual(button.text, "Wait")
        self.assertIsNone(capture.error_dialog_button(capture.parse_nodes(PHONE)))

    def test_settling_goes_home_and_taps_the_dialog_away(self):
        dialog = "mCurrentFocus=Window{1 u0 Application Not Responding: com.google.android.apps.nexuslauncher}"
        launcher = "mCurrentFocus=Window{2 u0 com.google.android.apps.nexuslauncher/x}"
        adb = StubAdb([dialog, dialog, launcher], ANR)
        notes = []
        self.assertTrue(capture.settle_system(adb, notes))
        self.assertEqual(adb.commands[0], "input keyevent KEYCODE_HOME")
        self.assertEqual(adb.taps, [(490, 1360), (490, 1360)])
        self.assertIn("tapped away an error dialog before launching", notes)

    def test_settling_gives_up_in_the_end_and_says_so(self):
        dialog = "mCurrentFocus=Window{1 u0 Application Not Responding: x}"
        notes = []
        self.assertFalse(capture.settle_system(StubAdb([dialog], ANR), notes))
        self.assertIn("the system did not settle before launching", notes)
        self.assertLessEqual(self.now, capture.SETTLE_SECONDS + capture.SETTLE_POLL_SECONDS)  # the budget is wall-clock, not a count of polls

    def test_a_hung_adb_call_costs_a_poll_not_the_run(self):
        # Qodo: a launcher that stops answering made each dump wait its full timeout and a timeout aborted the run before launch.txt was written.
        class Hung(StubAdb):
            def shell(self, command, **kw):
                if "mCurrentFocus" in command:
                    self.now_ref.now += kw.get("timeout", 60)
                    raise subprocess.TimeoutExpired(command, kw.get("timeout", 60))
                return super().shell(command, **kw)

        adb = Hung(["x"], ANR)
        adb.now_ref = self
        notes = []
        self.assertFalse(capture.settle_system(adb, notes))
        self.assertLess(self.now, capture.SETTLE_SECONDS + capture.ADB_PROBE_SECONDS + capture.SETTLE_POLL_SECONDS + 1)
        self.assertTrue(all(t <= capture.ADB_PROBE_SECONDS for t in adb.dump_timeouts))  # dumps are short too

    def test_a_timeout_while_launching_still_leaves_launch_txt(self):
        class Dead(StubAdb):
            def shell(self, command, **kw):
                if command.startswith("am start"):
                    raise subprocess.TimeoutExpired(command, 120)
                return super().shell(command, **kw)

        with tempfile.TemporaryDirectory() as tmp:
            calm = "mCurrentFocus=Window{2 u0 com.google.android.apps.nexuslauncher/x}"
            self.assertFalse(capture.launch_app(Dead([calm], PHONE), "org.example.test", tmp))
            with open(os.path.join(tmp, "launch.txt")) as f:
                self.assertIn("launching stopped: TimeoutExpired", f.read())

    def test_the_hidden_dialogs_setting_is_put_back(self):
        # Qodo: it is device-wide, so a real device would keep hiding other apps' crash dialogs after the run.
        class Settings(StubAdb):
            def __init__(self, value):
                super().__init__(["x"], PHONE)
                self.value = value

            def shell(self, command, **kw):
                self.commands.append(command)
                out = self.value if command.startswith("settings get") else ""
                return types.SimpleNamespace(stdout=out.encode(), stderr=b"", returncode=0)

        unset = Settings("null\n")
        previous = capture.read_setting(unset, *capture.HIDDEN_DIALOGS)
        self.assertIsNone(previous)
        capture.restore_setting(unset, *capture.HIDDEN_DIALOGS, previous)
        self.assertEqual(unset.commands[-1], "settings delete global hide_error_dialogs")

        set_to_zero = Settings("0\n")
        previous = capture.read_setting(set_to_zero, *capture.HIDDEN_DIALOGS)
        capture.restore_setting(set_to_zero, *capture.HIDDEN_DIALOGS, previous)
        self.assertEqual(set_to_zero.commands[-1], "settings put global hide_error_dialogs 0")

    def test_a_landscape_screen_is_rotated_to_portrait(self):
        # The first successful run: the Pixel Tablet emulator ignored the rotation and every tablet-10 image was a cropped landscape shot.
        from PIL import Image

        def png(w, h):
            buf = io.BytesIO()
            Image.new("RGB", (w, h)).save(buf, "PNG")
            return buf.getvalue()

        class Rotating(StubAdb):
            def __init__(self, portrait_at):
                super().__init__(["x"], PHONE)
                self.rotation, self.portrait_at = 0, portrait_at

            def shell(self, command, **kw):
                if command.startswith("wm user-rotation lock "):
                    self.rotation = int(command.rsplit(" ", 1)[1])
                return super().shell(command, **kw)

            def screenshot(self):
                return png(1600, 2560) if self.rotation == self.portrait_at else png(2560, 1600)

        adb = Rotating(portrait_at=3)  # the wanted rotation (1) is ignored; 3 works
        self.assertTrue(capture.ensure_portrait(adb, 1))
        self.assertEqual([c for c in adb.commands if c.startswith("wm user-rotation")], ["wm user-rotation lock 1", "wm user-rotation lock 3"])
        already = Rotating(portrait_at=0)
        self.assertTrue(capture.ensure_portrait(already, 0))
        self.assertEqual(already.commands, [])  # a portrait screen is left alone
        never = Rotating(portrait_at=99)
        self.assertFalse(capture.ensure_portrait(never, 1))
        self.assertEqual(never.commands[-2], "wm user-rotation lock 1")  # the screen is left as asked for, not upside down from the last attempt

    def test_the_device_is_told_not_to_show_error_dialogs(self):
        adb = StubAdb(["x"], PHONE)
        capture.prepare_device(adb, 0, "org.example.test")
        self.assertIn("settings put global hide_error_dialogs 1", adb.commands)
        self.assertIn("wm user-rotation lock 0", adb.commands)


class FakeAdbTests(unittest.TestCase):
    def test_capture_walks_the_tabs(self):
        self.run_capture(PHONE, [("home", None, None), ("events", ["Events"], "events"), ("market", ["Market"], "market")], taps=[(140, 2225), (600, 2225)])

    def test_capture_finds_renamed_tabs_by_page(self):
        # "Happenings" is the Events tab on this server; the title in the listing no longer matches and doesn't need to.
        self.run_capture(RENAMED, [("home", None, "home"), ("events", ["Events"], "events"), ("market", ["Market"], "market")], taps=[(140, 2225), (370, 2225)])

    GOOD_FOCUS = "mCurrentFocus=Window{1a2b u0 org.example.test/org.rellm.app.MainActivity}"

    def test_the_app_that_never_launches_is_reported_with_its_log(self):
        # What the first CI run did: the launcher stayed in front, the dump had no labeled nodes. The run must fail at once, say why, and keep the log.
        launcher = '<?xml version="1.0"?><hierarchy rotation="0"><node text="" content-desc="" bounds="[0,0][1080,2400]" clickable="false"/></hierarchy>'

        def check(result, out, tmp):
            self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
            self.assertIn("did not come up", result.stdout)
            self.assertIn("logcat: 01-01 00:00:00.000  100  100 E AndroidRuntime: FATAL EXCEPTION: main", result.stdout)
            with open(os.path.join(out, "debug", "phone", "launch.txt")) as f:
                launch = f.read()
            self.assertIn("am start -W -n org.example.test/org.rellm.app.MainActivity", launch)
            self.assertIn("monkey -p org.example.test", launch)  # a second way of starting it was tried
            self.assertIn("Error type 3", launch)  # what `am start` printed
            self.assertTrue(os.path.isfile(os.path.join(out, "debug", "phone", "logcat.txt")))
            self.assertTrue(os.path.isfile(os.path.join(out, "debug", "phone", "00-launch-failed.png")))

        self.run_capture(launcher, [("home", None, "home")], taps=[], focus="mCurrentFocus=Window{9 u0 com.google.android.apps.nexuslauncher/x}", check=check)

    def test_a_crash_dialog_is_not_the_app(self):
        def check(result, out, tmp):
            self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
            self.assertIn("did not come up", result.stdout)

        self.run_capture(PHONE, [("home", None, "home")], taps=[],
                         focus="mCurrentFocus=Window{7 u0 Application Error: org.example.test}", check=check)

    def test_a_crash_dialog_in_front_of_the_apps_activity_is_not_the_app(self):
        # Both fields as `dumpsys window` prints them: the activity is still the app's, the window with the focus is its error dialog.
        def check(result, out, tmp):
            self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
            self.assertIn("did not come up", result.stdout)

        self.run_capture(PHONE, [("home", None, "home")], taps=[], check=check, focus=(
            "mCurrentFocus=Window{7 u0 Application Error: org.example.test}\n"
            "mFocusedApp=ActivityRecord{5 u0 org.example.test/org.rellm.app.MainActivity t3}"))

    def test_a_failed_run_still_puts_the_dialog_setting_back(self):
        def check(result, out, tmp):
            self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
            with open(os.path.join(tmp, "log.txt")) as f:
                log = f.read().splitlines()
            self.assertIn("shell settings put global hide_error_dialogs 1", log)
            self.assertEqual(log[-1], "shell settings delete global hide_error_dialogs")  # the fake prints nothing for `settings get`: it was unset

        self.run_capture(PHONE, [("home", None, "home")], taps=[], check=check,
                         focus="mCurrentFocus=Window{7 u0 Application Error: org.example.test}")

    def test_a_screen_that_cannot_be_made_portrait_fails_the_run(self):
        # Qodo: it used to warn and carry on, and the job "passed" with landscape shots cropped by the portrait templates.
        def check(result, out, tmp):
            self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
            self.assertIn("::error::the phone emulator stays landscape", result.stdout)
            self.assertTrue(os.path.isfile(os.path.join(out, "debug", "phone", "00-portrait-failed.png")))
            self.assertFalse(os.path.exists(os.path.join(out, "raw", "phone", "manifest.json")))  # nothing was captured

        self.run_capture(PHONE, [("home", None, "home")], taps=[], check=check, screen=(2400, 1080))

    def test_a_screen_without_labels_is_no_tab_not_a_crash(self):
        self.assertIsNone(capture.pick_tab([], ["Home"]))
        self.assertIsNone(capture.locate_strip([]))
        self.assertEqual(capture.visible_labels([]), [])
        self.assertEqual(capture.screen_size([]), (0, 0))

    def run_capture(self, dump, shots, taps, focus=GOOD_FOCUS, check=None, screen=(1080, 2400)):
        from PIL import Image  # compose needs it anyway
        with tempfile.TemporaryDirectory() as tmp:
            png = io.BytesIO()
            Image.new("RGB", screen, (30, 100, 160)).save(png, "PNG")
            with open(os.path.join(tmp, "screen.png"), "wb") as f:
                f.write(png.getvalue())
            with open(os.path.join(tmp, "dump.xml"), "w") as f:
                f.write(dump)
            fake = os.path.join(tmp, "bin", "adb")
            os.makedirs(os.path.dirname(fake))
            with open(fake, "w") as f:
                f.write(textwrap.dedent(f"""\
                    #!{sys.executable}
                    import sys
                    a = sys.argv[1:]
                    open({os.path.join(tmp, 'log.txt')!r}, 'a').write(' '.join(a) + '\\n')
                    if a[0] == 'shell' and 'dumpsys' in a[1]:
                        print({focus!r})
                    elif a[0] == 'shell' and a[1].startswith('am start'):
                        print('Error type 3\\nError: Activity class {{org.example.test/org.rellm.app.MainActivity}} does not exist.')
                    elif a[0] == 'logcat':
                        print('01-01 00:00:00.000  100  100 E AndroidRuntime: FATAL EXCEPTION: main')
                    elif a[:2] == ['exec-out', 'cat']:
                        sys.stdout.write(open({os.path.join(tmp, 'dump.xml')!r}).read())
                    elif a[:2] == ['exec-out', 'screencap']:
                        sys.stdout.buffer.write(open({os.path.join(tmp, 'screen.png')!r}, 'rb').read())
                    """))
            os.chmod(fake, os.stat(fake).st_mode | stat.S_IEXEC)
            out = os.path.join(tmp, "out")
            env = dict(os.environ, PATH=os.path.dirname(fake) + os.pathsep + os.environ["PATH"])
            # People exists in the fake's tab bar; Market doesn't (optional, so it is skipped).
            override = os.path.join(storelib.STORE_DIR, "zz_test.json")
            self.addCleanup(lambda: os.path.exists(override) and os.remove(override))
            with open(override, "w") as f:
                json.dump({"settle_seconds": 0, "shots": [
                    dict(id=sid, tab=titles, page=page, headline="H {app}" if sid == "home" else sid, body="b", optional=sid == "market")
                    for sid, titles, page in shots
                ]}, f)
            brand_dir = os.path.join(storelib.BRANDS_DIR, "zz_test")
            os.makedirs(brand_dir)
            self.addCleanup(lambda: __import__("shutil").rmtree(brand_dir, ignore_errors=True))
            with open(os.path.join(brand_dir, "brand.properties"), "w") as f:
                f.write("appName=Test\napplicationId=org.example.test\nserverHost=example.test\nversionName=1\n")
            apk = os.path.join(tmp, "a.apk")
            open(apk, "w").close()
            # The market lookup waits 12 s for a tab that never comes; shorten it for the test.
            code = (f"import sys; sys.path.insert(0, {HERE!r}); import capture; "
                    "capture.LAUNCH_POLLS = 2; capture.LAUNCH_POLL_SECONDS = 0; capture.SETTLE_SECONDS = 0.3; capture.SETTLE_POLL_SECONDS = 0; "
                    "orig = capture.find_with_scroll; "
                    "capture.find_with_scroll = lambda adb, p, t, timeout, d, l, st: orig(adb, p, t, min(timeout, 3), d, l, st); "
                    f"sys.argv = ['capture.py', '--brand', 'zz_test', '--device', 'phone', '--apk', {apk!r}, '--out', {out!r}]; "
                    "sys.exit(capture.main())")
            result = subprocess.run([sys.executable, "-c", code], env=env, capture_output=True, text=True, timeout=120)
            if check:
                return check(result, out, tmp)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            with open(os.path.join(out, "raw", "phone", "manifest.json")) as f:
                manifest = json.load(f)
            self.assertEqual([s["id"] for s in manifest["shots"]], ["home", "events"])
            self.assertEqual(manifest["skipped"], ["market"])
            self.assertEqual(manifest["shots"][0]["headline"], "H Test")
            with open(os.path.join(tmp, "log.txt")) as f:
                log = f.read()
            for x, y in taps:
                self.assertIn(f"input tap {x} {y}", log)
            self.assertIn("install -r -g", log)
            self.assertTrue(os.path.isfile(os.path.join(out, "raw", "phone", "events.png")))


if __name__ == "__main__":
    unittest.main()
