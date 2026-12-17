#!/usr/bin/env python3
"""Turns capture.py's raw screenshots into the finished Play Store images for one brand:

    compose.py --brand bullcity --out build/store

reads <out>/raw/<device>/ and writes <out>/play/:
    phone/ tablet-7/ tablet-10/   NN-<shot>.png   the screenshots, each in store/screenshot.html (headline + text + the device-framed screen)
    feature-graphic.png           1024 x 500, from store/feature-graphic.html
    icon-512.png                  the 512 x 512 high-res icon, from the brand's icon.png
    manifest.json                 every file with its size

The brand's color is read from its server's top bar in the first phone screenshot (or "primary" in store/<brand>.json). HTML is rendered by headless
Chrome (CHROME, or google-chrome/chromium on PATH -- the GitHub runners have it); Pillow flattens the result to the opaque RGB Play wants.
Everything is checked against Play's limits (sides 320-3840 px, long side at most twice the short, a file under 8 MB) and the run fails when an
image isn't acceptable.
"""
import argparse
import base64
import colorsys
import html
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile

import storelib

try:
    from PIL import Image
except ImportError:
    sys.exit("compose.py needs Pillow: pip install pillow")

MAX_BYTES = 8 * 1024 * 1024  # Play: screenshots up to 8 MB
FEATURE = (1024, 500)


def find_chrome():
    candidates = [os.environ.get("CHROME")] + [shutil.which(n) for n in ("google-chrome", "google-chrome-stable", "chromium", "chromium-browser", "chrome")]
    for c in candidates:
        if c and os.path.exists(c):
            return c
    sys.exit("No Chrome found: set CHROME, or install google-chrome/chromium")


def data_uri(path):
    with open(path, "rb") as f:
        return "data:image/png;base64," + base64.b64encode(f.read()).decode("ascii")


def hexcolor(rgb):
    return "#%02x%02x%02x" % tuple(int(round(c)) for c in rgb)


def shade(rgb, lightness_delta):
    h, l, s = colorsys.rgb_to_hls(*(c / 255 for c in rgb))
    return tuple(c * 255 for c in colorsys.hls_to_rgb(h, min(1, max(0, l + lightness_delta)), s))


def luminance(rgb):
    def lin(c):
        c /= 255
        return c / 12.92 if c <= 0.03928 else ((c + 0.055) / 1.055) ** 2.4
    r, g, b = (lin(c) for c in rgb)
    return 0.2126 * r + 0.7152 * g + 0.0722 * b


def palette(rgb):
    """The brand color, a lighter and a darker shade for the gradient, and white or near-black text, whichever reads better on it."""
    on = (255, 255, 255) if luminance(rgb) < 0.4 else (20, 20, 24)
    return {"primary": hexcolor(rgb), "primary_light": hexcolor(shade(rgb, 0.08)), "primary_dark": hexcolor(shade(rgb, -0.14)), "on_primary": hexcolor(on)}


def sample_primary(png_path):
    """The server's primary color: the app draws its top bar edge to edge, so the corners of the very first pixel row are that bar."""
    with Image.open(png_path) as im:
        im = im.convert("RGB")
        w, _ = im.size
        pixels = [im.getpixel((x, 1)) for x in (2, 6, w - 7, w - 3)]
    return tuple(sorted(p[i] for p in pixels)[len(pixels) // 2] for i in range(3))  # the median of each channel


def fill(template, values):
    def sub(match):
        key = match.group(1)
        if key not in values:
            raise KeyError(f"template wants {{{{{key}}}}}")
        return str(values[key])
    return re.sub(r"\{\{(\w+)\}\}", sub, template)


def render(chrome, html_text, width, height, out_path):
    """HTML -> an opaque RGB image of exactly width x height, saved as PNG at out_path."""
    with tempfile.TemporaryDirectory() as tmp:
        page = os.path.join(tmp, "page.html")
        shot = os.path.join(tmp, "shot.png")
        with open(page, "w", encoding="utf-8") as f:
            f.write(html_text)
        subprocess.run(
            [chrome, "--headless=new", "--no-sandbox", "--disable-gpu", "--hide-scrollbars", "--force-device-scale-factor=1",
             "--disable-dev-shm-usage", "--no-first-run", "--user-data-dir=" + os.path.join(tmp, "profile"), f"--window-size={width},{height}",
             "--virtual-time-budget=5000", f"--screenshot={shot}", "file://" + page],
            check=True, capture_output=True, timeout=120,
        )
        with Image.open(shot) as im:
            if im.size != (width, height):
                # Headless Chrome occasionally adds or loses a few rows of window chrome; the page is exactly width x height, so crop to it.
                if im.size[0] < width or im.size[1] < height:
                    raise SystemExit(f"Chrome drew {im.size[0]}x{im.size[1]}, smaller than the {width}x{height} asked for")
                im = im.crop((0, 0, width, height))
            im.convert("RGB").save(out_path, "PNG", optimize=True)


def check_play(path, label):
    with Image.open(path) as im:
        w, h = im.size
    if not (storelib.PLAY_MIN_SIDE <= min(w, h) and max(w, h) <= storelib.PLAY_MAX_SIDE) or max(w, h) > 2 * min(w, h):
        raise SystemExit(f"{label}: {w}x{h} is outside Play's limits (320-3840 px a side, long side at most twice the short)")
    size = os.path.getsize(path)
    if size > MAX_BYTES:
        raise SystemExit(f"{label}: {size} bytes is over Play's 8 MB limit")
    return w, h, size


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--brand", required=True)
    ap.add_argument("--out", required=True, help="the directory capture.py wrote to")
    args = ap.parse_args()

    listing = storelib.load_listing(args.brand)
    chrome = find_chrome()
    play = os.path.join(args.out, "play")
    shutil.rmtree(play, ignore_errors=True)
    os.makedirs(play)
    with open(os.path.join(storelib.STORE_DIR, "screenshot.html"), encoding="utf-8") as f:
        shot_template = f.read()
    with open(os.path.join(storelib.STORE_DIR, "feature-graphic.html"), encoding="utf-8") as f:
        feature_template = f.read()

    raw_root = os.path.join(args.out, "raw")
    manifests = {}
    for name, device in storelib.DEVICES.items():
        path = os.path.join(raw_root, device["dir"], "manifest.json")
        if os.path.isfile(path):
            with open(path, encoding="utf-8") as f:
                manifests[name] = json.load(f)
    if "phone" not in manifests:
        sys.exit(f"No phone screenshots in {raw_root}: nothing to compose (did capture.py run?)")

    first_shot = os.path.join(raw_root, storelib.DEVICES["phone"]["dir"], manifests["phone"]["shots"][0]["file"])
    primary = listing.get("primary")
    rgb = tuple(int(primary.lstrip("#")[i:i + 2], 16) for i in (0, 2, 4)) if primary else sample_primary(first_shot)
    colors = palette(rgb)
    print(f"brand color {colors['primary']} ({'from the listing' if primary else 'sampled from the app'})")

    produced = []
    for name, manifest in manifests.items():
        device = storelib.DEVICES[name]
        width, height = device["frame"]
        out_dir = os.path.join(play, device["dir"])
        os.makedirs(out_dir)
        for shot in manifest["shots"]:
            values = dict(colors, unit=width / 100, width=width, height=height, headline=html.escape(shot["headline"]), body=html.escape(shot["body"]),
                          screenshot=data_uri(os.path.join(raw_root, device["dir"], shot["file"])))
            target = os.path.join(out_dir, f"{shot['order']:02d}-{shot['id']}.png")
            render(chrome, fill(shot_template, values), width, height, target)
            w, h, size = check_play(target, os.path.relpath(target, play))
            produced.append({"file": os.path.relpath(target, play), "width": w, "height": h, "bytes": size})
            print(f"{os.path.relpath(target, play)}  {w}x{h}")

    # The feature graphic: the logo (the brand's own logo.png when it has one), name and tagline, with the phone's Home screen peeking in.
    brand_dir = os.path.join(storelib.BRANDS_DIR, args.brand)
    logo = os.path.join(brand_dir, "logo.png")
    if not os.path.isfile(logo):
        logo = os.path.join(brand_dir, "icon.png")
    width, height = FEATURE
    values = dict(colors, unit=width / 100, width=width, height=height, app=html.escape(listing["app"]), tagline=html.escape(listing["tagline"]),
                  logo=data_uri(os.path.realpath(logo)), screenshot=data_uri(first_shot), phone_display="block")
    target = os.path.join(play, "feature-graphic.png")
    render(chrome, fill(feature_template, values), width, height, target)
    produced.append({"file": "feature-graphic.png", "width": width, "height": height, "bytes": os.path.getsize(target)})
    if os.path.getsize(target) > 15 * 1024 * 1024:
        sys.exit("feature-graphic.png is over Play's 15 MB limit")

    # The 512 x 512 icon: a 32-bit PNG under 1 MB, the full square (Play rounds the corners itself).
    with Image.open(os.path.realpath(os.path.join(brand_dir, "icon.png"))) as icon:
        icon = icon.convert("RGBA").resize((512, 512), Image.LANCZOS)
        target = os.path.join(play, "icon-512.png")
        icon.save(target, "PNG", optimize=True)
    if os.path.getsize(target) > 1024 * 1024:
        sys.exit("icon-512.png is over Play's 1 MB limit")
    produced.append({"file": "icon-512.png", "width": 512, "height": 512, "bytes": os.path.getsize(target)})

    with open(os.path.join(play, "manifest.json"), "w", encoding="utf-8") as f:
        json.dump({"brand": args.brand, "color": colors["primary"], "files": produced, "skipped": {n: m["skipped"] for n, m in manifests.items() if m["skipped"]}}, f, indent=2)
    print(f"{len(produced)} images in {play}")


if __name__ == "__main__":
    main()
