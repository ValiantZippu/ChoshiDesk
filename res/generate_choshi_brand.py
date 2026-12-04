#!/usr/bin/env python3
"""Generate the ChoshiDesk (澄視デスク) brand set.

The mark is genuine brush calligraphy drawn from Yuji Syuku (SIL Open Font
License 1.1), converted to outlines for SVG and rendered with Pillow for the
platform icon sizes. Run from the repository root:

    python res/generate_choshi_brand.py

Set CHOSHI_BRUSH_FONT to a local YujiSyuku-Regular.ttf to build offline.
The script downloads the font to the OS temp directory when needed.
"""

from __future__ import annotations

import os
import tempfile
import urllib.request
from pathlib import Path

from fontTools.pens.svgPathPen import SVGPathPen
from fontTools.pens.boundsPen import BoundsPen
from fontTools.ttLib import TTFont
from PIL import Image, ImageDraw, ImageFont

ROOT = Path(__file__).resolve().parent.parent
FONT_URL = (
    "https://github.com/google/fonts/raw/main/ofl/yujisyuku/"
    "YujiSyuku-Regular.ttf"
)

INK = (10, 10, 11, 255)
PAPER = (244, 244, 244, 255)
TRANSPARENT = (0, 0, 0, 0)


def brush_font() -> Path:
    candidate = os.environ.get("CHOSHI_BRUSH_FONT")
    if candidate and Path(candidate).is_file():
        return Path(candidate)
    cached = Path(tempfile.gettempdir()) / "choshi-brand" / "YujiSyuku-Regular.ttf"
    if not cached.is_file():
        cached.parent.mkdir(parents=True, exist_ok=True)
        print(f"downloading brush face -> {cached}")
        urllib.request.urlretrieve(FONT_URL, cached)
    return cached


def glyph_outline(font: TTFont, char: str) -> tuple[str, tuple[float, float, float, float]]:
    glyph_set = font.getGlyphSet()
    name = font.getBestCmap()[ord(char)]
    bounds = BoundsPen(glyph_set)
    glyph_set[name].draw(bounds)
    if bounds.bounds is None:
        raise RuntimeError(f"{char} has no outline")
    pen = SVGPathPen(glyph_set, ntos=lambda value: f"{value:.2f}")
    glyph_set[name].draw(pen)
    return pen.getCommands(), bounds.bounds


def glyph_svg(
    font: TTFont,
    char: str,
    x: float,
    y: float,
    height: float,
) -> tuple[str, float]:
    path, (x_min, y_min, x_max, y_max) = glyph_outline(font, char)
    scale = height / (y_max - y_min)
    width = (x_max - x_min) * scale
    transform = (
        f"translate({x - x_min * scale:.2f} {y + y_max * scale:.2f}) "
        f"scale({scale:.5f} -{scale:.5f})"
    )
    return f'<path transform="{transform}" d="{path}"/>', width


def svg_document(
    view_box: str,
    body: str,
    fill: str | None,
    background: str | None = None,
) -> str:
    paint = f' fill="{fill}"' if fill else ' fill="currentColor"'
    backdrop = ""
    if background is not None:
        backdrop = (
            f'  <rect width="1024" height="1024" rx="224" fill="{background}"/>\n'
        )
        paint = ' fill="#F4F4F4"'
    return (
        '<svg xmlns="http://www.w3.org/2000/svg" '
        f'viewBox="{view_box}" role="img" aria-label="ChoshiDesk 澄視">\n'
        f"{backdrop}"
        f"<g{paint}>\n"
        f"{body}\n"
        "  </g>\n"
        "</svg>\n"
    )


def write_svgs(font: TTFont) -> None:
    # Vertical seal: two characters stacked, used for application and favicon.
    seal = []
    glyph_height = 386.0
    gap = 58.0
    y = 66.0
    width = 0.0
    for char in "澄視":
        _, measured = glyph_svg(font, char, 0.0, 0.0, glyph_height)
        x = (1024.0 - measured) / 2.0
        path, measured = glyph_svg(font, char, x, y, glyph_height)
        seal.append(f"    {path}")
        width = max(width, measured)
        y += glyph_height + gap
    seal_body = "\n".join(seal)

    # Wide lockup: the same two characters side by side.
    lockup = []
    x = 34.0
    for char in "澄視":
        path, measured = glyph_svg(font, char, x, 38.0, 464.0)
        lockup.append(f"    {path}")
        x += measured + 38.0
    lock_body = "\n".join(lockup)
    lock_width = int(x + 2)
    lock_height = 542

    targets = {
        ROOT / "res" / "choshi_mark.svg": (seal_body, "0 0 1024 1024", None),
        ROOT / "res" / "choshi_mark_black.svg": (seal_body, "0 0 1024 1024", "#0A0A0B"),
        ROOT / "res" / "choshi_mark_white.svg": (seal_body, "0 0 1024 1024", "#F4F4F4"),
        ROOT / "res" / "choshi_logo.svg": (lock_body, f"0 0 {lock_width} {lock_height}", None),
        ROOT / "res" / "choshi_logo_black.svg": (lock_body, f"0 0 {lock_width} {lock_height}", "#0A0A0B"),
        ROOT / "res" / "choshi_logo_white.svg": (lock_body, f"0 0 {lock_width} {lock_height}", "#F4F4F4"),
        ROOT / "res" / "choshi_app_icon.svg": (seal_body, "0 0 1024 1024", None, "#0A0A0B"),
        ROOT / "website" / "assets" / "images" / "choshi-mark.svg": (seal_body, "0 0 1024 1024", None),
        ROOT / "website" / "assets" / "images" / "choshi-app-icon.svg": (seal_body, "0 0 1024 1024", None, "#0A0A0B"),
        ROOT / "website" / "assets" / "images" / "choshi-logo.svg": (lock_body, f"0 0 {lock_width} {lock_height}", None),
        ROOT / "website" / "assets" / "logo.svg": (lock_body, f"0 0 {lock_width} {lock_height}", None),
        ROOT / "website" / "assets" / "logo-dark.svg": (lock_body, f"0 0 {lock_width} {lock_height}", "#F4F4F4"),
        ROOT / "flutter" / "assets" / "choshi_mark.svg": (seal_body, "0 0 1024 1024", None),
        ROOT / "flutter" / "assets" / "choshi_mark_white.svg": (seal_body, "0 0 1024 1024", "#F4F4F4"),
        ROOT / "flutter" / "assets" / "choshi_logo.svg": (lock_body, f"0 0 {lock_width} {lock_height}", None),
        ROOT / "flutter" / "assets" / "choshi_logo_white.svg": (lock_body, f"0 0 {lock_width} {lock_height}", "#F4F4F4"),
    }
    for path, spec in targets.items():
        body, view_box, fill, *rest = spec
        background = rest[0] if rest else None
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(
            svg_document(view_box, body, fill, background), encoding="utf-8"
        )
    print(f"wrote {len(targets)} SVG files")


def render_text_mark(font_path: Path, size: int, color=255, vertical=True) -> Image.Image:
    """Render 澄視 tightly centered on a transparent square."""
    # Render at 4x and downscale for crisp antialiasing.
    scale = 4
    canvas = Image.new("RGBA", (size * scale, size * scale), TRANSPARENT)
    font = ImageFont.truetype(str(font_path), int(size * scale * 0.54))
    chars = "澄視" if vertical else "澄視"
    pieces = []
    for char in chars:
        bounds = font.getbbox(char)
        glyph = Image.new("RGBA", (bounds[2] - bounds[0], bounds[3] - bounds[1]), TRANSPARENT)
        ImageDraw.Draw(glyph).text(
            (-bounds[0], -bounds[1]), char, font=font, fill=(color, color, color, 255)
        )
        pieces.append(glyph)
    if vertical:
        gap = int(size * scale * 0.035)
        total = sum(p.height for p in pieces) + gap
        y = (canvas.height - total) // 2
        for piece in pieces:
            x = (canvas.width - piece.width) // 2
            canvas.alpha_composite(piece, (x, y))
            y += piece.height + gap
    else:
        gap = int(size * scale * 0.02)
        total = sum(p.width for p in pieces) + gap
        x = (canvas.width - total) // 2
        for piece in pieces:
            y = (canvas.height - piece.height) // 2
            canvas.alpha_composite(piece, (x, y))
            x += piece.width + gap
    return canvas.resize((size, size), Image.Resampling.LANCZOS)


def rounded_tile(size: int, radius_ratio: float = 0.22) -> Image.Image:
    tile = Image.new("RGBA", (size, size), TRANSPARENT)
    draw = ImageDraw.Draw(tile)
    radius = max(2, int(size * radius_ratio))
    draw.rounded_rectangle(
        (0, 0, size - 1, size - 1),
        radius=radius,
        fill=INK,
        outline=(42, 42, 42, 255),
        width=max(1, size // 96),
    )
    return tile


def app_icon(font_path: Path, size: int, transparent: bool = False) -> Image.Image:
    if transparent:
        return render_text_mark(font_path, size, vertical=True)
    tile = rounded_tile(size)
    mark = render_text_mark(font_path, int(size * 0.74), vertical=True)
    tile.alpha_composite(mark, ((size - mark.width) // 2, (size - mark.height) // 2))
    return tile


def wide_mark(font_path: Path, width: int, color: int) -> Image.Image:
    scale = 4
    text = render_wide(font_path, width * scale, color)
    height = max(1, round(width * text.height / text.width))
    return text.resize((width, height), Image.Resampling.LANCZOS)


def render_wide(font_path: Path, width: int, color: int) -> Image.Image:
    font = ImageFont.truetype(str(font_path), int(width * 0.34))
    pieces = []
    for char in "澄視":
        bounds = font.getbbox(char)
        glyph = Image.new("RGBA", (bounds[2] - bounds[0], bounds[3] - bounds[1]), TRANSPARENT)
        ImageDraw.Draw(glyph).text(
            (-bounds[0], -bounds[1]), char, font=font, fill=(color, color, color, 255)
        )
        pieces.append(glyph)
    gap = int(width * 0.025)
    height = max(p.height for p in pieces)
    canvas = Image.new("RGBA", (width, height), TRANSPARENT)
    total = sum(p.width for p in pieces) + gap
    x = (width - total) // 2
    for piece in pieces:
        canvas.alpha_composite(piece, (x, (height - piece.height) // 2))
        x += piece.width + gap
    return canvas


def write_pngs(font_path: Path) -> None:
    res = ROOT / "res"
    assets = ROOT / "flutter" / "assets"

    # macOS/Linux icon sizes and the source app icon.
    for size in (16, 32, 48, 64, 128, 256, 512, 1024):
        app_icon(font_path, size).save(res / f"app_icon_{size}.png")
    app_icon(font_path, 1024).save(res / "icon.png")
    app_icon(font_path, 512).save(res / "icon_512.png")
    app_icon(font_path, 128).save(res / "128x128.png")
    app_icon(font_path, 256).save(res / "128x128@2x.png")
    app_icon(font_path, 32).save(res / "32x32.png")
    app_icon(font_path, 64).save(res / "64x64.png")
    app_icon(font_path, 256).save(res / "mac-icon.png")

    sizes = [16, 24, 32, 48, 64, 128, 256]
    ico_images = [app_icon(font_path, size).convert("RGBA") for size in sizes]
    ico_images[-1].save(
        res / "icon.ico",
        format="ICO",
        sizes=[(size, size) for size in sizes],
        append_images=ico_images[:-1],
    )
    # Tray: a compact seal that stays legible at 16 px.
    tray = []
    for size in (16, 24, 32, 48):
        tile = rounded_tile(size, radius_ratio=0.26)
        mark = render_text_mark(font_path, int(size * 0.76), vertical=True)
        tile.alpha_composite(mark, ((size - mark.width) // 2, (size - mark.height) // 2))
        tray.append(tile)
    tray[-1].save(
        res / "tray-icon.ico",
        format="ICO",
        sizes=[(size, size) for size in (16, 24, 32, 48)],
        append_images=tray[:-1],
    )

    # Website raster fallbacks are committed so `python build.py` stays
    # deterministic on hosts without the brush face.
    web_images = ROOT / "website" / "assets" / "images"
    web_images.mkdir(parents=True, exist_ok=True)
    app_icon(font_path, 180).save(web_images / "apple-touch-icon.png")
    app_icon(font_path, 32).save(web_images / "favicon-32x32.png")

    # Flutter in-app identity assets.
    assets.mkdir(parents=True, exist_ok=True)
    app_icon(font_path, 1024).save(assets / "icon.png")
    for name, color in (("logo_light.png", 10), ("logo_dark.png", 244), ("logo.png", 10)):
        wide_mark(font_path, 600, color).save(assets / name)
    # Keep the named logo source in the Flutter tree as well.
    (assets / "icon.svg").write_text(
        (ROOT / "res" / "choshi_mark.svg").read_text(encoding="utf-8"), encoding="utf-8"
    )

    # Windows runner icon.
    windows_ico = [app_icon(font_path, size).convert("RGBA") for size in (16, 24, 32, 48, 64, 128, 256)]
    windows_ico[-1].save(
        ROOT / "flutter" / "windows" / "runner" / "resources" / "app_icon.ico",
        format="ICO",
        sizes=[(size, size) for size in (16, 24, 32, 48, 64, 128, 256)],
        append_images=windows_ico[:-1],
    )

    # Android launcher, adaptive foreground and notification silhouette.
    android = ROOT / "flutter" / "android" / "app" / "src" / "main" / "res"
    density = {
        "mdpi": (48, 108),
        "hdpi": (72, 162),
        "xhdpi": (96, 216),
        "xxhdpi": (144, 324),
        "xxxhdpi": (192, 432),
    }
    for suffix, (legacy, foreground) in density.items():
        folder = android / f"mipmap-{suffix}"
        folder.mkdir(parents=True, exist_ok=True)
        app_icon(font_path, legacy).save(folder / "ic_launcher.png")
        round_tile = Image.new("RGBA", (legacy, legacy), TRANSPARENT)
        mask = Image.new("L", (legacy, legacy), 0)
        ImageDraw.Draw(mask).ellipse((0, 0, legacy - 1, legacy - 1), fill=255)
        tile = app_icon(font_path, legacy)
        round_tile.paste(tile, (0, 0), mask)
        round_tile.save(folder / "ic_launcher_round.png")
        # Adaptive foreground must leave the safe-zone margin.
        fg = render_text_mark(font_path, int(foreground * 0.62), vertical=True)
        canvas = Image.new("RGBA", (foreground, foreground), TRANSPARENT)
        canvas.alpha_composite(fg, ((foreground - fg.width) // 2, (foreground - fg.height) // 2))
        canvas.save(folder / "ic_launcher_foreground.png")
        notif = render_text_mark(font_path, max(24, int(legacy * 0.8)), color=255, vertical=False)
        notif.save(folder / "ic_stat_logo.png")

    print("wrote PNG and ICO assets")


def main() -> None:
    font_path = brush_font()
    font = TTFont(str(font_path))
    # fontTools needs the brush face only for SVG outlines; Pillow for raster.
    write_svgs(font)
    write_pngs(font_path)
    print("ChoshiDesk brand set complete")


if __name__ == "__main__":
    main()
