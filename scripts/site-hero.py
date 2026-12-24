#!/usr/bin/env python3
"""The iPhone that plays in the head of midgarcorp.cc/embr: some seconds of a simulator recording in the real device frame,
on a clear ground, running round without a seam.

Usage:  scripts/site-hero.py TAKE.mov START SECONDS
Writes web/midgarcorp/public/screenshots/embr/hero-phone.mov (HEVC, for Safari), hero-phone.webm (VP9, for the others) and
web-hero.webp, the first picture, which stands there until the video plays. The take is one of an iPhone 17 Pro Max, as for
the App Preview (`~/Dev/preview-kit/rec.sh`).
"""
import subprocess
import sys
import tempfile
from pathlib import Path

from PIL import Image

TARGET = Path(__file__).resolve().parents[3] / "web" / "midgarcorp" / "public" / "screenshots" / "embr"
POSTER, VIDEO, EDGE, NARROW = (735, 1500), (600, 1224), 8, 480
SEAM, RATE = 0.5, 30
TO_SRGB = ("colorspace=iprimaries=smpte432:itrc=iec61966-2-1:ispace=bt709:irange=tv:"
           "primaries=bt709:trc=iec61966-2-1:space=bt709:range=tv:format=yuv420p")
TAGGED = ["-color_primaries", "bt709", "-color_trc", "iec61966-2-1", "-colorspace", "bt709"]


def ffmpeg(*arguments):
    subprocess.run(["ffmpeg", "-v", "error", "-y", *map(str, arguments)], check=True)


def loop(take, start, seconds, out):
    """The part of the take, its last half second dissolving into its first."""
    whole = f"fps={RATE},tpad=stop_mode=clone:stop_duration=4,trim=start={start}:duration={seconds + SEAM},setpts=PTS-STARTPTS,{TO_SRGB}"
    ffmpeg("-i", take, "-filter_complex",
           f"[0:v]{whole},split[a][b];[a]trim=start={SEAM},setpts=PTS-STARTPTS[body];"
           f"[b]trim=duration={SEAM},setpts=PTS-STARTPTS[head];"
           f"[body][head]xfade=transition=fade:duration={SEAM}:offset={seconds - SEAM}[v]",
           "-map", "[v]", "-c:v", "libx264", "-crf", "8", "-pix_fmt", "yuv420p", *TAGGED, out)


def in_frame(clip, out):
    """The clip in the frame the page's other pictures have."""
    subprocess.run(["frames", "--json", "video", "--codec", "prores", "--alpha", "--strip-audio", "-c", "Black", "-o", str(out), str(clip)],
                   check=True, capture_output=True)


def first_picture(clip, out):
    ffmpeg("-i", clip, "-frames:v", "1", out)
    return Image.open(out).convert("RGBA")


def fitted(box, canvas):
    """The filter that cuts the video to the device and stands it in the middle of the canvas, as site-pictures.py does."""
    left, top, right, bottom = box
    edge = EDGE * canvas[0] / POSTER[0]
    scale = min((canvas[0] - 2 * edge) / (right - left), (canvas[1] - 2 * edge) / (bottom - top))
    width, height = round((right - left) * scale), round((bottom - top) * scale)
    return (f"crop={right - left}:{bottom - top}:{left}:{top},scale={width}:{height}:flags=lanczos,"
            f"pad={canvas[0]}:{canvas[1]}:(ow-iw)/2:(oh-ih)/2:color=black@0")


def main():
    take, start, seconds = Path(sys.argv[1]), float(sys.argv[2]), float(sys.argv[3])
    with tempfile.TemporaryDirectory() as scratch:
        scratch = Path(scratch)
        clip, framed = scratch / "clip.mp4", scratch / "framed.mov"
        loop(take, start, seconds, clip)
        in_frame(clip, framed)
        box = first_picture(framed, scratch / "first.png").getchannel("A").getbbox()
        ffmpeg("-i", framed, "-vf", f"{fitted(box, POSTER)},format=rgba", "-frames:v", "1", scratch / "poster.png")
        poster = Image.open(scratch / "poster.png")
        poster.save(TARGET / "web-hero.webp", quality=88, method=6)
        narrow = poster.resize((NARROW, round(POSTER[1] * NARROW / POSTER[0])), Image.LANCZOS)
        narrow.save(TARGET / f"web-hero@{NARROW}.webp", quality=86, method=6)
        ffmpeg("-i", framed, "-vf", f"{fitted(box, VIDEO)},format=bgra", "-c:v", "hevc_videotoolbox", "-alpha_quality", "0.8",
               "-b:v", "1500k", "-tag:v", "hvc1", "-an", *TAGGED, "-movflags", "+faststart", TARGET / "hero-phone.mov")
        ffmpeg("-i", framed, "-vf", f"{fitted(box, VIDEO)},format=yuva420p", "-c:v", "libvpx-vp9", "-crf", "32", "-b:v", "0",
               "-auto-alt-ref", "0", "-row-mt", "1", "-an", *TAGGED, TARGET / "hero-phone.webm")
    for name in ("hero-phone.mov", "hero-phone.webm", "web-hero.webp"):
        print(name, (TARGET / name).stat().st_size // 1024, "KB")


if __name__ == "__main__":
    main()
