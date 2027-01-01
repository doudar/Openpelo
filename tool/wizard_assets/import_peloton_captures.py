#!/usr/bin/env python3
"""
Imports real Peloton tablet screen recordings (.mp4) or screenshots (.png/.jpg)
into assets/wizard/<slot>.webp and marks them "verified_capture" in
assets/wizard/manifest.json.

Example usage:
  python tool/wizard_assets/import_peloton_captures.py \
    --slot step1_device_settings --input capture1.mp4 --start 0.5 --duration 4.0
  python tool/wizard_assets/import_peloton_captures.py \
    --slot step2_authorize_prompt --input allow_usb.png
"""

from __future__ import annotations

import argparse
import json
import shutil
import subprocess
import tempfile
from pathlib import Path
from PIL import Image

REPO_ROOT = Path(__file__).resolve().parents[2]
OUT_DIR = REPO_ROOT / "assets" / "wizard"
MANIFEST_PATH = OUT_DIR / "manifest.json"

VALID_SLOTS = {
    "step1_device_settings": ("animated_capture", "Peloton top-right menu -> Device Settings"),
    "step1_build_number": ("animated_capture", "Device Settings -> About tablet -> tap Build number 7 times"),
    "step1_usb_debugging": ("animated_capture", "Developer options -> toggle USB debugging ON"),
    "step2_authorize_prompt": ("static_capture", "Android Allow USB debugging authorization prompt"),
}

MAX_SLOT_BYTES = 800 * 1024


def encode_video_to_webp(
    input_path: Path,
    output_path: Path,
    start: float | None,
    duration: float | None,
    width: int,
    fps: int,
    quality: int,
) -> None:
    ffmpeg = shutil.which("ffmpeg")
    if not ffmpeg:
        raise RuntimeError("ffmpeg is required on PATH to encode .mp4 screen recordings to animated .webp.")
    cmd = [ffmpeg, "-y"]
    if start is not None:
        cmd += ["-ss", str(start)]
    if duration is not None:
        cmd += ["-t", str(duration)]
    cmd += [
        "-i",
        str(input_path),
        "-vf",
        f"fps={fps},scale={width}:-1:flags=lanczos",
        "-vcodec",
        "libwebp_anim",
        "-lossless",
        "0",
        "-compression_level",
        "6",
        "-q:v",
        str(quality),
        "-loop",
        "0",
        "-preset",
        "picture",
        "-an",
        "-vsync",
        "0",
        str(output_path),
    ]
    subprocess.run(cmd, check=True)


def encode_image_to_webp(input_path: Path, output_path: Path, width: int, quality: int) -> None:
    with Image.open(input_path) as im:
        rgb = im.convert("RGB")
        if rgb.width > width:
            new_h = int(rgb.height * (width / rgb.width))
            rgb = rgb.resize((width, new_h), Image.Resampling.LANCZOS)
        rgb.save(output_path, "WEBP", quality=quality, method=6)


def update_manifest(filename: str, kind: str, description: str, origin: str) -> None:
    data = {"version": 1, "assets": []}
    if MANIFEST_PATH.exists():
        data = json.loads(MANIFEST_PATH.read_text(encoding="utf-8"))
    updated = False
    entry = {
        "file": filename,
        "kind": kind,
        "source": "verified_capture",
        "origin": origin,
        "description": description,
    }
    for idx, item in enumerate(data.get("assets", [])):
        if item.get("file") == filename:
            data["assets"][idx] = entry
            updated = True
            break
    if not updated:
        data.setdefault("assets", []).append(entry)
    MANIFEST_PATH.write_text(json.dumps(data, indent=2) + "\n", encoding="utf-8")


def main() -> None:
    parser = argparse.ArgumentParser(description="Import verified Peloton capture into assets/wizard/.")
    parser.add_argument("--slot", required=True, choices=sorted(VALID_SLOTS.keys()))
    parser.add_argument("--input", required=True, type=Path, help="Input .mp4, .png, .jpg, or .webp file")
    parser.add_argument("--start", type=float, default=None, help="Optional trim start time in seconds (video)")
    parser.add_argument("--duration", type=float, default=None, help="Optional trim duration in seconds (video)")
    parser.add_argument("--width", type=int, default=880, help="Target max width in pixels (default: 880)")
    parser.add_argument("--fps", type=int, default=10, help="Animated WebP frame rate (default: 10)")
    parser.add_argument("--quality", type=int, default=78, help="WebP quality 1-100 (default: 78)")
    parser.add_argument("--origin", default="peloton_tablet_capture", help="Provenance note for manifest.json")
    args = parser.parse_args()

    if not args.input.is_file():
        raise SystemExit(f"Input file not found: {args.input}")

    OUT_DIR.mkdir(parents=True, exist_ok=True)
    filename = f"{args.slot}.webp"
    kind, description = VALID_SLOTS[args.slot]

    # Keep the bundled capture until its replacement is encoded and small enough.
    with tempfile.TemporaryDirectory(dir=OUT_DIR) as staging:
        output_path = Path(staging) / filename
        ext = args.input.suffix.lower()
        quality = args.quality
        if ext in {".mp4", ".mov", ".mkv", ".webm"}:
            encode_video_to_webp(args.input, output_path, args.start, args.duration, args.width, args.fps, quality)
            while output_path.stat().st_size > MAX_SLOT_BYTES and quality > 40:
                quality -= 10
                encode_video_to_webp(args.input, output_path, args.start, args.duration, args.width, args.fps, quality)
        else:
            encode_image_to_webp(args.input, output_path, args.width, quality)
            while output_path.stat().st_size > MAX_SLOT_BYTES and quality > 40:
                quality -= 10
                encode_image_to_webp(args.input, output_path, args.width, quality)

        size_bytes = output_path.stat().st_size
        if size_bytes > MAX_SLOT_BYTES:
            raise SystemExit(
                f"Encoded {filename} is {size_bytes / 1024:.1f} KB, exceeding the 800 KB per-capture budget. "
                "Trim duration or lower --width / --fps."
            )
        if kind == "animated_capture":
            with Image.open(output_path) as encoded:
                if getattr(encoded, "n_frames", 1) < 2:
                    raise SystemExit(f"{args.slot} needs an animation. Import a video instead of an image.")
        output_path.replace(OUT_DIR / filename)

    update_manifest(filename, kind, description, args.origin)
    print(f"Imported {filename} ({size_bytes / 1024:.1f} KB) as verified_capture.")


if __name__ == "__main__":
    main()
