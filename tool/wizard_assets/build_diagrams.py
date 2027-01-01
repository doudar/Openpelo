#!/usr/bin/env python3
"""
Builds Guided Setup Wizard WebP visual assets under assets/wizard/.

1. Rasterizes vector hardware diagrams in tool/wizard_assets/svg/*.svg at 2x
   high-DPI using headless Edge / Chrome / Chromium (or resvg / rsvg-convert),
   falling back cleanly across platforms, and encodes them to static .webp.
2. Generates development placeholder .webp files (looping animated .webp for
   Step 1 UI walkthroughs and static .webp for Step 2 authorization prompt)
   whenever a slot is not yet marked "verified_capture" in manifest.json.
"""

from __future__ import annotations

import argparse
import json
import os
import shutil
import subprocess
import tempfile
import xml.etree.ElementTree as ET
from pathlib import Path
from PIL import Image, ImageDraw, ImageFont

REPO_ROOT = Path(__file__).resolve().parents[2]
SVG_DIR = Path(__file__).resolve().parent / "svg"
OUT_DIR = REPO_ROOT / "assets" / "wizard"
MANIFEST_PATH = OUT_DIR / "manifest.json"


def find_browser() -> str | None:
    candidates = [
        shutil.which("msedge"),
        shutil.which("msedge.exe"),
        r"C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe",
        r"C:\Program Files\Microsoft\Edge\Application\msedge.exe",
        shutil.which("google-chrome"),
        shutil.which("chromium"),
        shutil.which("chromium-browser"),
        r"C:\Program Files\Google\Chrome\Application\chrome.exe",
        "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
        "/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge",
    ]
    for candidate in candidates:
        if candidate and os.path.isfile(candidate):
            return candidate
    return None


def parse_svg_size(svg_path: Path) -> tuple[int, int]:
    root = ET.parse(svg_path).getroot()
    width = root.attrib.get("width", "960").replace("px", "")
    height = root.attrib.get("height", "360").replace("px", "")
    return int(float(width)), int(float(height))


def render_welcome_hero_pillow(png_path: Path, scale: int = 2) -> None:
    # Supersample 2x above target scale for crisp anti-aliased vector shapes
    ss = scale * 2
    w, h = 960 * ss, 360 * ss
    img = Image.new("RGB", (w, h), "#F5F6F9")
    draw = ImageDraw.Draw(img)

    def s(val: float) -> int:
        return int(round(val * ss))

    # Subtle background accent circles & card border
    draw.rounded_rectangle((0, 0, w - 1, h - 1), radius=s(20), fill="#F6F7FA", outline="#E2E6EC", width=s(2))
    draw.ellipse((s(760), s(-40), s(960), s(160)), fill="#F7E4E9")
    draw.ellipse((s(20), s(210), s(200), s(390)), fill="#E7F3EE")

    # Left: Laptop running OpenPelo
    lx, ly = 80, 72
    draw.rounded_rectangle((s(lx + 24), s(ly), s(lx + 256), s(ly + 148)), radius=s(12), fill="#20252B")
    draw.rounded_rectangle((s(lx + 34), s(ly + 10), s(lx + 246), s(ly + 136)), radius=s(6), fill="#FFFFFF")
    draw.rounded_rectangle((s(lx + 34), s(ly + 10), s(lx + 246), s(ly + 36)), radius=s(6), fill="#C51F45")
    draw.rectangle((s(lx + 34), s(ly + 26), s(lx + 246), s(ly + 36)), fill="#C51F45")
    draw.ellipse((s(lx + 44), s(ly + 18), s(lx + 54), s(ly + 28)), fill="#FFFFFF")
    draw.rounded_rectangle((s(lx + 60), s(ly + 19), s(lx + 140), s(ly + 27)), radius=s(4), fill="#FFFFFF")

    # Stepper inside laptop
    for idx, (cx, col) in enumerate([(62, "#188A5A"), (114, "#188A5A"), (166, "#C51F45"), (216, "#D8DCE1")]):
        if idx < 3:
            next_col = "#188A5A" if idx == 0 else ("#C51F45" if idx == 1 else "#D8DCE1")
            draw.line([(s(lx + cx + 9), s(ly + 54)), (s(lx + cx + 43), s(ly + 54))], fill=next_col, width=s(3))
        draw.ellipse((s(lx + cx - 9), s(ly + 45), s(lx + cx + 9), s(ly + 63)), fill=col)

    for ry in (74, 102):
        draw.rounded_rectangle((s(lx + 48), s(ly + ry), s(lx + 232), s(ly + ry + 20)), radius=s(5), fill="#F3F5F7")
        draw.rounded_rectangle((s(lx + 54), s(ly + ry + 6), s(lx + 62), s(ly + ry + 14)), radius=s(2), fill="#C51F45")
        draw.rounded_rectangle((s(lx + 68), s(ly + ry + 6), s(lx + 178), s(ly + ry + 13)), radius=s(3), fill="#45515D")

    draw.polygon(
        [(s(lx + 4), s(ly + 148)), (s(lx + 276), s(ly + 148)), (s(lx + 264), s(ly + 162)), (s(lx + 16), s(ly + 162))],
        fill="#45515D",
    )
    draw.text((s(lx + 34), s(ly + 178)), "Your Computer or Host Phone", fill="#20252B", font=_load_font(s(14), bold=True))
    draw.text((s(lx + 68), s(ly + 200)), "OpenPelo Guided Setup", fill="#59636E", font=_load_font(s(12)))

    # Center bridge
    bx, by = 368, 136
    for seg in range(0, 185, 16):
        draw.line([(s(bx + seg), s(by + 32)), (s(bx + min(seg + 9, 185)), s(by + 32))], fill="#C51F45", width=s(4))
    draw.polygon([(s(bx + 186), s(by + 23)), (s(bx + 204), s(by + 32)), (s(bx + 186), s(by + 41))], fill="#C51F45")
    draw.rounded_rectangle((s(bx + 30), s(by + 4), s(bx + 168), s(by + 60)), radius=s(28), fill="#FFFFFF", outline="#D8DCE1", width=s(2))
    draw.ellipse((s(bx + 42), s(by + 16), s(bx + 74), s(by + 48)), fill="#F9D9E0")
    draw.text((s(bx + 46), s(by + 23)), "USB", fill="#C51F45", font=_load_font(s(12), bold=True))
    draw.text((s(bx + 82), s(by + 15)), "Step-by-Step", fill="#20252B", font=_load_font(s(12), bold=True))
    draw.text((s(bx + 82), s(by + 33)), "+ Wi-Fi ADB", fill="#188A5A", font=_load_font(s(11), bold=True))

    # Right: Peloton Touchscreen with unlocked app tiles
    px, py = 584, 48
    draw.rounded_rectangle((s(px + 132), s(py + 184), s(px + 164), s(py + 220)), radius=s(4), fill="#45515D")
    draw.polygon(
        [(s(px + 96), s(py + 220)), (s(px + 200), s(py + 220)), (s(px + 212), s(py + 230)), (s(px + 84), s(py + 230))],
        fill="#20252B",
    )
    draw.rounded_rectangle((s(px), s(py), s(px + 296), s(py + 186)), radius=s(16), fill="#161A1F", outline="#45515D", width=s(2))
    draw.rounded_rectangle((s(px + 12), s(py + 12), s(px + 284), s(py + 174)), radius=s(8), fill="#232B35")
    draw.text((s(px + 24), s(py + 18)), "Your Bike, Your Apps", fill="#B8C2CC", font=_load_font(s(11), bold=True))
    draw.rounded_rectangle((s(px + 212), s(py + 18), s(px + 272), s(py + 34)), radius=s(8), fill="#188A5A")
    draw.text((s(px + 224), s(py + 20)), "READY", fill="#FFFFFF", font=_load_font(s(10), bold=True))

    tiles = [
        (24, 42, "#C51F45", "Peloton"),
        (111, 42, "#1E6B9B", "SmartSpin2k"),
        (198, 42, "#188A5A", "Grupetto"),
        (24, 106, "#3949AB", "Bike Studio"),
        (111, 106, "#E66A00", "Moonlight"),
        (198, 106, "#5C359E", "Firefox +"),
    ]
    for tx, ty, col, label in tiles:
        draw.rounded_rectangle((s(px + tx), s(py + ty), s(px + tx + 74), s(py + ty + 54)), radius=s(10), fill=col)
        draw.text((s(px + tx + 8), s(py + ty + 20)), label, fill="#FFFFFF", font=_load_font(s(10), bold=True))

    draw.text((s(px + 24), s(py + 242)), "Peloton Bike & Bike+ Touchscreen", fill="#20252B", font=_load_font(s(14), bold=True))
    draw.text((s(px + 22), s(py + 264)), "Keep Peloton Home + launch third-party apps", fill="#59636E", font=_load_font(s(12)))

    out = img.resize((960 * scale, 360 * scale), Image.Resampling.LANCZOS)
    out.save(png_path)


def render_ports_comparison_pillow(png_path: Path, scale: int = 2) -> None:
    ss = scale * 2
    w, h = 980 * ss, 470 * ss
    img = Image.new("RGB", (w, h), "#F7F8FA")
    draw = ImageDraw.Draw(img)

    def s(val: float) -> int:
        return int(round(val * ss))

    # Left Card: Peloton Bike (Original)
    lx, ly = 24, 22
    draw.rounded_rectangle((s(lx), s(ly), s(lx + 452), s(ly + 296)), radius=s(14), fill="#FFFFFF", outline="#D8DCE1", width=s(2))
    draw.rounded_rectangle((s(lx), s(ly), s(lx + 452), s(ly + 44)), radius=s(14), fill="#45515D")
    draw.rectangle((s(lx), s(ly + 28), s(lx + 452), s(ly + 44)), fill="#45515D")
    draw.text((s(lx + 20), s(ly + 11)), "Peloton Bike (Original)", fill="#FFFFFF", font=_load_font(s(16), bold=True))
    draw.rounded_rectangle((s(lx + 328), s(ly + 10), s(lx + 436), s(ly + 34)), radius=s(12), fill="#5F6D7C")
    draw.text((s(lx + 346), s(ly + 14)), "Micro-USB", fill="#FFFFFF", font=_load_font(s(12), bold=True))

    draw.rounded_rectangle((s(lx + 76), s(ly + 66), s(lx + 376), s(ly + 222)), radius=s(12), fill="#232A31", outline="#59636E", width=s(2))
    draw.text((s(lx + 146), s(ly + 88)), "Back / Bottom Edge of Tablet", fill="#B8C2CC", font=_load_font(s(12)))
    draw.rounded_rectangle((s(lx + 192), s(ly + 118), s(lx + 260), s(ly + 166)), radius=s(6), fill="#37414C")
    draw.ellipse((s(lx + 204), s(ly + 190), s(lx + 248), s(ly + 234)), fill="#1F5F43")
    draw.rounded_rectangle((s(lx + 210), s(ly + 205), s(lx + 242), s(ly + 219)), radius=s(3), fill="#188A5A", outline="#FFFFFF", width=s(2))

    draw.rounded_rectangle((s(lx + 28), s(ly + 242), s(lx + 424), s(ly + 282)), radius=s(8), fill="#E8F5EE", outline="#188A5A", width=s(1.5))
    draw.text((s(lx + 44), s(ly + 253)), "Plug Micro-USB data cable into tablet port", fill="#145E3D", font=_load_font(s(13), bold=True))

    # Right Card: Peloton Bike+
    rx, ry = 504, 22
    draw.rounded_rectangle((s(rx), s(ry), s(rx + 452), s(ry + 296)), radius=s(14), fill="#FFFFFF", outline="#D8DCE1", width=s(2))
    draw.rounded_rectangle((s(rx), s(ry), s(rx + 452), s(ry + 44)), radius=s(14), fill="#C51F45")
    draw.rectangle((s(rx), s(ry + 28), s(rx + 452), s(ry + 44)), fill="#C51F45")
    draw.text((s(rx + 20), s(ry + 11)), "Peloton Bike+", fill="#FFFFFF", font=_load_font(s(16), bold=True))
    draw.rounded_rectangle((s(rx + 324), s(ry + 10), s(rx + 436), s(ry + 34)), radius=s(12), fill="#9A1634")
    draw.text((s(rx + 338), s(ry + 14)), "USB-C Data", fill="#FFFFFF", font=_load_font(s(12), bold=True))

    draw.rounded_rectangle((s(rx + 76), s(ry + 66), s(rx + 376), s(ry + 222)), radius=s(12), fill="#232A31", outline="#59636E", width=s(2))
    draw.text((s(rx + 168), s(ry + 80)), "Back of Touchscreen", fill="#B8C2CC", font=_load_font(s(12)))

    # Bike+ back-of-screen USB-C DATA port
    draw.ellipse((s(rx + 244), s(ry + 122), s(rx + 292), s(ry + 170)), fill="#1F5F43")
    draw.rounded_rectangle((s(rx + 252), s(ry + 139), s(rx + 284), s(ry + 153)), radius=s(6), fill="#188A5A", outline="#FFFFFF", width=s(2))
    draw.text((s(rx + 210), s(ry + 106)), "USB-C DATA PORT (USE THIS)", fill="#7CE8B4", font=_load_font(s(11), bold=True))

    # Bike+ bottom POWER port
    draw.rounded_rectangle((s(rx + 146), s(ry + 204), s(rx + 178), s(ry + 218)), radius=s(6), fill="#BA1A1A", outline="#FFFFFF", width=s(1.5))
    draw.text((s(rx + 110), s(ry + 186)), "POWER PORT (KEEP POWER)", fill="#FF8A80", font=_load_font(s(10), bold=True))

    draw.rounded_rectangle((s(rx + 24), s(ry + 236), s(rx + 428), s(ry + 284)), radius=s(8), fill="#E8F5EE", outline="#188A5A", width=s(1.5))
    draw.text((s(rx + 36), s(ry + 242)), "Use back-of-screen USB-C DATA port (leave power in)", fill="#145E3D", font=_load_font(s(12), bold=True))
    draw.text((s(rx + 36), s(ry + 261)), "Do not use the power port for computer data", fill="#BA1A1A", font=_load_font(s(11), bold=True))

    # Bottom Banner: Data-Transfer Cable Warning
    bx, by = 24, 336
    draw.rounded_rectangle((s(bx), s(by), s(bx + 932), s(by + 112)), radius=s(14), fill="#FFF8EE", outline="#C77700", width=s(2))
    draw.rounded_rectangle((s(bx + 18), s(by + 18), s(bx + 62), s(by + 62)), radius=s(10), fill="#FFE0B8")
    draw.text((s(bx + 34), s(by + 23)), "!", fill="#9E5B00", font=_load_font(s(26), bold=True))
    draw.text((s(bx + 78), s(by + 16)), "Important: Use a Data-Transfer USB Cable (Not Charge-Only)", fill="#20252B", font=_load_font(s(15), bold=True))
    draw.text(
        (s(bx + 78), s(by + 40)),
        "Charge-only cables carry power wires only and fail silently — your computer will never detect the Peloton.",
        fill="#45515D",
        font=_load_font(s(12)),
    )
    draw.rounded_rectangle((s(bx + 78), s(by + 68), s(bx + 462), s(by + 98)), radius=s(7), fill="#E8F5EE", outline="#188A5A", width=s(1.2))
    draw.text((s(bx + 92), s(by + 74)), "YES: Data + Charge Cable (phone sync cable)", fill="#145E3D", font=_load_font(s(12), bold=True))
    draw.rounded_rectangle((s(bx + 478), s(by + 68), s(bx + 912), s(by + 98)), radius=s(7), fill="#FDECEA", outline="#BA1A1A", width=s(1.2))
    draw.text((s(bx + 492), s(by + 74)), "NO: Charge-Only Cable (bundled with lights/fans)", fill="#BA1A1A", font=_load_font(s(12), bold=True))

    out = img.resize((980 * scale, 470 * scale), Image.Resampling.LANCZOS)
    out.save(png_path)


def rasterize_svg_to_png(svg_path: Path, png_path: Path, scale: int = 2) -> None:
    width, height = parse_svg_size(svg_path)
    out_w, out_h = width * scale, height * scale

    resvg = shutil.which("resvg")
    if resvg:
        subprocess.run(
            [resvg, "-w", str(out_w), "-h", str(out_h), str(svg_path), str(png_path)],
            check=True,
        )
        return

    rsvg = shutil.which("rsvg-convert")
    if rsvg:
        subprocess.run(
            [rsvg, "-w", str(out_w), "-h", str(out_h), "-o", str(png_path), str(svg_path)],
            check=True,
        )
        return

    browser = find_browser()
    if browser:
        svg_text = svg_path.read_text(encoding="utf-8")
        html = f"""<!doctype html>
<html>
<head>
<meta charset="utf-8">
<style>
  html, body {{
    margin: 0;
    padding: 0;
    width: {width}px;
    height: {height}px;
    overflow: hidden;
    background: #F7F8FA;
  }}
  svg {{
    display: block;
    width: {width}px;
    height: {height}px;
  }}
</style>
</head>
<body>{svg_text}</body>
</html>
"""
        try:
            with tempfile.TemporaryDirectory() as tmp:
                html_file = Path(tmp) / "render.html"
                profile_dir = Path(tmp) / "profile"
                profile_dir.mkdir(parents=True, exist_ok=True)
                html_file.write_text(html, encoding="utf-8")
                cmd = [
                    browser,
                    "--headless",
                    "--no-sandbox",
                    "--disable-gpu",
                    "--hide-scrollbars",
                    "--no-first-run",
                    "--no-default-browser-check",
                    f"--user-data-dir={profile_dir}",
                    f"--force-device-scale-factor={scale}",
                    f"--window-size={width},{height + 120}",
                    f"--screenshot={png_path}",
                    html_file.as_uri(),
                ]
                subprocess.run(cmd, check=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=15)
            if png_path.is_file():
                with Image.open(png_path) as im:
                    cropped = im.crop((0, 0, out_w, out_h))
                    cropped.save(png_path)
                return
        except Exception:
            pass

    if svg_path.name == "welcome_hero.svg":
        render_welcome_hero_pillow(png_path, scale=scale)
    elif svg_path.name == "peloton_ports_comparison.svg":
        render_ports_comparison_pillow(png_path, scale=scale)
    else:
        raise RuntimeError(f"Could not rasterize {svg_path.name}")


def build_svg_diagrams() -> list[dict]:
    diagrams = [
        ("welcome_hero.svg", "welcome_hero.webp", "Welcome screen hero diagram"),
        (
            "peloton_ports_comparison.svg",
            "peloton_ports_comparison.webp",
            "Peloton Bike vs Bike+ USB data port and data-cable comparison",
        ),
    ]
    entries = []
    with tempfile.TemporaryDirectory() as tmp:
        for svg_name, webp_name, description in diagrams:
            svg_path = SVG_DIR / svg_name
            png_path = Path(tmp) / f"{svg_name}.png"
            webp_path = OUT_DIR / webp_name
            rasterize_svg_to_png(svg_path, png_path, scale=2)
            with Image.open(png_path) as im:
                im.convert("RGB").save(webp_path, "WEBP", quality=90, method=6)
            entries.append(
                {
                    "file": webp_name,
                    "kind": "static_diagram",
                    "source": "vector_diagram",
                    "svg_source": f"tool/wizard_assets/svg/{svg_name}",
                    "description": description,
                }
            )
    return entries


def _load_font(size: int, bold: bool = False) -> ImageFont.FreeTypeFont | ImageFont.ImageFont:
    candidates = (
        [
            r"C:\Windows\Fonts\segoeuib.ttf",
            "/System/Library/Fonts/Supplemental/Arial Bold.ttf",
            "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf",
        ]
        if bold
        else [
            r"C:\Windows\Fonts\segoeui.ttf",
            "/System/Library/Fonts/Supplemental/Arial.ttf",
            "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
        ]
    )
    for path in candidates:
        if os.path.isfile(path):
            return ImageFont.truetype(path, size=size)
    return ImageFont.load_default()


def _base_tablet_canvas(title: str, subtitle: str) -> tuple[Image.Image, ImageDraw.ImageDraw]:
    w, h = 880, 500
    img = Image.new("RGB", (w, h), "#1A1F26")
    draw = ImageDraw.Draw(img)
    # Bezel & screen area
    draw.rounded_rectangle((16, 16, w - 16, h - 16), radius=20, fill="#242B35", outline="#45515D", width=2)
    # Top status bar
    draw.rounded_rectangle((18, 18, w - 18, 66), radius=18, fill="#15191F")
    draw.rectangle((18, 46, w - 18, 66), fill="#15191F")
    f_title = _load_font(20, bold=True)
    f_sub = _load_font(14, bold=False)
    f_badge = _load_font(12, bold=True)
    draw.text((38, 30), title, fill="#FFFFFF", font=f_title)
    draw.text((38, 76), subtitle, fill="#B8C2CC", font=f_sub)
    # Explicit placeholder preview badge
    draw.rounded_rectangle((w - 220, 27, w - 34, 55), radius=8, fill="#3B2E1E", outline="#C77700", width=1)
    draw.text((w - 204, 33), "ILLUSTRATED PREVIEW", fill="#FFD587", font=f_badge)
    return img, draw


def build_step1_device_settings() -> Image.Image:
    frames = []
    f_bold = _load_font(19, bold=True)
    f_reg = _load_font(16, bold=False)
    for step in range(3):
        img, draw = _base_tablet_canvas(
            "Peloton Screen -> Top-Right Settings",
            "Step 1.1: Tap the top-right menu / Settings icon, then tap Device Settings",
        )
        # Top-right three dots icon button
        hi_dots = step == 0
        draw.rounded_rectangle(
            (780, 104, 836, 156),
            radius=12,
            fill="#C51F45" if hi_dots else "#323B48",
            outline="#FFFFFF" if hi_dots else "#59636E",
            width=3 if hi_dots else 1,
        )
        for cy in (118, 130, 142):
            draw.ellipse((804, cy - 3, 812, cy + 3), fill="#FFFFFF")

        if step >= 1:
            # Dropdown menu card
            draw.rounded_rectangle((510, 166, 836, 366), radius=14, fill="#FFFFFF", outline="#D8DCE1", width=2)
            items = [
                ("Wi-Fi & Network", False),
                ("Bluetooth Audio", False),
                ("Device Settings", step == 2),
                ("About Peloton", False),
            ]
            for idx, (label, active) in enumerate(items):
                y0 = 180 + idx * 44
                if active:
                    draw.rounded_rectangle((522, y0, 824, y0 + 38), radius=8, fill="#F9D9E0", outline="#C51F45", width=2)
                draw.text(
                    (540, y0 + 8),
                    label,
                    fill="#C51F45" if active else "#20252B",
                    font=f_bold if active else f_reg,
                )
                if active:
                    draw.ellipse((788, y0 + 9, 810, y0 + 31), fill="#C51F45")
        frames.append(img)
    return frames


def build_step1_build_number() -> list[Image.Image]:
    frames = []
    f_bold = _load_font(19, bold=True)
    f_reg = _load_font(16, bold=False)
    f_toast = _load_font(17, bold=True)
    taps = [(1, "Tap Build number 7 times (1 / 7)"), (4, "Keep tapping Build number (4 / 7)"), (7, "You are now a developer!")]
    for count, toast in taps:
        img, draw = _base_tablet_canvas(
            "Device Settings -> About Tablet",
            "Step 1.2: Scroll to Build number and tap it 7 times rapidly",
        )
        rows = [
            ("Device name", "Peloton Touchscreen"),
            ("Android version", "Android"),
            ("Security patch level", "Installed"),
            ("Build number", "PLTN-RELEASE-BUILD (Tap 7x)"),
        ]
        for idx, (k, v) in enumerate(rows):
            y0 = 118 + idx * 68
            is_build = idx == 3
            draw.rounded_rectangle(
                (44, y0, 836, y0 + 58),
                radius=10,
                fill="#3A1D28" if is_build else "#2D3642",
                outline="#C51F45" if is_build else "#3F4B5B",
                width=3 if is_build else 1,
            )
            draw.text((64, y0 + 9), k, fill="#FFFFFF", font=f_bold if is_build else f_reg)
            draw.text((64, y0 + 33), v, fill="#FFD9E2" if is_build else "#B8C2CC", font=_load_font(14))
            if is_build:
                badge_color = "#188A5A" if count == 7 else "#C51F45"
                draw.rounded_rectangle((690, y0 + 13, 816, y0 + 45), radius=16, fill=badge_color)
                draw.text((714, y0 + 18), f"Tap {count} / 7", fill="#FFFFFF", font=_load_font(15, bold=True))

        # Bottom Android toast pill
        toast_bg = "#188A5A" if count == 7 else "#20252B"
        draw.rounded_rectangle((220, 416, 660, 462), radius=23, fill=toast_bg, outline="#FFFFFF", width=1)
        draw.text((260, 428), toast, fill="#FFFFFF", font=f_toast)
        frames.append(img)
    return frames


def build_step1_usb_debugging() -> list[Image.Image]:
    frames = []
    f_bold = _load_font(19, bold=True)
    f_reg = _load_font(15, bold=False)
    for enabled in (False, True):
        img, draw = _base_tablet_canvas(
            "Device Settings -> Developer Options",
            "Step 1.3: Open Developer options and toggle USB debugging ON",
        )
        rows = [
            ("Developer options", "On", True, False),
            ("Stay awake", "Screen will never sleep while charging", False, False),
            ("USB debugging", "Debug mode when USB is connected", enabled, True),
        ]
        for idx, (title, desc, state_on, highlight) in enumerate(rows):
            y0 = 126 + idx * 88
            border = "#188A5A" if (highlight and state_on) else ("#C51F45" if highlight else "#3F4B5B")
            bg = "#1E352D" if (highlight and state_on) else "#2D3642"
            draw.rounded_rectangle((44, y0, 836, y0 + 74), radius=12, fill=bg, outline=border, width=3 if highlight else 1)
            draw.text((66, y0 + 13), title, fill="#FFFFFF", font=f_bold)
            draw.text((66, y0 + 42), desc, fill="#B8C2CC", font=f_reg)
            # Toggle switch
            sw_x0, sw_y0 = 742, y0 + 22
            track_color = "#188A5A" if state_on else "#59636E"
            draw.rounded_rectangle((sw_x0, sw_y0, sw_x0 + 62, sw_y0 + 30), radius=15, fill=track_color)
            knob_x = sw_x0 + 35 if state_on else sw_x0 + 3
            draw.ellipse((knob_x, sw_y0 + 3, knob_x + 24, sw_y0 + 27), fill="#FFFFFF")

        status = "USB debugging is ON — Ready to connect cable" if enabled else "Tap the USB debugging switch to turn it ON"
        draw.rounded_rectangle((170, 414, 710, 458), radius=22, fill="#188A5A" if enabled else "#323B48")
        draw.text((215, 426), status, fill="#FFFFFF", font=_load_font(16, bold=True))
        frames.append(img)
    return frames


def build_step2_authorize_prompt() -> Image.Image:
    img, draw = _base_tablet_canvas(
        "On Your Peloton Touchscreen",
        "Step 2: Check 'Always allow from this computer' and tap Allow",
    )
    # Modal dialog card
    draw.rounded_rectangle((140, 114, 740, 438), radius=16, fill="#FFFFFF", outline="#D8DCE1", width=2)
    draw.text((176, 140), "Allow USB debugging?", fill="#20252B", font=_load_font(23, bold=True))
    draw.text(
        (176, 184),
        "The computer's RSA key fingerprint is:",
        fill="#45515D",
        font=_load_font(16),
    )
    draw.rounded_rectangle((176, 214, 704, 256), radius=8, fill="#F3F5F7", outline="#D8DCE1", width=1)
    draw.text((192, 226), "9F:4C:2A:81:7B:E0:11:5D:3A:64:C8:09:4E:22:B1:77", fill="#20252B", font=_load_font(15, bold=True))

    # Checked box
    draw.rounded_rectangle((176, 278, 704, 328), radius=10, fill="#E8F5EE", outline="#188A5A", width=2)
    draw.rounded_rectangle((192, 291, 218, 317), radius=5, fill="#188A5A")
    draw.line([(197, 304), (203, 311), (214, 296)], fill="#FFFFFF", width=3)
    draw.text((232, 292), "Always allow from this computer", fill="#145E3D", font=_load_font(17, bold=True))

    # Cancel / Allow buttons
    draw.rounded_rectangle((454, 364, 566, 412), radius=8, fill="#F3F5F7")
    draw.text((484, 377), "Cancel", fill="#59636E", font=_load_font(16, bold=True))

    draw.rounded_rectangle((582, 364, 704, 412), radius=8, fill="#C51F45")
    draw.text((618, 377), "Allow", fill="#FFFFFF", font=_load_font(17, bold=True))
    return img


def save_animated_webp(frames: list[Image.Image], path: Path, duration_ms: int = 1300) -> None:
    frames[0].save(
        path,
        "WEBP",
        save_all=True,
        append_images=frames[1:],
        duration=duration_ms,
        loop=0,
        quality=88,
        method=6,
    )


def main() -> None:
    parser = argparse.ArgumentParser(description="Build wizard WebP diagrams and placeholder captures.")
    parser.add_argument(
        "--force-placeholders",
        action="store_true",
        help="Regenerate tablet capture slots even if manifest marks them verified_capture.",
    )
    args = parser.parse_args()

    OUT_DIR.mkdir(parents=True, exist_ok=True)
    existing_sources: dict[str, dict] = {}
    if MANIFEST_PATH.exists():
        try:
            data = json.loads(MANIFEST_PATH.read_text(encoding="utf-8"))
            for item in data.get("assets", []):
                existing_sources[item["file"]] = item
        except Exception:
            pass

    assets_manifest = build_svg_diagrams()

    capture_specs = [
        (
            "step1_device_settings.webp",
            "animated_capture",
            "Peloton top-right menu -> Device Settings",
            lambda p: save_animated_webp(build_step1_device_settings(), p),
        ),
        (
            "step1_build_number.webp",
            "animated_capture",
            "Device Settings -> About tablet -> tap Build number 7 times",
            lambda p: save_animated_webp(build_step1_build_number(), p),
        ),
        (
            "step1_usb_debugging.webp",
            "animated_capture",
            "Developer options -> toggle USB debugging ON",
            lambda p: save_animated_webp(build_step1_usb_debugging(), p),
        ),
        (
            "step2_authorize_prompt.webp",
            "static_capture",
            "Android Allow USB debugging authorization prompt",
            lambda p: build_step2_authorize_prompt().save(p, "WEBP", quality=90, method=6),
        ),
    ]

    for filename, kind, description, generator in capture_specs:
        out_path = OUT_DIR / filename
        prev = existing_sources.get(filename)
        if (
            not args.force_placeholders
            and prev
            and prev.get("source") == "verified_capture"
            and out_path.exists()
        ):
            assets_manifest.append(prev)
            continue
        generator(out_path)
        assets_manifest.append(
            {
                "file": filename,
                "kind": kind,
                "source": "placeholder",
                "description": description,
            }
        )

    MANIFEST_PATH.write_text(
        json.dumps({"version": 1, "assets": assets_manifest}, indent=2) + "\n",
        encoding="utf-8",
    )
    total_kb = sum((OUT_DIR / item["file"]).stat().st_size for item in assets_manifest) / 1024.0
    print(f"Built {len(assets_manifest)} wizard WebP assets in {OUT_DIR} ({total_kb:.1f} KB total).")


if __name__ == "__main__":
    main()
