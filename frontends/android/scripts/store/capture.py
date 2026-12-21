#!/usr/bin/env python3
"""Takes one brand's Play Store screenshots on a running Android emulator (or device) with `adb`: installs the debug APK, starts the app against
the brand's live server, walks the tabs listed in store/listing.json and saves a raw PNG for each.

    capture.py --brand bullcity --device phone --apk app-debug.apk --out build/store

Writes <out>/raw/<device>/<shot id>.png plus <out>/raw/<device>/manifest.json (what compose.py reads) and, in <out>/debug/<device>/, the UI dump
and screenshot of every step -- so a run that can't find a tab says what was on screen. Standard library only; see frontends/android/README.md,
"Play Store images". Nothing here has run against a real emulator yet: the tab lookup reads `uiautomator dump`, and a screen that never goes idle
(an endless spinner) makes that fail, which is retried.
"""
import argparse
import json
import os
import re
import subprocess
import sys
import time
import xml.etree.ElementTree as ET

import storelib

ACTIVITY = "org.rellm.app.MainActivity"  # the class lives in the shared namespace; the *application ID* is the brand's
BOUNDS = re.compile(r"\[(\d+),(\d+)\]\[(\d+),(\d+)\]")


TAB_ID = "tab-"  # the app publishes each tab's target page as the resource ID `tab-<page>` (Root.kt, AppTab.pageKey)
ACCOUNTS_BUTTON = "accounts-button"  # ... and the Accounts button's (Root.kt, ACCOUNTS_BUTTON_TAG): the app bar's, or the sidebar's
# The Accounts panel is photographed with made-up demo accounts (`DemoMode`, `core/.../DemoAccounts.kt`). A *debug* build turns them on when
# this marker file is in its private files directory; the app then labels the panel "Demo accounts" and "DEMO" (checked before the shot is kept).
DEMO_MARKER = "rellm-screenshot-demo"
DEMO_LABELS = ("demo accounts", "demo")


class Node:
    def __init__(self, text, desc, bounds, clickable, rid=""):
        self.text, self.desc, self.bounds, self.clickable, self.rid = text, desc, bounds, clickable, rid

    @property
    def center(self):
        l, t, r, b = self.bounds
        return (l + r) // 2, (t + b) // 2

    def labels(self):
        """Every label this node answers to: Compose merges a clickable's texts and descriptions into one comma-separated string."""
        out = set()
        for value in (self.text, self.desc):
            for part in re.split(r"[,\n]", value or ""):
                part = part.strip().lower()
                if part:
                    out.add(part)
        return out


def parse_nodes(xml_text):
    """The nodes of a `uiautomator dump` that have a label (or a tab's resource ID) and a visible box."""
    nodes = []
    for el in ET.fromstring(xml_text).iter("node"):
        m = BOUNDS.fullmatch(el.get("bounds", ""))
        if not m:
            continue
        bounds = tuple(int(g) for g in m.groups())
        if bounds[2] <= bounds[0] or bounds[3] <= bounds[1]:
            continue
        text, desc = el.get("text", ""), el.get("content-desc", "")
        rid = el.get("resource-id", "").rsplit("/", 1)[-1]  # "tab-events", or "org.example:id/tab-events" on a build that prefixes it
        if not rid.startswith(TAB_ID) and rid != ACCOUNTS_BUTTON:
            rid = ""
        if text or desc or rid:
            nodes.append(Node(text, desc, bounds, el.get("clickable") == "true", rid))
    return nodes


def screen_size(nodes):
    """The screen's width and height as far as the labeled nodes show it; (0, 0) when the dump has none (a blank or still-starting screen)."""
    if not nodes:
        return 0, 0
    return max(n.bounds[2] for n in nodes), max(n.bounds[3] for n in nodes)


def pick_tab(nodes, titles):
    """The node for a tab titled one of `titles`: in the bottom bar (the lowest match on a phone) or the side rail (the left-most, on a wide
    screen). A page's own heading repeats the selected tab's title at the top, so matches there never win. None when it isn't on screen."""
    wanted = {t.lower() for t in titles}
    matches = [n for n in nodes if n.labels() & wanted]
    if not matches or not nodes:
        return None
    width, height = screen_size(nodes)
    bottom = [n for n in matches if n.center[1] > height * 0.8]
    if bottom:
        return max(bottom, key=lambda n: n.center[1])
    rail = [n for n in matches if n.center[0] < width * 0.2 and n.center[1] > height * 0.1]
    if rail:
        return min(rail, key=lambda n: n.center[0])
    return None


def has_page_ids(nodes):
    return any(n.rid.startswith(TAB_ID) for n in nodes)


def pick_accounts_button(nodes):
    """The Accounts button (the app bar's avatars or "Login", or the sidebar's item), or None when it isn't on screen."""
    return next((n for n in nodes if n.rid == ACCOUNTS_BUTTON), None)


def shows_demo_label(nodes):
    """Whether the screen says its accounts are demo ones: the panel's "Demo accounts: made up for this picture..." note, or its "DEMO" badge."""
    for n in nodes:
        text = (n.text or n.desc or "").strip().lower()
        if text == "demo" or text.startswith("demo accounts"):
            return True
    return False


def pick_page(nodes, pages):
    """The tab whose *target page* is one of `pages` ("posts", "events", ...), whatever the server titled it: the way the iOS app finds a tab
    (`target == .page(...)`, never the title). None when that tab isn't in the strip right now."""
    wanted = {TAB_ID + p.lower() for p in pages}
    return next((n for n in nodes if n.rid in wanted), None)


def pick(nodes, pages, titles):
    """A shot's tab: by target page when the app publishes them (it does from the build that added them), else by the title the server shows."""
    if pages and has_page_ids(nodes):
        return pick_page(nodes, pages)
    return pick_tab(nodes, titles)


class Adb:
    def __init__(self, serial=None):
        self.prefix = ["adb"] + (["-s", serial] if serial else [])

    def run(self, *args, timeout=60, check=True):
        result = subprocess.run(self.prefix + list(args), capture_output=True, timeout=timeout)
        if check and result.returncode != 0:
            raise RuntimeError(f"adb {' '.join(args)} failed: {result.stderr.decode(errors='replace')[:400]}")
        return result

    def shell(self, command, **kw):
        return self.run("shell", command, **kw)

    def screenshot(self):
        data = self.run("exec-out", "screencap", "-p", timeout=60).stdout
        storelib.png_size(data)  # raises when it isn't a PNG
        return data

    def dump(self, attempts=6, timeout=60):
        """The UI hierarchy as XML, or None. `uiautomator dump` fails while the screen keeps animating, so it is tried again; each adb call gets
        `timeout` seconds, and one that hangs (a stuck launcher) counts as a failed attempt rather than aborting the run."""
        for _ in range(attempts):
            try:
                result = self.run("shell", "uiautomator", "dump", "/sdcard/window_dump.xml", timeout=timeout, check=False)
                if result.returncode == 0:
                    xml = self.run("exec-out", "cat", "/sdcard/window_dump.xml", timeout=timeout, check=False).stdout.decode("utf-8", errors="replace")
                    if "<hierarchy" in xml:
                        return xml
            except subprocess.TimeoutExpired:
                pass
            time.sleep(1.5)
        return None

    def tap(self, x, y):
        self.shell(f"input tap {x} {y}")

    def swipe(self, x1, y1, x2, y2, ms=300):
        self.shell(f"input swipe {x1} {y1} {x2} {y2} {ms}")


HIDDEN_DIALOGS = ("global", "hide_error_dialogs")


def read_setting(adb, namespace, key):
    """The setting's current value, or None when it is unset (`settings get` prints "null") or can't be read."""
    try:
        out = adb.shell(f"settings get {namespace} {key}", timeout=30, check=False).stdout.decode("utf-8", errors="replace").strip()
    except subprocess.TimeoutExpired:
        return None
    return None if out in ("", "null") else out


def restore_setting(adb, namespace, key, previous):
    """Puts a setting back as `read_setting` found it (deleting it if it was unset). Best effort: it runs on the way out of a failed run too."""
    command = f"settings delete {namespace} {key}" if previous is None else f"settings put {namespace} {key} {previous}"
    try:
        adb.shell(command, timeout=30, check=False)
    except (subprocess.TimeoutExpired, RuntimeError) as e:
        print(f"::warning::could not restore {namespace} {key}: {type(e).__name__}")


def prepare_device(adb, rotation, package):
    """A tidy, repeatable screen: portrait, no animations, light mode, a 12:00 clock, full battery and Wi-Fi in the status bar, gesture navigation."""
    settings = [
        "settings put system accelerometer_rotation 0",
        f"settings put system user_rotation {rotation}",
        f"wm user-rotation lock {rotation}",  # `user_rotation` alone was ignored by the Pixel Tablet emulator (the first real run's shots were landscape)
        "settings put global window_animation_scale 0",
        "settings put global transition_animation_scale 0",
        "settings put global animator_duration_scale 0",
        "settings put global stay_on_while_plugged_in 7",
        "cmd uimode night no",
        "cmd overlay enable com.android.internal.systemui.navbar.gestural",
        "settings put global sysui_demo_allowed 1",
        # A slow CI emulator makes the launcher "not respond" after the settings above reconfigure it; that dialog takes the focus from the app.
        "settings put global hide_error_dialogs 1",
    ]
    for command in settings:
        adb.shell(command, check=False)
    demo = [
        "enter", "clock -e hhmm 1200", "battery -e level 100 -e plugged false", "network -e wifi show -e level 4 -e fully true",
        "network -e mobile show -e datatype none -e level 4", "notifications -e visible false",
    ]
    for command in demo:
        adb.shell(f"am broadcast -a com.android.systemui.demo -e command {command}", check=False)
    adb.shell("input keyevent KEYCODE_WAKEUP", check=False)
    adb.shell("wm dismiss-keyguard", check=False)


def ensure_portrait(adb, wanted):
    """Makes the screen portrait: the screenshot of an emulator that ignored the requested rotation is landscape and the portrait templates crop it. Checks
    the screen, and while it is landscape locks the wanted rotation and then each of the others in turn. True when the screen ends up portrait."""
    def portrait():
        try:
            width, height = storelib.png_size(adb.screenshot())
        except Exception:  # noqa: BLE001 -- no screenshot, no verdict; the shots will complain themselves
            return True
        return height > width

    if portrait():
        return True
    for rotation in dict.fromkeys([wanted, 1, 3, 0, 2]):
        adb.shell(f"wm user-rotation lock {rotation}", check=False)
        adb.shell(f"settings put system user_rotation {rotation}", check=False)
        time.sleep(2)
        if portrait():
            return True
    adb.shell(f"wm user-rotation lock {wanted}", check=False)  # not left on whatever the last attempt was (rotation 2 is upside down)
    adb.shell(f"settings put system user_rotation {wanted}", check=False)
    return False


LAUNCH_POLLS = 10  # how many times, and how far apart, to look for the app in the foreground after starting it
LAUNCH_POLL_SECONDS = 2
LAUNCH_ATTEMPTS = 3
FOCUS = re.compile(r"mCurrentFocus")
ERROR_DIALOG = re.compile(r"Application Error|Application Not Responding|isn't responding", re.I)
FATAL = re.compile(r"FATAL EXCEPTION|AndroidRuntime|Process: |ANR in |has died|Force finishing|Unable to start activity|UnsatisfiedLinkError|ClassNotFound|"
                   r"NoSuchMethod|SecurityException|Caused by:")


SETTLE_SECONDS = 60  # wall-clock budget for the launcher to answer after the settings above reconfigured it (adb calls included)
SETTLE_POLL_SECONDS = 2
ADB_PROBE_SECONDS = 15  # one adb call while settling: a hung launcher must not eat the budget
clock = time.monotonic
SETTLED_IN_A_ROW = 3
DIALOG_BUTTONS = ("wait", "close app", "ok")  # an "isn't responding" dialog: keep waiting first; otherwise get rid of the dialog


def error_dialog_button(nodes):
    """The button that dismisses a crash or "isn't responding" dialog on screen (preferring "Wait"), or None when no such dialog shows."""
    if not any(ERROR_DIALOG.search(n.text or n.desc or "") for n in nodes):
        return None
    for wanted in DIALOG_BUTTONS:
        for n in nodes:
            if wanted in n.labels():  # the label itself may not be marked clickable; tapping its centre presses the button
                return n
    return None


def dismiss_error_dialogs(adb, timeout=ADB_PROBE_SECONDS):
    """Taps away an error dialog if one shows (a launcher ANR on a slow emulator is the usual one). True when it tapped something."""
    xml = adb.dump(attempts=1, timeout=timeout)
    button = error_dialog_button(parse_nodes(xml)) if xml else None
    if button is None:
        return False
    adb.tap(*button.center)
    return True


def settle_system(adb, notes):
    """Goes Home (which also closes the popup the emulator runner's Menu key opens) and waits until the focused window is not an error dialog for a few
    polls in a row, tapping such dialogs away. Bounded by `SETTLE_SECONDS` of wall-clock time whatever the device does (every adb call here has a short
    timeout and a hung one only counts as a poll that didn't settle). Returns when it settled or ran out of time; the launch that follows copes with either."""
    deadline = clock() + SETTLE_SECONDS
    calm = 0
    try:
        adb.shell("input keyevent KEYCODE_HOME", timeout=ADB_PROBE_SECONDS, check=False)
    except subprocess.TimeoutExpired:
        notes.append("the Home key did not go through in time")
    while clock() < deadline:
        left = max(1, int(deadline - clock()))
        try:
            out = adb.shell("dumpsys window | grep mCurrentFocus", timeout=min(ADB_PROBE_SECONDS, left), check=False).stdout.decode("utf-8", errors="replace")
        except subprocess.TimeoutExpired:
            out = ""
        if ERROR_DIALOG.search(out) or not out.strip():
            calm = 0
            if dismiss_error_dialogs(adb, timeout=min(ADB_PROBE_SECONDS, max(1, int(deadline - clock())))):
                notes.append("tapped away an error dialog before launching")
        else:
            calm += 1
            if calm >= SETTLED_IN_A_ROW:
                return True
        time.sleep(SETTLE_POLL_SECONDS)
    notes.append("the system did not settle before launching")
    return False


def in_foreground(adb, package):
    """True when the window that has the focus *right now* (`mCurrentFocus`) is `package`'s own and not an error dialog of it. `mFocusedApp` is
    deliberately not read: it names the focused *activity*, which stays the app's while a crash or ANR dialog owns the window in front of it."""
    out = adb.shell("dumpsys window | grep mCurrentFocus", check=False).stdout.decode("utf-8", errors="replace")
    lines = [line for line in out.splitlines() if FOCUS.search(line) and package in line]
    return any(not ERROR_DIALOG.search(line) for line in lines)


def save_logcat(adb, debug_dir):
    """The device log of this run (the last 2000 lines of the main, system and crash buffers) next to the UI dumps, and the lines that look like why
    an app died. Returns those lines for the job log."""
    out = adb.run("logcat", "-d", "-v", "threadtime", "-b", "main,system,crash", "-t", "2000", timeout=60, check=False).stdout.decode("utf-8", errors="replace")
    with open(os.path.join(debug_dir, "logcat.txt"), "w", encoding="utf-8") as f:
        f.write(out)
    # The busy main buffer wraps within seconds on a CI emulator; the events buffer (process starts, ANRs, crashes, activity launches) lasts.
    events = adb.run("logcat", "-d", "-v", "threadtime", "-b", "events", "-t", "1500", timeout=60, check=False).stdout.decode("utf-8", errors="replace")
    with open(os.path.join(debug_dir, "events.txt"), "w", encoding="utf-8") as f:
        f.write(events)
    return [line.strip() for line in out.splitlines() if FATAL.search(line)][-15:]


def launch_app(adb, package, debug_dir):
    """Starts the app and waits for it to be the focused window, trying `am start` and then the launcher's own intent (`monkey`). Everything the
    attempts printed goes to debug/<device>/launch.txt; returns True when the app is up. An `am start` that fails prints an error but still exits 0,
    so its exit code says nothing: only the focused window does."""
    notes = []
    try:
        return _launch(adb, package, notes)
    except (subprocess.TimeoutExpired, RuntimeError) as e:  # a hung or failing adb call: the run fails below with its screenshot and log, not with a traceback
        notes.append(f"launching stopped: {type(e).__name__}: {str(e)[:300]}")
        return False
    finally:
        with open(os.path.join(debug_dir, "launch.txt"), "w", encoding="utf-8") as f:
            f.write("\n".join(notes))


def _launch(adb, package, notes):
    settle_system(adb, notes)
    for attempt in range(1, LAUNCH_ATTEMPTS + 1):
        if attempt > 1:
            dismiss_error_dialogs(adb)
        command = (f"am start -W -n {package}/{ACTIVITY}" if attempt == 1
                   else f"monkey -p {package} -c android.intent.category.LAUNCHER 1")
        result = adb.shell(command, timeout=120, check=False)
        output = (result.stdout + result.stderr).decode("utf-8", errors="replace").strip()
        notes.append(f"attempt {attempt}: {command}\n{output}\n")
        for _ in range(LAUNCH_POLLS):
            if in_foreground(adb, package):
                notes.append(f"attempt {attempt}: {package} is in the foreground\n")
                return True
            time.sleep(LAUNCH_POLL_SECONDS)
        notes.append(f"attempt {attempt}: {package} never reached the foreground\n")
    return False


def report_failure(adb, debug_dir, label):
    """Saves what the device can tell about a failed step: a screenshot and the log. Prints the log's worst lines so the job log says why."""
    try:
        with open(os.path.join(debug_dir, f"{label}-failed.png"), "wb") as f:
            f.write(adb.screenshot())
    except Exception as e:  # noqa: BLE001 -- diagnostics must never hide the real error
        print(f"(no screenshot of the failure: {e})")
    try:
        for line in save_logcat(adb, debug_dir):
            print(f"logcat: {line[:300]}")
    except Exception as e:  # noqa: BLE001
        print(f"(no device log: {e})")


def locate_strip(nodes):
    """Where the tabs are panned: ("bar", y) for the bottom bar, ("rail", x) for a wide screen's side rail, None when neither is on screen."""
    if not nodes:
        return None
    width, height = screen_size(nodes)
    bottom = [n for n in nodes if n.center[1] > height * 0.8]
    if bottom:
        return "bar", sorted(n.center[1] for n in bottom)[len(bottom) // 2], width, height
    rail = [n for n in nodes if n.center[0] < width * 0.2 and n.center[1] > height * 0.1]
    if rail:
        return "rail", sorted(n.center[0] for n in rail)[len(rail) // 2], width, height
    return None


def pan(adb, strip, forward):
    """Pans the tab strip toward its later tabs (forward) or back toward Home."""
    kind, at, width, height = strip
    a, b = (0.8, 0.2) if forward else (0.2, 0.8)
    if kind == "bar":
        adb.swipe(int(width * a), at, int(width * b), at)
    else:
        adb.swipe(at, int(height * (a - 0.1)), at, int(height * (b - 0.1)))


def visible_labels(nodes):
    """The labels in the tab strip right now, for a message that says what was there instead."""
    strip = locate_strip(nodes)
    if not strip:
        return []
    width, height = strip[2], strip[3]
    near = [n for n in nodes if (n.center[1] > height * 0.8 if strip[0] == "bar" else n.center[0] < width * 0.2)]
    shown = sorted({(n.text or n.desc).split(",")[0].strip() for n in near if (n.text or n.desc)})
    pages = sorted({n.rid[len(TAB_ID):] for n in near if n.rid.startswith(TAB_ID)})
    return shown + [f"page:{p}" for p in pages]


def find_with_scroll(adb, pages, titles, timeout, debug_dir, label, strip_state):
    """Polls the screen for a tab (by target page, else by title) until `timeout`, panning the tab strip sideways when it isn't in view. `strip_state["offset"]` is how far the strip
    has been panned by earlier calls: each search starts by panning back to Home, and a search that gives up pans back what it moved, so one
    missing tab never leaves the strip somewhere the next search can't see Home. Returns (node or None, the labels last seen in the strip)."""
    started = time.time()
    deadline = started + timeout
    scrolls = 0
    seen = []
    while True:
        xml = adb.dump()
        if xml:
            with open(os.path.join(debug_dir, f"{label}.xml"), "w", encoding="utf-8") as f:
                f.write(xml)
            nodes = parse_nodes(xml)
            seen = visible_labels(nodes) or seen
            strip = locate_strip(nodes) if nodes else None
            if strip and strip_state["offset"] > 0:
                for _ in range(strip_state["offset"] + 1):
                    pan(adb, strip, forward=False)
                strip_state["offset"] = 0
                time.sleep(1)
                continue
            node = pick(nodes, pages, titles)
            if node:
                strip_state["offset"] += scrolls
                return node, seen
            # Other tabs of the strip are in view but this one is off to the side: pan the strip and look again.
            if strip and scrolls < 4 and time.time() > started + 4:
                pan(adb, strip, forward=True)
                scrolls += 1
                time.sleep(1)
                continue
        if time.time() > deadline:
            if scrolls and xml and nodes and (strip := locate_strip(nodes)):
                for _ in range(scrolls + 1):
                    pan(adb, strip, forward=False)
            return None, seen
        time.sleep(2)


def set_demo(adb, package, on):
    """Turns the app's demo accounts on or off for its next start, by creating or removing the marker file in its private files directory (what
    `run-as` can do to a debuggable build only). True when the command went through."""
    command = (f"run-as {package} sh -c 'mkdir -p files && touch files/{DEMO_MARKER}'" if on else f"run-as {package} rm -f files/{DEMO_MARKER}")
    try:
        result = adb.shell(command, timeout=30, check=False)
    except subprocess.TimeoutExpired:
        return False
    return result.returncode == 0


def capture_panel(adb, package, device, shot, label, raw_dir, debug_dir, settle):
    """A shot of an app-wide panel (`"panel": "accounts"`), taken with the demo accounts: restarts the app with the demo marker set, taps the Accounts
    button and waits for the panel to say it is showing demo accounts. Returns (png bytes, None), or (None, why) when it couldn't be taken -- an image
    that doesn't say "Demo" is never kept. The marker is always taken away again and the app stopped, so nothing later starts in demo mode."""
    if shot["panel"] != "accounts":
        return None, f"unknown panel {shot['panel']!r}"
    demo_dir = os.path.join(debug_dir, "demo")
    os.makedirs(demo_dir, exist_ok=True)
    try:
        if not set_demo(adb, package, True):
            return None, "the app's files can't be written with run-as (is this a debug build?)"
        adb.shell(f"am force-stop {package}", check=False)
        if not launch_app(adb, package, demo_dir):
            report_failure(adb, demo_dir, label)
            return None, "the app did not start in demo mode"
        ensure_portrait(adb, device["rotation"])
        button = None
        deadline = time.time() + 150
        while time.time() < deadline:
            xml = adb.dump()
            if xml:
                with open(os.path.join(demo_dir, f"{label}-button.xml"), "w", encoding="utf-8") as f:
                    f.write(xml)
                button = pick_accounts_button(parse_nodes(xml))
                if button:
                    break
            time.sleep(2)
        if button is None:
            return None, f"no Accounts button on screen; see debug/{device['dir']}/demo/{label}-button.xml"
        adb.tap(*button.center)
        time.sleep(settle)
        labeled = False
        for _ in range(8):
            xml = adb.dump(attempts=2)
            if xml:
                with open(os.path.join(demo_dir, f"{label}-panel.xml"), "w", encoding="utf-8") as f:
                    f.write(xml)
                if shows_demo_label(parse_nodes(xml)):
                    labeled = True
                    break
            time.sleep(2)
        if not labeled:
            return None, f"the panel never said \"Demo accounts\", so the image would pass for real ones; see debug/{device['dir']}/demo/{label}-panel.xml"
        return adb.screenshot(), None
    finally:
        set_demo(adb, package, False)
        adb.shell(f"am force-stop {package}", check=False)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--brand", required=True)
    ap.add_argument("--device", required=True, choices=sorted(storelib.DEVICES))
    ap.add_argument("--apk", required=True, help="the brand's debug APK")
    ap.add_argument("--out", required=True)
    ap.add_argument("--serial", help="adb serial (default: the only device)")
    args = ap.parse_args()

    adb = Adb(args.serial)
    adb.run("wait-for-device", timeout=300)
    # `hide_error_dialogs` is device-wide and outlives this script: on a real device (not a throwaway CI emulator) it would keep hiding other apps'
    # crash and "isn't responding" dialogs, so what it was is put back whichever way the run ends.
    previous = read_setting(adb, *HIDDEN_DIALOGS)
    try:
        return capture(args, adb)
    finally:
        restore_setting(adb, *HIDDEN_DIALOGS, previous)


def capture(args, adb):
    props = storelib.brand_properties(args.brand)
    package = props["applicationId"]
    listing = storelib.load_listing(args.brand)
    device = storelib.DEVICES[args.device]
    raw_dir = os.path.join(args.out, "raw", device["dir"])
    debug_dir = os.path.join(args.out, "debug", device["dir"])
    os.makedirs(raw_dir, exist_ok=True)
    os.makedirs(debug_dir, exist_ok=True)
    prepare_device(adb, device["rotation"], package)
    adb.run("install", "-r", "-g", args.apk, timeout=300)
    adb.shell(f"pm grant {package} android.permission.POST_NOTIFICATIONS", check=False)
    if not launch_app(adb, package, debug_dir):
        print(f"::error::{package} did not come up on the {args.device} emulator after {LAUNCH_ATTEMPTS} launch attempts; see debug/{device['dir']}/launch.txt "
              f"and logcat.txt (the lines below are the log's fatal ones)")
        report_failure(adb, debug_dir, "00-launch")
        return 1

    if not ensure_portrait(adb, device["rotation"]):
        # The templates are portrait: a landscape screenshot would be cropped, and a job that "passes" with such images is worse than one that fails.
        print(f"::error::the {args.device} emulator stays landscape whatever rotation is asked for, so its images would be cropped; see debug/{device['dir']}/00-portrait-failed.png")
        report_failure(adb, debug_dir, "00-portrait")
        return 1
    settle = float(listing.get("settle_seconds", 8))
    shots, skipped, first_lookup, strip_state = [], [], True, {"offset": 0}
    panel_shots = []
    for index, shot in enumerate(listing["shots"], start=1):
        if shot.get("panel"):
            panel_shots.append((index, shot))  # taken last, with the demo accounts: the other shots are of the live server as it is
            continue
        label = f"{index:02d}-{shot['id']}"
        pages = [shot["page"]] if isinstance(shot.get("page"), str) else list(shot.get("page") or [])
        titles = shot["tab"] if shot.get("tab") else ["Home"]
        wanted = " / ".join(pages or titles)
        # The first look waits for the app to start and its server's branding (the tabs) to arrive; later ones only for a tab to scroll into view.
        node, seen = find_with_scroll(adb, pages, titles, 150 if first_lookup else 12, debug_dir, label, strip_state)
        first_lookup = False
        if node is None:
            message = (f"{label}: no {wanted} tab on screen ({package}); the tab bar showed: {', '.join(seen) or 'nothing'}. "
                       f"Tabs are found by the page they open (\"page\" in store/listing.json), so the server may simply not have one. See debug/{device['dir']}/{label}.xml")
            if shot.get("optional"):
                print(f"::warning::{message}")
                skipped.append(shot["id"])
                continue
            print(f"::error::{message}")
            report_failure(adb, debug_dir, label)
            return 1
        adb.tap(*node.center)
        time.sleep(settle)
        png = adb.screenshot()
        width, height = storelib.png_size(png)
        if height <= width:
            print(f"::error::{label}: the screenshot is landscape ({width}x{height}) on the {args.device} emulator; the portrait templates would crop it. "
                  f"See debug/{device['dir']}/{label}-failed.png")
            with open(os.path.join(debug_dir, f"{label}-failed.png"), "wb") as f:
                f.write(png)
            return 1
        path = os.path.join(raw_dir, f"{shot['id']}.png")
        with open(path, "wb") as f:
            f.write(png)
        shots.append({"id": shot["id"], "file": f"{shot['id']}.png", "at": index, "headline": shot["headline"], "body": shot["body"]})
        print(f"{label}: {width}x{height}")

    for index, shot in panel_shots:
        label = f"{index:02d}-{shot['id']}"
        png, why = capture_panel(adb, package, device, shot, label, raw_dir, debug_dir, settle)
        if png is None:
            message = f"{label}: not captured ({package}): {why}"
            if shot.get("optional"):
                print(f"::warning::{message}")
                skipped.append(shot["id"])
                continue
            print(f"::error::{message}")
            report_failure(adb, debug_dir, label)
            return 1
        width, height = storelib.png_size(png)
        if height <= width:
            print(f"::error::{label}: the screenshot is landscape ({width}x{height}) on the {args.device} emulator; the portrait templates would crop it.")
            return 1
        with open(os.path.join(raw_dir, f"{shot['id']}.png"), "wb") as f:
            f.write(png)
        shots.append({"id": shot["id"], "file": f"{shot['id']}.png", "at": index, "headline": shot["headline"], "body": shot["body"]})
        print(f"{label}: {width}x{height} (demo accounts)")

    # The images go in the listing's order, whichever order they were taken in.
    shots.sort(key=lambda s: s["at"])
    for position, entry in enumerate(shots, start=1):
        entry["order"] = position
        del entry["at"]

    with open(os.path.join(raw_dir, "manifest.json"), "w", encoding="utf-8") as f:
        json.dump({"brand": args.brand, "device": args.device, "shots": shots, "skipped": skipped}, f, indent=2)
    need = int(listing.get("min_shots", 2))
    if len(shots) < need:
        print(f"::error::Only {len(shots)} screenshot(s) taken on {args.device}; Play needs at least {need}")
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
