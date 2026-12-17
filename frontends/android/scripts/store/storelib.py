"""Shared by capture.py and compose.py: the device table, the brand's listing text, and small PNG helpers (standard library only)."""
import json
import os
import re
import struct

ANDROID_DIR = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
STORE_DIR = os.path.join(ANDROID_DIR, "store")
BRANDS_DIR = os.path.join(ANDROID_DIR, "brands")

# One entry per set of Play Console screenshots. `rotation` is the emulator's user rotation that makes the screen portrait (a tablet whose
# natural orientation is landscape needs 1); `frame` is the size of the finished image: portrait, 16:10 or 16:9, every side within Play's
# 320-3840 px and the long side at most twice the short one. `dir` is the folder it goes in (and what Play Console calls it).
DEVICES = {
    "phone": {"profile": "pixel_6", "rotation": 0, "frame": (1080, 1920), "dir": "phone"},
    "tablet7": {"profile": "Nexus 7", "rotation": 0, "frame": (1200, 1920), "dir": "tablet-7"},
    "tablet10": {"profile": "pixel_tablet", "rotation": 1, "frame": (1600, 2560), "dir": "tablet-10"},
}

PLAY_MIN_SIDE, PLAY_MAX_SIDE = 320, 3840


def read_properties(path):
    props = {}
    with open(path, encoding="utf-8") as f:
        for line in f:
            line = line.strip()
            if line and not line.startswith("#") and "=" in line:
                key, value = line.split("=", 1)
                props[key.strip()] = value.strip()
    return props


def brand_properties(brand):
    path = os.path.join(BRANDS_DIR, brand, "brand.properties")
    if not os.path.isfile(path):
        raise SystemExit(f"No such brand: {path}")
    return read_properties(path)


def load_listing(brand):
    """store/listing.json, with the brand's store/<brand>.json laid over it; `{app}` in the text becomes the brand's appName."""
    with open(os.path.join(STORE_DIR, "listing.json"), encoding="utf-8") as f:
        listing = json.load(f)
    override = os.path.join(STORE_DIR, f"{brand}.json")
    if os.path.isfile(override):
        with open(override, encoding="utf-8") as f:
            listing.update(json.load(f))
    app = brand_properties(brand).get("appName", brand)
    listing["app"] = app

    def fill(value):
        if isinstance(value, str):
            return value.replace("{app}", app)
        if isinstance(value, list):
            return [fill(v) for v in value]
        if isinstance(value, dict):
            return {k: fill(v) for k, v in value.items()}
        return value

    listing = fill(listing)
    ids = [shot["id"] for shot in listing["shots"]]
    if len(set(ids)) != len(ids) or any(not re.fullmatch(r"[a-z0-9][a-z0-9-]*", i) for i in ids):
        raise SystemExit(f"Shot ids must be unique lower-case words (a-z, 0-9, -): {ids}")
    return listing


def png_size(data):
    """(width, height) of PNG bytes, or raise ValueError."""
    if data[:8] != b"\x89PNG\r\n\x1a\n" or data[12:16] != b"IHDR":
        raise ValueError("not a PNG")
    return struct.unpack(">II", data[16:24])
