#!/opt/homebrew/bin/python3
"""Compose Embr's App Store panels for iPhone, iPad and iPhone Duo in every listing language.

Each panel is a dark night with ember and violet light drifting across the whole set, so the panels
read as one continuous strip when the App Store scrolls them; a two-line headline whose second line
glows in Embr's ember gradient, a short line under it, and the capture in its real device frame
(drawn by the `frames` CLI). What a panel is about stands in big letters over the spot where the device
shows it, and what a streamer says in a speech bubble beside their camera. Embers rise through the night.

An iPhone Duo that was photographed half folded is shown half folded, in Apple's own book and laptop frames. On a
sideways panel the words stand in a column beside the device, so neither has to be small.

Raw captures come from scripts/capture-store-panels.py into marketing/raw/<device>/<ui>/<shot>.png,
one set per app language, each with the places of its parts in <shot>.json. Listing languages the app does
not speak have the pictures with subtitles in their own language and use the English captures for the rest,
all with their own captions. Captions live in marketing/captions.json as two title lines, the index of the
line that glows, and the line under it.

Output: store/shots/<device>/<locale>/NN-<panel>.png, opaque sRGB at the store sizes, which
`midgar shots embr --train ios` uploads; the Header and Search Results image goes to
store/creative/[<locale>/]{header-3840x1646,search-3840x2560}.png.

Usage:  scripts/store-panels.py [--device iphone|ipad|duo] [--locale ja] [--panel watch] [--out DIR]
"""
import argparse
import json
import re
import subprocess
import sys
import tempfile
from dataclasses import dataclass, replace
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = Path(__file__).resolve().parent.parent
CAPTIONS = ROOT / "marketing" / "captions.json"
RAW = ROOT / "marketing" / "raw"
FRAMED = ROOT / "marketing" / "framed"
SHOTS = ROOT / "store" / "shots"
CREATIVE = ROOT / "store" / "creative"
ICON = ROOT / "Resources" / "Assets.xcassets" / "AppIcon.appiconset" / "icon-1024.png"

LOCALES = ["en-US", "en-AU", "en-GB", "ar-SA", "de-DE", "es-ES", "es-MX", "fr-FR", "id", "it", "ja", "ko",
           "pl", "pt-BR", "ru", "th", "tr", "vi", "zh-Hans", "zh-Hant", "sv", "da", "no", "fi"]
UI_LANGUAGE = {"de-DE": "de", "es-ES": "es", "es-MX": "es", "fr-FR": "fr", "it": "it", "ja": "ja", "ko": "ko",
               "pl": "pl", "pt-BR": "pt-BR", "zh-Hans": "zh-Hans", "zh-Hant": "zh-Hant", "sv": "sv", "da": "da",
               "no": "nb", "fi": "fi", "ar-SA": "ar", "id": "id", "ru": "ru", "th": "th", "tr": "tr", "vi": "vi"}

NIGHT_TOP = np.array([14, 9, 24], dtype=np.float32)
NIGHT_BOTTOM = np.array([6, 4, 11], dtype=np.float32)
EMBER = [(0.0, (255, 138, 61)), (0.5, (255, 79, 135)), (1.0, (176, 112, 255))]
VIOLET = (145, 71, 255)
ORANGE = (255, 106, 42)
MAGENTA = (232, 62, 140)

SF = "/System/Library/Fonts/SFNS.ttf"
FONTS = {
    "ja": (("/System/Library/Fonts/ヒラギノ角ゴシック W8.ttc", 0), ("/System/Library/Fonts/ヒラギノ角ゴシック W5.ttc", 0)),
    "ko": (("/System/Library/Fonts/AppleSDGothicNeo.ttc", 16), ("/System/Library/Fonts/AppleSDGothicNeo.ttc", 2)),
    "zh-Hans": (("/System/Library/Fonts/Hiragino Sans GB.ttc", 2), ("/System/Library/Fonts/Hiragino Sans GB.ttc", 0)),
    "zh-Hant": (("/System/Library/Fonts/STHeiti Medium.ttc", 0), ("/System/Library/Fonts/STHeiti Medium.ttc", 0)),
    "th": (("/System/Library/Fonts/Supplemental/SukhumvitSet.ttc", 5), ("/System/Library/Fonts/Supplemental/SukhumvitSet.ttc", 2)),
    "ar-SA": (("/System/Library/Fonts/Supplemental/Arial Bold.ttf", 0), ("/System/Library/Fonts/Supplemental/Arial.ttf", 0)),
}


@dataclass
class Part:
    """A part of the screen in big letters over the spot where the device shows it: a `place` the capture names, or a
    `box` in its pixels, cut out of `shot` where that has it larger, `inset` points inside its edges. It takes `width`
    of the canvas at most and is `grown` at most, `line` cuts a chat message to its card and its last word, and
    `stands` sets it on the foot of what it covers instead of in its middle."""

    place: str = ""
    box: tuple = ()
    shot: str = ""
    width: float = 0.93
    radius: int = 40
    inset: int = 0
    grown: float = 1.25
    line: bool = False
    stands: bool = False


@dataclass
class Speech:
    """What the streamer says, in a speech bubble beside their `camera`, a box in the capture's pixels."""

    camera: tuple
    size: int


@dataclass
class Panel:
    """One store panel: the capture it shows, how the device sits, and what stands over it. `shot` is one capture, or the
    several a stack or a pair shows; `drop` is the room between the text and the device as a share of the canvas.

    The layouts: `portrait` hangs the device under the text and off the foot of the panel, `beside` sets the text in a
    column next to a whole device, `table` stands a device in laptop pose on a table under the text, `wide` writes the
    headline in one line over a sideways device, `stack` shows three sideways phones, and `pair` a closed iPhone Duo
    before the open one."""

    key: str
    shot: "str | tuple"
    layout: str = "portrait"
    parts: tuple = ()
    speech: "Speech | None" = None
    brand: bool = False
    canvas: "Canvas | None" = None
    device_width: float = 0
    drop: float = 0.035


@dataclass
class Canvas:
    width: int
    height: int
    margin: int
    title_size: int
    sub_size: int
    title_top: int
    device_width: float
    landscape_width: float = 0.94
    column: float = 0.312


IPHONE = Canvas(1320, 2868, 64, 166, 56, 200, 0.84)
IPAD = Canvas(2064, 2752, 100, 196, 66, 210, 0.80)
HEADER = Canvas(3840, 1646, 0, 0, 0, 0, 0)
SEARCH = Canvas(3840, 2560, 190, 440, 100, 210, 0.42, column=0.44)

PHONE_CAMERA = Speech((39, 340, 303, 540), 62)
IPAD_CAMERA = Speech((45, 308, 459, 620), 84)
DUO_BOOK_CAMERA = (30, 408, 303, 614)
SUBTITLE = Part("subtitle", shot="subtitles-large", inset=3, stands=True)
PILL = Part("news", shot="readaloud-large", radius=66)
MESSAGE = Part("message", shot="readaloud-large", radius=36, line=True)

IPHONE_PANELS = [
    Panel("subtitles", "subtitles", parts=(SUBTITLE,), speech=PHONE_CAMERA, brand=True),
    Panel("readaloud", "readaloud", parts=(PILL, MESSAGE)),
    Panel("emotes", "emotes", parts=(Part(box=(0, 1850, 1320, 330), width=0.95, radius=50),)),
    Panel("again", "again"),
    Panel("hearth", "hearth"),
    Panel("fullscreen", ("fullscreen-glass", "fullscreen-page", "fullscreen-band"), layout="stack"),
    Panel("styles", "styles"),
    Panel("library", "library"),
    Panel("audio", "audio", parts=(Part(box=(0, 345, 1320, 175), width=0.97, radius=50),)),
    Panel("supporter", "supporter", drop=0.07),
]

IPAD_PANELS = [
    Panel("subtitles", "subtitles", parts=(SUBTITLE,), speech=IPAD_CAMERA, brand=True),
    Panel("readaloud", "readaloud", parts=(PILL, replace(MESSAGE, grown=1.6)), device_width=0.74),
    Panel("emotes", "emotes", parts=(Part(box=(0, 1905, 1210, 240), radius=50),)),
    Panel("again", "again"),
    Panel("styles", "styles"),
    Panel("hearth", "hearth"),
    Panel("library", "library"),
    Panel("sidebyside", "chats"),
    Panel("audio", "audio"),
    Panel("supporter", "supporter", drop=0.07),
]

DUO_INNER_LANDSCAPE = Canvas(2853, 2007, 116, 196, 64, 110, 0.80, landscape_width=0.648)
DUO_INNER_PORTRAIT = Canvas(2007, 2853, 90, 210, 72, 210, 0.86)
DUO_OUTER_PORTRAIT = Canvas(1398, 2034, 60, 136, 48, 140, 0.80)
DUO_OUTER_LANDSCAPE = Canvas(2034, 1398, 80, 124, 46, 84, 0.80, landscape_width=0.79)


def in_pose(part, pose, **changes):
    """A part cut out of the capture a Duo took in this pose."""
    return replace(part, shot=f"{part.shot}__{pose}", **changes)


DUO_PANELS = [
    Panel("subtitles", "subtitles__book-landscape", layout="beside", canvas=DUO_INNER_LANDSCAPE, brand=True,
          parts=(in_pose(SUBTITLE, "book-landscape", width=0.27),), speech=Speech(DUO_BOOK_CAMERA, 60)),
    Panel("readaloud", "readaloud__laptop-portrait", layout="table", canvas=DUO_INNER_PORTRAIT, device_width=0.975,
          parts=(in_pose(PILL, "laptop-portrait"), in_pose(MESSAGE, "laptop-portrait", grown=1.5))),
    Panel("again", "again__book-landscape", layout="beside", canvas=DUO_INNER_LANDSCAPE),
    Panel("hearth", "hearth__laptop-portrait", layout="table", canvas=DUO_INNER_PORTRAIT, device_width=0.975),
    Panel("styles", "styles__book-landscape", layout="beside", canvas=DUO_INNER_LANDSCAPE),
    Panel("emotes", "emotes__inner-portrait", canvas=DUO_INNER_PORTRAIT, parts=(Part(box=(0, 1568, 1800, 332), width=0.95, radius=50),)),
    Panel("unfold", ("subtitles__book-landscape", "subtitles__outer-portrait"), layout="pair", canvas=DUO_OUTER_PORTRAIT),
    Panel("library", "library__outer-portrait", canvas=DUO_OUTER_PORTRAIT),
    Panel("fullscreen", "fullscreen-glass__outer-landscape", layout="wide", canvas=DUO_OUTER_LANDSCAPE),
    Panel("supporter", "supporter__outer-portrait", canvas=DUO_OUTER_PORTRAIT, device_width=0.92, drop=0.07),
]

FOLDED = {"book-landscape": "iPhone Duo Book Pose", "laptop-portrait": "iPhone Duo Laptop Pose"}
FOLDED_SIZES = {"book-landscape": (2853, 2007), "laptop-portrait": (2007, 2853)}
FRAME_COLORS = {"iphone": "Black", "ipad": "default", "duo": "Night Sky"}


def captions():
    with open(CAPTIONS, encoding="utf-8") as handle:
        return json.load(handle)


def for_device(caption, device):
    """A caption names the iPhone, which every language keeps in Latin letters; on iPad panels it names the iPad."""
    if device != "ipad":
        return caption
    return {**caption, "sub": caption["sub"].replace("iPhone", "iPad")}


def caption_for(locale, key, table):
    """The panel's caption in the locale, falling back to English for a locale not translated yet."""
    entry = table.get(locale, {}).get(key) or table["en-US"][key]
    return entry


def fonts(locale, title_size, sub_size):
    """The headline and body faces for a locale: SF Pro for Latin and Cyrillic scripts, the system's own
    faces for Japanese, Korean, Chinese and Thai, and Arial for Arabic, the one face on the system that also
    carries the Latin names (iPhone, 7TV) an Arabic caption keeps."""
    if locale in FONTS:
        (title_path, title_face), (sub_path, sub_face) = FONTS[locale]
        return load(title_path, title_face, title_size), load(sub_path, sub_face, sub_size)
    title = ImageFont.truetype(SF, title_size, layout_engine=ImageFont.Layout.RAQM)
    title.set_variation_by_axes([100, 96, 400, 860])
    sub = ImageFont.truetype(SF, sub_size, layout_engine=ImageFont.Layout.RAQM)
    sub.set_variation_by_axes([100, 28, 400, 520])
    return title, sub


def load(path, face, size):
    if isinstance(face, str):
        font = ImageFont.truetype(path, size, layout_engine=ImageFont.Layout.RAQM)
        font.set_variation_by_name(face)
        return font
    return ImageFont.truetype(path, size, index=face, layout_engine=ImageFont.Layout.RAQM)


def strip_glows(count, width, height):
    """Light that drifts across the whole strip of panels, so neighbours share their glows at the seams."""
    lights = []
    colors = [VIOLET, ORANGE, MAGENTA, VIOLET, ORANGE]
    for index in range(count * 2 + 2):
        x = (index - 0.5) * width * 0.52
        y = height * (0.16 if index % 2 == 0 else 0.62) + (index % 3) * height * 0.07
        radius = width * (0.62 if index % 2 == 0 else 0.78)
        strength = 0.55 if index % 2 == 0 else 0.42
        lights.append((x, y, radius, colors[index % len(colors)], strength))
    return lights


def background(canvas, index, lights, seed):
    """The panel's slice of the night strip: a vertical gradient, the glows that reach it, and fine grain."""
    width, height = canvas.width, canvas.height
    scale = 4
    small_w, small_h = width // scale, height // scale
    ys, xs = np.mgrid[0:small_h, 0:small_w].astype(np.float32)
    xs = xs * scale + index * width
    ys = ys * scale
    t = (ys / height)[..., None]
    image = NIGHT_TOP * (1 - t) + NIGHT_BOTTOM * t
    for gx, gy, radius, color, strength in lights:
        d2 = ((xs - gx) ** 2 + (ys - gy) ** 2) / (radius * radius)
        falloff = np.exp(-d2 * 2.2)[..., None]
        image = image + np.array(color, dtype=np.float32) * strength * falloff * 0.55
    image = np.clip(image, 0, 255).astype(np.uint8)
    picture = Image.fromarray(image, "RGB").resize((width, height), Image.BICUBIC)
    rng = np.random.default_rng(seed)
    grain = rng.normal(0, 2.4, (height, width, 1)).astype(np.float32)
    noisy = np.clip(np.asarray(picture, dtype=np.float32) + grain, 0, 255).astype(np.uint8)
    return Image.fromarray(noisy, "RGB").convert("RGBA")


def embers(base, seed):
    """Sparks rising from the foot of the panel, small and mostly low, each with a glow of its own."""
    rng = np.random.default_rng(seed)
    unit = min(base.size) / 1000
    glow = Image.new("RGBA", base.size, (0, 0, 0, 0))
    cores = Image.new("RGBA", base.size, (0, 0, 0, 0))
    halos, points = ImageDraw.Draw(glow), ImageDraw.Draw(cores)
    for _ in range(int(46 * base.width / base.height) + 26):
        x, y = rng.uniform(0, base.width), base.height * (1 - rng.beta(1.1, 2.0))
        size, warmth = unit * rng.uniform(0.9, 3.4), rng.uniform(0, 0.75)
        color = tuple(int(a * (1 - warmth) + b * warmth) for a, b in zip((255, 176, 92), (255, 96, 128)))
        strength = rng.uniform(0.25, 0.9) * (0.35 + 0.65 * y / base.height)
        halos.ellipse((x - size * 5, y - size * 5, x + size * 5, y + size * 5), fill=color + (int(90 * strength),))
        points.ellipse((x - size, y - size, x + size, y + size), fill=color + (int(235 * strength),))
    base.alpha_composite(glow.filter(ImageFilter.GaussianBlur(9 * unit)))
    base.alpha_composite(cores.filter(ImageFilter.GaussianBlur(0.8 * unit)))
    return base


def gradient_fill(size):
    """A horizontal ember gradient the size of one headline line."""
    width, height = size
    ramp = np.linspace(0, 1, max(width, 2), dtype=np.float32)
    row = np.zeros((len(ramp), 3), dtype=np.float32)
    for (start, a), (end, b) in zip(EMBER, EMBER[1:]):
        mask = (ramp >= start) & (ramp <= end)
        local = ((ramp[mask] - start) / (end - start))[:, None]
        row[mask] = np.array(a) * (1 - local) + np.array(b) * local
    block = np.repeat(row[None, :, :], max(height, 1), axis=0).astype(np.uint8)
    return Image.fromarray(block, "RGB")


def direction(locale):
    """Which way a caption's line runs. Said outright, because an Arabic line that opens with a Latin name is otherwise
    taken for one that runs from left to right."""
    return "rtl" if locale == "ar-SA" else None


def thickening(font):
    """How far a headline's strokes are drawn past their edges: nothing, but for Traditional Chinese, whose boldest face on
    the system that Pillow can read is a medium one and stands thin beside every other language's headline."""
    return font.size * 0.009 if font.getname() == ("Heiti TC", "Medium") else 0


def line_image(text, font, accent, way):
    """One headline line as an RGBA image, white or filled with the ember gradient."""
    left, top, right, bottom = font.getbbox(text, direction=way)
    width, height = right - left + 8, bottom - top + 8
    mask = Image.new("L", (width, height), 0)
    ImageDraw.Draw(mask).text((4 - left, 4 - top), text, font=font, fill=255, direction=way, stroke_width=thickening(font),
                              stroke_fill=255)
    if accent:
        fill = gradient_fill((width, height)).convert("RGBA")
    else:
        fill = Image.new("RGBA", (width, height), (255, 255, 255, 255))
    fill.putalpha(mask)
    return fill, top


def fit_title(lines, locale, canvas, max_width):
    """The largest headline size, down to two thirds of the design size, at which every line fits."""
    size = canvas.title_size
    while size > canvas.title_size * 0.62:
        title, _ = fonts(locale, size, canvas.sub_size)
        if all(title.getlength(line) <= max_width for line in lines):
            return title, size
        size -= 4
    return fonts(locale, size, canvas.sub_size)[0], size


CJK = ("ja", "zh-Hans", "zh-Hant")
NO_LINE_START = set("。、，．,.!?！？）」』】〕ー・：；%")
PAUSES = set("。、，．,.!?！？：；")


def tokens(text):
    """Text cut where a line may break: Latin words, numbers and Japanese's borrowed words in katakana stay whole, every
    other character stands alone."""
    return re.findall(r"[A-Za-z0-9'-]+|[ァ-ヺー]+|.", text)


def without_marks(text, locale):
    """A caption's words without the bars that say where it wants to be cut, which stand for a space where words stand
    apart."""
    return text.replace("|", "" if locale in CJK else " ")


def spaced_words(text):
    """A text's words, as lines may be cut between them. What a no-break space holds together is one word, and its space an
    ordinary one from here on: the Thai face draws a no-break space without any width."""
    return [word.replace("\u00a0", " ") for word in text.split(" ")]


def is_hiragana(character):
    return "ぁ" <= character <= "ゖ"


def wrap(text, font, max_width, locale):
    """Lines of at most `max_width`, broken at spaces, or for Chinese and Japanese between characters,
    never inside a Latin word and never starting a line with closing punctuation or a long-vowel mark. Korean
    breaks at spaces like the Latin scripts, and a no-break space keeps a name on one line."""
    if locale not in CJK:
        lines, current = [], ""
        for word in spaced_words(text):
            candidate = word if not current else current + " " + word
            if font.getlength(candidate) <= max_width:
                current = candidate
            else:
                if current:
                    lines.append(current)
                current = word
        if current:
            lines.append(current)
        return lines
    lines, current = [], ""
    for piece in tokens(text):
        if font.getlength(current + piece) <= max_width or not current:
            current += piece
            continue
        if piece[0] in NO_LINE_START and len(current) > 1:
            lines.append(current[:-1])
            current = current[-1] + piece
        else:
            lines.append(current.rstrip())
            current = piece.lstrip()
    if current:
        lines.append(current)
    return lines


def break_cost(before, after, max_width):
    """What a line break between two characters costs, in the pixels of difference between the two lines it is worth:
    nothing after a pause, little where a Japanese phrase ends, which is where hiragana meets anything else, and much
    inside one."""
    if before in PAUSES:
        return 0
    return max_width * (0.25 if is_hiragana(before) and not is_hiragana(after) else 0.5)


LEANS_BACK = {"din", "dit", "ditt", "dig", "deg", "it", "się"}
OPENERS = {"while", "before", "everyone", "während", "bevor", "mientras", "antes", "todos", "pendant", "avant", "dans",
           "mentre", "prima", "enquanto", "mens", "medan", "innan", "ennen", "zanim", "yang", "trong"}


def hanging(word, locale):
    """Whether a word belongs to the next, a preposition, an article or an "and", which no line should end on; Polish and
    Russian readers take a lone "w" or "в" there for a mistake. Those are the short words, and a few longer ones that open
    a clause. Turkish sets such words after their noun, and Vietnamese writes every syllable apart, so there a short word
    says nothing."""
    if word in OPENERS:
        return True
    return locale not in ("tr", "vi") and len(word) <= 3 and word.islower() and word not in LEANS_BACK


def space_cost(word, following, max_width, locale):
    """What a line break between two words costs where words stand apart: nothing after a pause, little before an "and" or
    another short word that opens a phrase, and most after one."""
    if word[-1] in PAUSES:
        return 0
    return max_width * (0.5 if hanging(word, locale) else 0.15 if hanging(following, locale) else 0.3)


def halves(text, font, max_width, locale):
    """Two lines of nearly equal width for a text that needs two, cut where a reader pauses, with what the cut costs."""
    glue = "" if locale in CJK else " "
    pieces = tokens(text) if locale in CJK else spaced_words(text)
    best = None
    for cut in range(1, len(pieces)):
        first, second = glue.join(pieces[:cut]).rstrip(), glue.join(pieces[cut:]).lstrip()
        if not second or second[0] in NO_LINE_START:
            continue
        widths = (font.getlength(first), font.getlength(second))
        if max(widths) > max_width:
            continue
        cost = (break_cost(first[-1], second[0], max_width) if locale in CJK
                else space_cost(pieces[cut - 1], pieces[cut], max_width, locale))
        score = abs(widths[0] - widths[1]) + cost
        if best is None or score < best[0]:
            best = (score, [first, second])
    return best


def balanced_sub(text, locale, canvas, max_width):
    """The line under the headline in at most two balanced lines, shrinking the size when it would need three, and by a
    step or two where that breaks it better. A caption may say with a bar where it wants to be cut, for the words a rule
    cannot know."""
    wished, text = [" ".join(spaced_words(part)).strip() for part in text.split("|")], without_marks(text, locale)
    size = canvas.sub_size
    while True:
        _, sub = fonts(locale, canvas.title_size, size)
        lines = wrap(text, sub, max_width, locale)
        if len(lines) <= 2 or size <= canvas.sub_size * 0.72:
            break
        size -= 2
    if len(lines) == 2 and len(wished) == 2 and all(sub.getlength(line) <= max_width for line in wished):
        return sub, wished
    if len(lines) != 2:
        return sub, lines
    best = None
    for step in range(3):
        _, face = fonts(locale, canvas.title_size, size - 2 * step)
        cost, pair = halves(text, face, max_width, locale) or (0, None)
        if pair and (best is None or cost + step * max_width * 0.05 < best[0]):
            best = (cost + step * max_width * 0.05, face, pair)
    return best[1:] if best else (sub, lines)


def brand_mark(base, side, x, y, ends=False):
    """Embr's icon and name, `side` pixels high, starting at `x` or ending there."""
    icon = Image.open(ICON).convert("RGBA").resize((side, side), Image.LANCZOS)
    mask = Image.new("L", (side * 4, side * 4), 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, side * 4 - 1, side * 4 - 1), int(side * 4 * 0.225), fill=255)
    icon.putalpha(mask.resize((side, side), Image.LANCZOS))
    name, gap = brand_name(side), int(side * 0.26)
    if ends:
        x -= brand_width(side)
    base.alpha_composite(icon, (x, y))
    _, upper, _, lower = name.getbbox("Embr")
    ImageDraw.Draw(base).text((x + side + gap, y + (side - (lower - upper)) // 2 - upper), "Embr", font=name, fill=(255, 255, 255, 235))


def brand_name(side):
    name = ImageFont.truetype(SF, int(side * 0.62), layout_engine=ImageFont.Layout.RAQM)
    name.set_variation_by_axes([100, 96, 400, 760])
    return name


def brand_width(side):
    return side + int(side * 0.26) + int(brand_name(side).getlength("Embr"))


def draw_brand(base, canvas, top):
    """Embr's icon and name above the first panel's headline, and where they end."""
    side = int(canvas.title_size * 0.86)
    brand_mark(base, side, (canvas.width - brand_width(side)) // 2, top)
    return top + side + int(canvas.title_size * 0.42)


def headline_lines(caption, locale):
    """The two headline lines, without the full stop or comma a Chinese or Japanese line ends on, which in a
    centred headline only pushes the words off centre, and without the bars that say where a narrow column may cut one."""
    return ["".join(parts) for parts in headline_parts(caption, locale)]


def headline_parts(caption, locale):
    """The two headline lines in the parts a narrow column may set under each other: words, and in Chinese, Japanese and Thai
    what a bar in the caption divides."""
    if locale in ("ja", "zh-Hans", "zh-Hant"):
        return [line.rstrip("。，、").split("|") for line in caption["title"]]
    return [line.split("|") for line in caption["title"]]


def openings(lines, locale):
    """The headline as it is written, and with the short word its white line ends on, an "in" or a "nella", at the head of the
    glowing line instead, where it belongs."""
    first = lines[0].split()
    if locale in CJK or len(first) < 2 or len(first[-1]) > 5 or not first[-1].islower():
        return [lines]
    return [lines, [" ".join(first[:-1]), f"{first[-1]} {lines[1]}"]]


def draw_text(base, caption, locale, canvas, top):
    """Paints the headline and the line under it centred from `top`, and returns where the text ends."""
    max_width = canvas.width - canvas.margin * 2
    lines = headline_lines(caption, locale)
    title, size = fit_title(lines, locale, canvas, max_width)
    y = top
    step = line_step(size, locale)
    for number, line in enumerate(lines):
        image, offset = line_image(line, title, number == caption.get("accent", 1), direction(locale))
        x = (canvas.width - image.width) // 2
        base.alpha_composite(image, (x, y + offset - 4))
        y += step
    sub, lines = balanced_sub(caption["sub"], locale, canvas, max_width * 0.9)
    y += int(canvas.sub_size * 0.62)
    draw = ImageDraw.Draw(base)
    for line in lines:
        width = sub.getlength(line)
        draw.text(((canvas.width - width) / 2, y), line, font=sub, fill=(255, 255, 255, 178), direction=direction(locale))
        y += int(sub.size * 1.3)
    return y


def line_step(size, locale, times=1.08):
    """How far a headline's lines stand apart. Thai writes vowels and tones over and under its letters, which touch those of
    the next line at the distance other scripts have."""
    return int(size * (1.32 if locale == "th" else times))


def draw_line(base, runs, font, locale, x, y, width, side):
    """One line of a headline, its white and its glowing words side by side, from a line's top at `y`. `side` is 0 for a
    line that starts at `x`, 0.5 for one centred in `width` and 1 for one that ends there."""
    space = font.size * 0.27
    way = direction(locale)
    lengths = [font.getlength(text, direction=way) for text, _ in runs]
    pen = x + (width - sum(lengths) - space * (len(runs) - 1)) * side
    pairs = list(zip(runs, lengths))
    for (text, glows), length in reversed(pairs) if way == "rtl" else pairs:
        image, offset = line_image(text, font, glows, way)
        left = font.getbbox(text, direction=way)[0]
        base.alpha_composite(image, (int(pen + left - 4), int(y + offset - 4)))
        pen += length + space


def wide_headline(base, caption, locale, canvas, top):
    """The headline in one line when that leaves it large enough, otherwise in two, and where it ends."""
    lines, accent = headline_lines(caption, locale), caption.get("accent", 1)
    runs = [(line, number == accent) for number, line in enumerate(lines)]
    room = canvas.width - canvas.margin * 2
    for size in range(canvas.title_size, int(canvas.title_size * 0.66), -2):
        title, _ = fonts(locale, size, canvas.sub_size)
        if sum(title.getlength(line) for line in lines) + size * 0.27 <= room:
            draw_line(base, runs, title, locale, canvas.margin, top, room, 0.5)
            return top + line_step(size, locale, 1.14)
    title, size = fit_title(lines, locale, replace(canvas, title_size=int(canvas.title_size * 0.8)), room)
    for run in runs:
        draw_line(base, [run], title, locale, canvas.margin, top, room, 0.5)
        top += line_step(size, locale)
    return top + int(size * 0.06)


def draw_wide(base, caption, locale, canvas, top):
    """Paints the text of a sideways panel over its device, in as few lines as it takes, and returns where it ends."""
    y = wide_headline(base, caption, locale, canvas, top) + int(canvas.sub_size * 0.3)
    room = canvas.width - canvas.margin * 2
    sub, lines = balanced_sub(caption["sub"], locale, canvas, room)
    draw = ImageDraw.Draw(base)
    for line in lines:
        width = sub.getlength(line, direction=direction(locale))
        draw.text(((canvas.width - width) / 2, y), line, font=sub, fill=(255, 255, 255, 190), direction=direction(locale))
        y += int(sub.size * 1.3)
    return y


def ways_to_break(words, glue=" "):
    """Every way to set a few words in lines."""
    if len(words) == 1:
        return [[words[0]]]
    rest = ways_to_break(words[1:], glue)
    return [[words[0], *lines] for lines in rest] + [[f"{words[0]}{glue}{lines[0]}", *lines[1:]] for lines in rest]


WORTH_A_LINE = 0.8
WORTH_A_LINE_ALONE = 0.88
WORTH_SIZE = 2.4


def column_headline(caption, locale, canvas, room, alone=False):
    """The headline broken for a narrow column: as large as it can be in at most four lines, none of them a lone short word,
    with every line white or glowing as a whole. A line fewer is worth letters a little smaller, except where the headline is
    `alone` and has nothing under it to make room for: there the size counts for more, and the lines may open on the short
    word that ends the white one. Chinese, Japanese and Thai are cut only at a bar in the caption."""
    whole = locale in CJK or locale == "th"
    accent, worth = caption.get("accent", 1), WORTH_A_LINE_ALONE if alone else WORTH_A_LINE
    size, best = canvas.title_size, None
    while size >= canvas.title_size * 0.4:
        title, _ = fonts(locale, size, canvas.sub_size)
        for lines in openings(headline_lines(caption, locale), locale) if alone else [headline_lines(caption, locale)]:
            chosen = []
            for number, line in enumerate(lines):
                words = (headline_parts(caption, locale)[number] if alone else [line]) if whole else line.split()
                fitting = [way for way in ways_to_break(words, "" if whole else " ")
                           if max(title.getlength(part) for part in way) <= room
                           and (len(way) == 1 or min(title.getlength(part) for part in way) >= room * 0.34)]
                if fitting:
                    way = min(fitting, key=lambda way: (len(way), np.std([title.getlength(part) for part in way])))
                    chosen.append([(part, number == accent) for part in way])
            count = sum(map(len, chosen))
            score = size * worth ** count
            if len(chosen) == len(lines) and count <= 4 and (best is None or score > best[0]):
                best = (score, title, [run for way in chosen for run in way])
        size -= 3
    return best[1:]


def evenly(text, font, room, locale):
    """Text set in a narrow column with what its unevenness costs: lines of about one length, broken where a reader pauses
    and in Chinese and Japanese never inside a word if that can be helped, which a bar in the caption can say. Nothing when
    a word is wider than the column."""
    spaced = locale not in CJK
    pieces, wished = [], set()
    for piece in spaced_words(without_marks(text, locale)) if spaced else tokens(text):
        if piece == "|":
            wished.add(len(pieces))
        else:
            pieces.append(piece)
    glue, best = " " if spaced else "", {0: (0, [])}
    for end in range(1, len(pieces) + 1):
        last = end == len(pieces)
        for start in range(end):
            line = glue.join(pieces[start:end]).strip()
            if start not in best or font.getlength(line) > room or not last and pieces[end][0] in NO_LINE_START:
                continue
            spare = (room - font.getlength(line)) / room
            broken = 0
            if not last and spaced:
                broken = 0.2 * hanging(pieces[end - 1], locale)
            elif not last and end not in wished:
                broken = break_cost(pieces[end - 1][-1], pieces[end][0], 1) + pieces[end - 1].isdigit()
            pause = 0.06 if last or pieces[end - 1][-1] in PAUSES else 0
            alone = 0.3 if last and start and spare > 0.6 else 0
            score = best[start][0] + (0.1 if spaced else 0.3) + spare ** 2 * (0.4 if last else 1) + broken + alone - pause
            if end not in best or score < best[end][0]:
                best[end] = (score, [*best[start][1], line])
    return best.get(len(pieces))


def column_sub(caption, locale, canvas, room):
    """The words under a column's headline, a little smaller where that breaks them better."""
    text, best = caption["sub"], None
    for size in range(canvas.sub_size, int(canvas.sub_size * 0.78), -2):
        _, sub = fonts(locale, canvas.title_size, size)
        cost, lines = evenly(text, sub, room, locale) or (None, None)
        if lines and (best is None or cost + (1 - size / canvas.sub_size) * WORTH_SIZE < best[0]):
            best = (cost + (1 - size / canvas.sub_size) * WORTH_SIZE, sub, lines)
    return best[1:]


def draw_column(base, caption, locale, canvas, brand):
    """Paints a panel's text in a column at the side the language starts on, in the middle of the height."""
    room, right = int(canvas.width * canvas.column) - canvas.margin, direction(locale) == "rtl"
    x = canvas.width - canvas.margin - room if right else canvas.margin
    title, runs = column_headline(caption, locale, canvas, room)
    sub, lines = column_sub(caption, locale, canvas, room)
    step, sub_step = line_step(title.size, locale, 1.07), int(sub.size * 1.36)
    mark = int(canvas.title_size * 0.62) if brand else 0
    height = mark + (int(mark * 0.62) if brand else 0) + step * len(runs) + int(sub.size * 0.7) + sub_step * len(lines)
    y = (canvas.height - height) // 2 - int(canvas.height * 0.012)
    if brand:
        brand_mark(base, mark, x + room if right else x, y, right)
        y += mark + int(mark * 0.62)
    for run in runs:
        draw_line(base, [run], title, locale, x, y, room, 1 if right else 0)
        y += step
    y += int(sub.size * 0.7)
    draw = ImageDraw.Draw(base)
    for line in lines:
        start = x + room - sub.getlength(line, direction=direction(locale)) if right else x
        draw.text((start, y), line, font=sub, fill=(255, 255, 255, 190), direction=direction(locale))
        y += sub_step


def pose_of(shot):
    """The half-folded pose a capture was taken in, or nothing for a flat or a closed device."""
    pose = shot.partition("__")[2]
    return pose if pose in FOLDED else ""


def in_frame(raw, color, target, *arguments):
    """Draws the capture in its device frame with the `frames` CLI."""
    target.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory() as scratch:
        command = ["frames", "--json", "-c", color, *arguments, "-o", scratch, str(raw)]
        result = subprocess.run(command, capture_output=True, text=True)
        if result.returncode != 0:
            sys.exit(f"frames failed for {raw}: {result.stderr.strip()}")
        Image.open(json.loads(result.stdout)["output"]).save(target)


def framed(raw, device, ui, shot, color):
    """The capture in its device frame, cached until the capture changes."""
    target = FRAMED / device / ui / f"{shot}.png"
    if target.exists() and target.stat().st_mtime >= raw.stat().st_mtime:
        return Image.open(target).convert("RGBA")
    in_frame(raw, color, target, *(["-d", FOLDED[pose_of(shot)]] if pose_of(shot) else []))
    return Image.open(target).convert("RGBA")


def fold_map(pose):
    """For every fourth pixel of a folded frame, the pixel of the capture it shows. The frame bends and shades what it is
    given, so it is given a ramp in each direction and a black picture: what is left of the ramps without the black
    one, against a channel that is full everywhere, is the place. Kept beside the framed captures."""
    kept = FRAMED / "duo" / f"{pose}.npy"
    if not kept.exists():
        width, height = FOLDED_SIZES[pose]
        ramps = np.zeros((height, width, 3), dtype=np.uint8)
        ramps[..., 0] = np.linspace(0, 255, width)[None, :]
        ramps[..., 1] = 255
        ramps[..., 2] = np.linspace(0, 255, height)[:, None]
        shown = []
        with tempfile.TemporaryDirectory() as scratch:
            for name, pixels in (("ramps", ramps), ("black", np.zeros_like(ramps))):
                raw, target = Path(scratch) / f"{name}.png", Path(scratch) / f"{name}-framed.png"
                Image.fromarray(pixels, "RGB").save(raw)
                in_frame(raw, FRAME_COLORS["duo"], target, "-d", FOLDED[pose])
                shown.append(np.asarray(Image.open(target).convert("RGB"), dtype=np.float32))
        light = shown[0] - shown[1]
        full = light[..., 1]
        there = full > 60
        full = np.where(there, full, 1)
        found = np.stack([light[..., 0] / full * width, light[..., 2] / full * height], axis=-1)
        kept.parent.mkdir(parents=True, exist_ok=True)
        np.save(kept, np.where(there[..., None], found, np.inf)[::4, ::4])
    return np.load(kept)


def shadowed(base, device, position, halo):
    """Places the device with a soft shadow under it and a coloured halo around it."""
    alpha = device.split()[3]
    x, y = position
    pad = 380
    field_size = (device.width + pad * 2, device.height + pad * 2)
    shadow = Image.new("L", field_size, 0)
    shadow.paste(alpha, (pad, pad + 40))
    shadow = shadow.filter(ImageFilter.GaussianBlur(60))
    black = Image.new("RGBA", field_size, (0, 0, 0, 0))
    black.putalpha(shadow.point(lambda value: int(value * 0.7)))
    paste_clipped(base, black, (x - pad, y - pad))
    glow = Image.new("L", field_size, 0)
    glow.paste(alpha, (pad, pad))
    glow = glow.filter(ImageFilter.GaussianBlur(110))
    tint = Image.new("RGBA", field_size, halo + (0,))
    tint.putalpha(glow.point(lambda value: int(value * 0.38)))
    paste_clipped(base, tint, (x - pad, y - pad))
    paste_clipped(base, device, (x, y))


def paste_clipped(base, layer, position):
    """Alpha-composites a layer that may hang off the canvas."""
    x, y = position
    left, top = max(0, -x), max(0, -y)
    right = min(layer.width, base.width - x)
    bottom = min(layer.height, base.height - y)
    if right <= left or bottom <= top:
        return
    base.alpha_composite(layer.crop((left, top, right, bottom)), (x + left, y + top))


@dataclass
class Stand:
    """Where a framed capture stands on the canvas: its corner, and how large one of the capture's pixels is there."""

    x: float
    y: float
    scale: float

    def of(self, point):
        return self.x + point[0] * self.scale, self.y + point[1] * self.scale


@dataclass
class FoldedStand(Stand):
    """Where a half-folded device stands, whose screen is bent: `shows` says what each part of its picture shows."""

    shows: np.ndarray = None

    def of(self, point):
        away = np.abs(self.shows[..., 0] - point[0]) + np.abs(self.shows[..., 1] - point[1])
        row, column = np.unravel_index(int(np.argmin(away)), away.shape)
        return self.x + column * 4 * self.scale, self.y + row * 4 * self.scale


def rounded(image, radius):
    """The image with round corners, a thin light edge along them."""
    big = Image.new("L", (image.width * 4, image.height * 4), 0)
    ImageDraw.Draw(big).rounded_rectangle((0, 0, big.width - 1, big.height - 1), radius * 4, fill=255)
    card = image.convert("RGBA")
    card.putalpha(big.resize(image.size, Image.LANCZOS))
    edge = Image.new("RGBA", big.size, (0, 0, 0, 0))
    ImageDraw.Draw(edge).rounded_rectangle((2, 2, big.width - 3, big.height - 3), radius * 4, outline=(255, 255, 255, 80), width=12)
    card.alpha_composite(edge.resize(image.size, Image.LANCZOS))
    return card


def lay(base, card, position, depth=1.0):
    """Lays a card over the panel with a deep soft shadow."""
    x, y = position
    pad = 140
    shadow = Image.new("L", (card.width + pad * 2, card.height + pad * 2), 0)
    shadow.paste(card.split()[3], (pad, pad + int(34 * depth)))
    shadow = shadow.filter(ImageFilter.GaussianBlur(44 * depth))
    layer = Image.new("RGBA", shadow.size, (0, 0, 0, 0))
    layer.putalpha(shadow.point(lambda value: int(value * 0.82)))
    paste_clipped(base, layer, (x - pad, y - pad))
    paste_clipped(base, card, (x, y))


def pixels_a_point(device):
    return 2 if device == "ipad" else 3


def message_card(raw, box, device):
    """The box of a chat message's card, from its first letter to its last: the row runs across the whole chat."""
    unit = pixels_a_point(device)
    x, y, width, height = box[0] + 4 * unit, box[1] + unit, box[2] - 8 * unit, box[3] - 2 * unit
    row = np.asarray(raw.crop((x, y, x + width, y + height)), dtype=np.int16)
    ground = row[height // 2, width - 12 * unit]
    written = np.where((np.abs(row - ground).max(axis=2) > 70).any(axis=0))[0]
    return x, y, min(width, int(written.max()) + 10 * unit), height


def places(raw_path):
    path = raw_path.with_suffix(".json")
    return json.loads(path.read_text()) if path.exists() else {}


def box_of(part, raw_path, raw, device):
    """Where the part is in a capture, in its pixels."""
    box = part.box or places(raw_path).get(part.place)
    if not box:
        sys.exit(f"{raw_path} does not say where its {part.place} is")
    if part.line:
        return message_card(raw, box, device)
    edge = part.inset * pixels_a_point(device)
    return box[0] + edge, box[1] + edge, box[2] - 2 * edge, box[3] - 2 * edge


BROKEN_LINE = 2.2


def enlarge(base, part, panel, stand, device, ui, canvas):
    """Lays a part of the screen over the spot where the device shows it, inside the panel's edges. A subtitle that only
    fits on one line in the app's usual size is taken from there and drawn larger: broken in two it would cover the
    streamer."""
    small_path = raw_for(device, ui, panel.shot)
    large_path = raw_for(device, ui, part.shot or panel.shot)
    small, large = (Image.open(path).convert("RGB") for path in (small_path, large_path))
    here, there, most = box_of(part, small_path, small, device), box_of(part, large_path, large, device), part.grown
    if part.stands and there[3] > here[3] * BROKEN_LINE:
        large, there, most = small, here, part.grown * 1.3
    x, y, width, height = there
    grown = min(canvas.width * part.width / width, most)
    card = large.crop((x, y, x + width, y + height)).resize((round(width * grown), round(height * grown)), Image.LANCZOS)
    card = rounded(card, int(min(part.radius * grown * (2 / 3 if device == "ipad" else 1), card.height / 2)))
    middle, foot = stand.of((here[0] + here[2] / 2, here[1] + here[3] / 2)), stand.of((0, here[1] + here[3]))[1]
    side, floor = int(canvas.width * 0.03), canvas.height - int(canvas.height * 0.02)
    left = min(max(int(middle[0] - card.width / 2), side), canvas.width - side - card.width)
    top = int(foot + 8 - card.height) if part.stands else int(middle[1] - card.height / 2)
    lay(base, card, (left, min(top, floor - card.height)))


SPOKEN = {"es": ("ja", ["わあ、香りが", "もう全然違う。"])}
SPOKEN_ELSEWHERE = ("es-ES", ["¡Miren ese color!"])


def speak(base, speech, stand, ui):
    """The streamer's own words in a white speech bubble, its tail towards their camera."""
    language, lines = SPOKEN.get(ui, SPOKEN_ELSEWHERE)
    _, face = fonts(language, speech.size, speech.size)
    if language == "ja":
        face = load(FONTS["ja"][0][0], 0, int(speech.size * 0.86))
    else:
        face.set_variation_by_axes([100, 28, 400, 640])
    step, pad = int(face.size * 1.28), int(speech.size * 0.62)
    width = int(max(face.getlength(line) for line in lines)) + pad * 2
    height = step * len(lines) + int(pad * 1.15)
    tail = int(speech.size * 0.62)
    x0, y0, x1, y1 = speech.camera
    edge, middle = stand.of((x1, (y0 + y1) / 2))
    bubble = Image.new("RGBA", ((width + tail) * 4, height * 4), (0, 0, 0, 0))
    draw = ImageDraw.Draw(bubble)
    draw.rounded_rectangle((tail * 4, 0, bubble.width - 1, bubble.height - 1), int(speech.size * 0.62 * 4), fill=(255, 255, 255, 255))
    foot = bubble.height * 0.62
    draw.polygon([(0, foot + tail * 1.9), (tail * 4 + 8, foot - tail * 1.5), (tail * 4 + 8, foot + tail * 1.5)], fill=(255, 255, 255, 255))
    bubble = bubble.resize((width + tail, height), Image.LANCZOS)
    pen, y = ImageDraw.Draw(bubble), int(pad * 0.5)
    for line in lines:
        pen.text((tail + (width - face.getlength(line)) / 2, y), line, font=face, fill=(22, 16, 30, 255))
        y += step
    lay(base, bubble, (int(edge + speech.size * 0.22), int(middle - height * 0.6)), depth=0.6)


def raw_for(device, ui, shot):
    """The capture of a shot in the app language, or the English one for a language not captured."""
    for language in (ui, "en"):
        path = RAW / device / language / f"{shot}.png"
        if path.exists():
            return path
    sys.exit(f"missing capture {RAW / device / ui / (shot + '.png')}")


def stacked(base, panel, device, ui, canvas, top, halo):
    """Three phones held sideways, one under the other, in what room the text left."""
    width, gap = int(canvas.width * canvas.landscape_width), int(canvas.height * 0.014)
    phones = [framed(raw_for(device, ui, shot), device, ui, shot, FRAME_COLORS[device]) for shot in panel.shot]
    height = round(phones[0].height * width / phones[0].width)
    y = top + max(0, (canvas.height - int(canvas.height * 0.03) - top - height * len(phones) - gap * (len(phones) - 1)) // 2)
    for number, phone in enumerate(phones):
        shadowed(base, phone.resize((width, height), Image.LANCZOS), ((canvas.width - width) // 2, y), halo if number % 2 == 0 else VIOLET)
        y += height + gap


def stand_of(raw_path, image, shot, x, y, scale):
    """Where a framed capture's pixels are on the canvas, once the device stands at a corner in a size."""
    if pose_of(shot):
        return FoldedStand(x, y, scale, shows=fold_map(pose_of(shot)))
    raw = Image.open(raw_path)
    return Stand(x + (image.width - raw.width) / 2 * scale, y + (image.height - raw.height) / 2 * scale, scale)


def reflected(base, device, x, foot):
    """The table under a device in laptop pose: a dark contact shadow, and the front edge mirrored in it, fading."""
    depth = int(device.height * 0.13)
    front = device.crop((0, device.height - depth, device.width, device.height)).transpose(Image.FLIP_TOP_BOTTOM)
    fade = np.linspace(0.34, 0, depth, dtype=np.float32)[:, None] ** 1.3
    front.putalpha(Image.fromarray((np.asarray(front.split()[3], dtype=np.float32) * fade).astype(np.uint8), "L"))
    paste_clipped(base, front.filter(ImageFilter.GaussianBlur(5)), (x, foot))
    contact = Image.new("RGBA", (device.width, 160), (0, 0, 0, 0))
    ImageDraw.Draw(contact).ellipse((int(device.width * 0.03), 62, int(device.width * 0.97), 98), fill=(0, 0, 0, 210))
    paste_clipped(base, contact.filter(ImageFilter.GaussianBlur(16)), (x, foot - 84))


def paired(base, panel, device, ui, canvas, top, halo):
    """A closed iPhone Duo before the open one, both in the size they have to each other in the hand. The closed one
    stands where the open one has least to show, under its picture, and hangs off the foot of the panel."""
    (open_path, open_image), (closed_path, closed_image) = (
        (path, framed(path, device, ui, shot, FRAME_COLORS[device]))
        for shot, path in ((shot, raw_for(device, ui, shot)) for shot in panel.shot))
    width = int(canvas.width * 0.965)
    opened = open_image.resize((width, round(open_image.height * width / open_image.width)), Image.LANCZOS)
    scale = opened.height / closed_image.height
    closed = closed_image.resize((round(closed_image.width * scale), opened.height), Image.LANCZOS)
    shadowed(base, opened, ((canvas.width - width) // 2, top), VIOLET)
    x, y = int(canvas.width * 0.018), top + int(opened.height * 0.5)
    shadowed(base, closed, (x, y), ORANGE)
    return stand_of(closed_path, closed_image, panel.shot[1], x, y, scale)


def standing(base, panel, device, ui, canvas, top, halo, right_to_left=False):
    """The device with its capture, and where the capture's pixels are on the canvas then."""
    raw_path = raw_for(device, ui, panel.shot)
    image = framed(raw_path, device, ui, panel.shot, FRAME_COLORS[device])
    if panel.layout in ("beside", "wide"):
        width = int(canvas.width * canvas.landscape_width)
    else:
        width = int(canvas.width * (panel.device_width or canvas.device_width))
    scale = width / image.width
    height = int(image.height * scale)
    x, y = (canvas.width - width) // 2, top
    if panel.layout == "beside":
        edge = int(canvas.width * 0.016)
        x, y = edge if right_to_left else canvas.width - edge - width, (canvas.height - height) // 2
    sized = image.resize((width, height), Image.LANCZOS)
    if panel.layout == "table":
        y = max(top, canvas.height - height - int(canvas.height * 0.085))
        reflected(base, sized, x, y + height)
    shadowed(base, sized, (x, y), halo)
    return stand_of(raw_path, image, panel.shot, x, y, scale)


def compose(panel, number, total, locale, device, canvas, table):
    ui = UI_LANGUAGE.get(locale, "en")
    canvas = panel.canvas or canvas
    base = background(canvas, number, strip_glows(total, canvas.width, canvas.height), seed=number * 31 + 7)
    embers(base, seed=number * 17 + 3)
    caption = for_device(caption_for(locale, panel.key, table), device)
    halo = VIOLET if number % 2 == 0 else ORANGE
    words, stand = Image.new("RGBA", base.size, (255, 255, 255, 0)), None
    if panel.layout == "beside":
        draw_column(words, caption, locale, canvas, panel.brand)
        stand = standing(base, panel, device, ui, canvas, 0, halo, direction(locale) == "rtl")
    else:
        top = draw_brand(words, canvas, canvas.title_top - 40) if panel.brand else canvas.title_top
        write = draw_wide if panel.layout == "wide" else draw_text
        top = write(words, caption, locale, canvas, top) + int(canvas.height * panel.drop)
        place = {"stack": stacked, "pair": paired}.get(panel.layout, standing)
        stand = place(base, panel, device, ui, canvas, top, halo)
    base.alpha_composite(words)
    if panel.speech:
        speak(base, panel.speech, stand, ui)
    for part in panel.parts:
        enlarge(base, part, panel, stand, device, ui, canvas)
    return base.convert("RGB")


def fanned(base, shot, ui, height, center, top, angle):
    """An iPhone leaning on the ground of the Header, running off its foot."""
    device = framed(raw_for("iphone", ui, shot), "iphone", ui, shot, FRAME_COLORS["iphone"])
    sized = device.resize((round(device.width * height / device.height), height), Image.LANCZOS)
    leaning = sized.rotate(angle, expand=True, resample=Image.BICUBIC)
    shadowed(base, leaning, (int(center - leaning.width / 2), top), VIOLET if angle > 0 else ORANGE)


def header(locale):
    """The product page's Header (iOS 27), without words of its own: an open iPhone Duo with a stream beside its chat, all
    of it inside the part no crop takes away, between two iPhones that show what else there is."""
    ui = UI_LANGUAGE.get(locale, "en")
    width, height = HEADER.width, HEADER.height
    lights = [(width * 0.16, height * 0.85, 1900, ORANGE, 0.8), (width * 0.84, height * 0.15, 2000, VIOLET, 0.9),
              (width * 0.5, height * 0.5, 1500, MAGENTA, 0.5)]
    base = background(HEADER, 0, lights, seed=1709)
    embers(base, seed=1709)
    fanned(base, "hearth", ui, 1980, width * 0.165, 150, 8)
    fanned(base, "styles", ui, 1980, width * 0.835, 150, -8)
    shot = "subtitles__book-landscape"
    device = framed(raw_for("duo", ui, shot), "duo", ui, shot, FRAME_COLORS["duo"])
    size = 1800, round(device.height * 1800 / device.width)
    shadowed(base, device.resize(size, Image.LANCZOS), ((width - size[0]) // 2, (height - size[1]) // 2), MAGENTA)
    return base.convert("RGB")


def search(locale, table):
    """The picture that stands in search on iOS 27 in place of the screenshots. A phone draws it about 360 points wide, so it
    says one thing: the first panel's headline, large, beside the stream it is about, what the streamer says in a bubble
    and what the reader reads under it nearly as large as the headline."""
    ui, right = UI_LANGUAGE.get(locale, "en"), direction(locale) == "rtl"
    lights = [(SEARCH.width * 0.1, SEARCH.height * 0.9, 1900, ORANGE, 0.85), (SEARCH.width * 0.95, SEARCH.height * 0.1, 2100, VIOLET, 0.95),
              (SEARCH.width * 0.6, SEARCH.height * 0.6, 1500, MAGENTA, 0.5)]
    base = background(SEARCH, 0, lights, seed=2027)
    embers(base, seed=2027)
    panel = Panel("subtitles", "subtitles")
    path = raw_for("iphone", ui, panel.shot)
    device = framed(path, "iphone", ui, panel.shot, FRAME_COLORS["iphone"])
    width = int(SEARCH.width * SEARCH.device_width)
    scale = width / device.width
    x, y = int(SEARCH.width * (0.255 if right else 0.745) - width / 2), SEARCH.title_top
    shadowed(base, device.resize((width, round(device.height * scale)), Image.LANCZOS), (x, y), VIOLET)
    stand = stand_of(path, device, panel.shot, x, y, scale)
    room = int(SEARCH.width * SEARCH.column)
    title, runs = column_headline(caption_for(locale, panel.key, table), locale, SEARCH, room, alone=True)
    step = line_step(title.size, locale, 1.09)
    left, line = SEARCH.width - SEARCH.margin - room if right else SEARCH.margin, (SEARCH.height - step * len(runs)) // 2 - int(title.size * 0.06)
    for run in runs:
        draw_line(base, [run], title, locale, left, line, room, 1 if right else 0)
        line += step
    speak(base, Speech(PHONE_CAMERA.camera, 118), stand, ui)
    enlarge(base, replace(SUBTITLE, width=0.45, grown=2.6, radius=30), panel, stand, "iphone", ui, SEARCH)
    return base.convert("RGB")


def creative(locale, table, out):
    """Writes a language's Header and Search Results image under the names tools/store/place_creative.py knows them by. What
    en-US has is also what every language without its own gets."""
    folder = out if locale == "en-US" else out / locale
    folder.mkdir(parents=True, exist_ok=True)
    for name, image in (("header", header(locale)), ("search", search(locale, table))):
        image.save(folder / f"{name}-{image.width}x{image.height}.png", optimize=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--device", choices=["iphone", "ipad", "duo"], action="append")
    parser.add_argument("--locale", action="append")
    parser.add_argument("--panel", action="append")
    parser.add_argument("--out", type=Path, default=SHOTS)
    parser.add_argument("--creative", action="store_true", help="write only the Header and Search Results image")
    args = parser.parse_args()
    if args.creative:
        for locale in args.locale or LOCALES:
            creative(locale, captions(), args.out if args.out != SHOTS else CREATIVE)
            print(f"creative {locale}")
        return
    table = captions()
    plans = {"iphone": (IPHONE, IPHONE_PANELS), "ipad": (IPAD, IPAD_PANELS), "duo": (DUO_INNER_PORTRAIT, DUO_PANELS)}
    for device in args.device or ["iphone", "ipad", "duo"]:
        canvas, panels = plans[device]
        for locale in args.locale or LOCALES:
            folder = args.out / device / locale
            folder.mkdir(parents=True, exist_ok=True)
            for number, panel in enumerate(panels):
                if args.panel and panel.key not in args.panel:
                    continue
                image = compose(panel, number, len(panels), locale, device, canvas, table)
                image.save(folder / f"{number + 1:02d}-{panel.key}.png", optimize=True)
            print(f"{device} {locale}: {len(panels)} panels")


if __name__ == "__main__":
    main()
