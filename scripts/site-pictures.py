#!/usr/bin/env python3
"""Embr's pictures on midgarcorp.cc/embr, from the captures of the App Store panels.

Every picture is one English capture in its real device frame (`frames`) on a clear ground, at the size the page lays out:
an iPhone 735x1500 or on its side, an iPad 1100x1435. The iPhone Duo's is the open phone in book pose with the closed one before it, in the
size they have to each other. The narrower copies the site cites are made anew with each picture; its build writes their
list and the revisions.

Usage:  scripts/site-pictures.py [NAME ...]        writes web/midgarcorp/public/{screenshots/embr/web-NAME,duo/embr}.webp
        scripts/site-pictures.py readme            writes docs/screenshots/embr.webp, the English Header, for README.md
"""
import importlib.util
import sys
from pathlib import Path

from PIL import Image

APP = Path(__file__).resolve().parent.parent
SITE = APP.parent.parent / "web" / "midgarcorp" / "public"
EDGE = 8
CANVASES = {"iphone": (735, 1500), "ipad": (1100, 1435)}
PICTURES = {"subtitles": ("iphone", "subtitles"), "readaloud": ("iphone", "readaloud"), "said": ("iphone", "again"),
            "emotes": ("iphone", "emotes"), "chats": ("iphone", "chats"), "fullscreen": ("iphone", "fullscreen-glass"),
            "hearth": ("iphone", "hearth"), "usercard": ("iphone", "usercard"),
            "mentions": ("iphone", "site-mentions"), "inchat": ("iphone", "site-chatters"),
            "moderate": ("iphone", "site-moderation"),
            "styles": ("iphone", "styles"), "library": ("iphone", "library"), "supporter": ("iphone", "supporter"),
            "ipad-said": ("ipad", "again"), "ipad-chats": ("ipad", "styles"), "ipad-hearth": ("ipad", "hearth")}
DUO = "duo"
DUO_SIZE = 1824, 1772
NARROW = {"iphone": (480,), "ipad": (480, 960), DUO: (880,)}
README = "readme"
README_SIZE = 1600, 686


def composer():
    """The store panels' script, whose frames and captures these pictures share."""
    spec = importlib.util.spec_from_file_location("store_panels", APP / "scripts" / "store-panels.py")
    module = importlib.util.module_from_spec(spec)
    sys.modules["store_panels"] = module
    spec.loader.exec_module(module)
    return module


def device(panels, kind, shot):
    """A capture in its frame, cut to the device."""
    image = panels.framed(panels.raw_for(kind, "en", shot), kind, "en", shot, panels.FRAME_COLORS[kind]).convert("RGBA")
    return image.crop(image.getchannel("A").getbbox())


def standing(panels, kind, shot):
    """A device in the middle of the canvas the page has for its kind."""
    image, (width, height) = device(panels, kind, shot), CANVASES[kind]
    if image.width > image.height:
        width, height = height, width
    scale = min((width - 2 * EDGE) / image.width, (height - 2 * EDGE) / image.height)
    image = image.resize((round(image.width * scale), round(image.height * scale)), Image.LANCZOS)
    canvas = Image.new("RGBA", (width, height), (0, 0, 0, 0))
    canvas.alpha_composite(image, ((width - image.width) // 2, (height - image.height) // 2))
    return canvas


def both_displays(panels):
    """The open iPhone Duo with the closed one before it, over the part of the page where it has least to show."""
    opened, closed = device(panels, "duo", "subtitles__book-landscape"), device(panels, "duo", "subtitles__outer-portrait")
    width, height = DUO_SIZE
    opened = opened.resize((width, round(opened.height * width / opened.width)), Image.LANCZOS)
    tall = height - round(opened.height * 0.46)
    closed = closed.resize((round(closed.width * tall / closed.height), tall), Image.LANCZOS)
    canvas = Image.new("RGBA", DUO_SIZE, (0, 0, 0, 0))
    canvas.alpha_composite(opened, (0, 0))
    canvas.alpha_composite(closed, (0, height - tall))
    return canvas


def save(image, target, widths):
    """Writes a picture and its narrower copies beside it, a wide one's as wide as an iPad's."""
    image.save(target, quality=88, method=6)
    for width in widths:
        copy = image.resize((width, round(image.height * width / image.width)), Image.LANCZOS)
        copy.save(target.with_name(f"{target.stem}@{width}.webp"), quality=86, method=6)
    print(f"{target.relative_to(APP.parent.parent)} {image.width}x{image.height} {target.stat().st_size // 1024} KB")


def main():
    panels = composer()
    for name in sys.argv[1:] or [*PICTURES, DUO, README]:
        if name == README:
            save(panels.header("en-US").resize(README_SIZE, Image.LANCZOS), APP / "docs" / "screenshots" / "embr.webp", ())
        elif name == DUO:
            save(both_displays(panels), SITE / "duo" / "embr.webp", NARROW[DUO])
        else:
            save(standing(panels, *PICTURES[name]), SITE / "screenshots" / "embr" / f"web-{name}.webp", NARROW["ipad" if name == "fullscreen" else PICTURES[name][0]])


if __name__ == "__main__":
    main()
