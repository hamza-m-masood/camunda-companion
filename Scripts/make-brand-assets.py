#!/usr/bin/env python3
"""Build the brand assets from docs/brand/logo-master.png.

Run from the repository root:

    python3 Scripts/make-brand-assets.py

Writes:
  * ios/CamundaCompanion/Assets.xcassets/AppIcon.appiconset/AppIcon.png
        1024x1024, opaque RGB, PNG colour type 2 (no alpha channel, ITMS-90717).
  * ios/CamundaCompanion/Assets.xcassets/BrandLogo.imageset/BrandLogo.png
        512x512 in-app logo, flattened onto the navy background.
  * ios/CamundaCompanion/Assets.xcassets/BrandLogo.imageset/Contents.json
  * docs/logo.png
        512x512 flat copy for the README.

The output is deterministic: fixed resize filter, fixed zlib level, and no
PNG timestamp chunks. Exits non-zero if the app icon is not 1024x1024 colour
type 2 (the App Store rejects icons with alpha under ITMS-90717).
"""

from __future__ import annotations

import json
import struct
import sys
from pathlib import Path

from PIL import Image

REPO_ROOT = Path(__file__).resolve().parent.parent

MASTER = REPO_ROOT / "docs" / "brand" / "logo-master.png"
ASSETS = REPO_ROOT / "ios" / "CamundaCompanion" / "Assets.xcassets"
APP_ICON = ASSETS / "AppIcon.appiconset" / "AppIcon.png"
BRAND_IMAGESET = ASSETS / "BrandLogo.imageset"
BRAND_LOGO = BRAND_IMAGESET / "BrandLogo.png"
BRAND_LOGO_CONTENTS = BRAND_IMAGESET / "Contents.json"
DOCS_LOGO = REPO_ROOT / "docs" / "logo.png"

ICON_SIZE = 1024
LOGO_SIZE = 512

# Fallback navy if the master image has no usable corner pixel.
FALLBACK_NAVY = (13, 22, 41)

PNG_SIGNATURE = b"\x89PNG\r\n\x1a\n"


def navy_background(image: Image.Image) -> tuple[int, int, int]:
    """Pick the master's background colour from its top-left pixel.

    The master is a full-bleed square, so its top-left corner is background.
    Flattening against that colour keeps antialiased edges on the logo tile
    from picking up a different tone than the surrounding art.
    """
    if image.mode in ("RGBA", "LA") or (
        image.mode == "P" and "transparency" in image.info
    ):
        rgba = image.convert("RGBA")
    else:
        rgba = image.convert("RGB")
    corner = rgba.getpixel((0, 0))[:3]
    if max(corner) - min(corner) > 40:
        # A saturated corner means the art bleeds to the edge; use brand navy.
        return FALLBACK_NAVY
    return tuple(int(c) for c in corner)  # type: ignore[return-value]


def flatten(image: Image.Image, size: int, background: tuple[int, int, int]) -> Image.Image:
    """Resize to size x size and return an opaque RGB image.

    Any alpha channel is composited onto the navy background before the image
    is encoded, so the PNG is written as truecolour (colour type 2) with no
    alpha channel and no tRNS chunk.
    """
    if image.size != (size, size):
        image = image.resize((size, size), Image.Resampling.LANCZOS)

    if image.mode == "RGBA":
        canvas = Image.new("RGB", (size, size), background)
        canvas.paste(image, (0, 0), image.getchannel("A"))
        return canvas

    if image.mode == "LA":
        canvas = Image.new("RGB", (size, size), background)
        canvas.paste(image.convert("RGB"), (0, 0), image.getchannel("A"))
        return canvas

    if image.mode == "P" and "transparency" in image.info:
        converted = image.convert("RGBA")
        canvas = Image.new("RGB", (size, size), background)
        canvas.paste(converted, (0, 0), converted.getchannel("A"))
        return canvas

    return image.convert("RGB")


def save_png(image: Image.Image, path: Path) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    image.convert("RGB").save(
        path,
        format="PNG",
        optimize=False,
        compress_level=9,
    )


def read_png_header(path: Path) -> tuple[int, int, int]:
    """Return (width, height, colour_type) from the PNG IHDR chunk.

    Colour type lives at byte 25 of the file: 2 = truecolour RGB (no alpha),
    6 = truecolour with alpha (ITMS-90717 rejection).
    """
    with path.open("rb") as handle:
        header = handle.read(26)

    if len(header) != 26 or header[:8] != PNG_SIGNATURE or header[12:16] != b"IHDR":
        raise ValueError(f"{path} is not a PNG with an IHDR chunk")

    width, height = struct.unpack(">II", header[16:24])
    colour_type = header[25]
    return width, height, colour_type


def write_brand_logo_contents(path: Path) -> None:
    contents = {
        "images": [
            {
                "filename": "BrandLogo.png",
                "idiom": "universal",
                "scale": "1x",
            }
        ],
        "info": {
            "author": "xcode",
            "version": 1,
        },
    }
    text = json.dumps(contents, indent=2) + "\n"
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text, encoding="utf-8")


def main() -> int:
    if not MASTER.is_file():
        print(f"error: missing master logo {MASTER.relative_to(REPO_ROOT)}", file=sys.stderr)
        return 1

    with Image.open(MASTER) as source:
        source.load()
        background = navy_background(source)

        icon = flatten(source, ICON_SIZE, background)
        logo = flatten(source, LOGO_SIZE, background)

    save_png(icon, APP_ICON)
    save_png(logo, BRAND_LOGO)
    save_png(logo, DOCS_LOGO)
    write_brand_logo_contents(BRAND_LOGO_CONTENTS)

    # Verify the app icon against the App Store rule: 1024x1024, colour type 2.
    try:
        width, height, colour_type = read_png_header(APP_ICON)
    except (OSError, ValueError) as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 1

    if (width, height) != (ICON_SIZE, ICON_SIZE):
        print(
            f"error: AppIcon.png is {width}x{height}, expected {ICON_SIZE}x{ICON_SIZE}",
            file=sys.stderr,
        )
        return 1
    if colour_type != 2:
        print(
            f"error: AppIcon.png has PNG colour type {colour_type}; expected 2 "
            "(RGB, no alpha). Colour type 6 triggers ITMS-90717.",
            file=sys.stderr,
        )
        return 1

    logo_w, logo_h, logo_type = read_png_header(BRAND_LOGO)
    if (logo_w, logo_h) != (LOGO_SIZE, LOGO_SIZE):
        print(
            f"error: BrandLogo.png is {logo_w}x{logo_h}, expected {LOGO_SIZE}x{LOGO_SIZE}",
            file=sys.stderr,
        )
        return 1

    print(
        f"Wrote {APP_ICON.relative_to(REPO_ROOT)} "
        f"({width}x{height}, PNG colour type {colour_type} = RGB, no alpha)"
    )
    print(
        f"Wrote {BRAND_LOGO.relative_to(REPO_ROOT)} "
        f"({logo_w}x{logo_h}, PNG colour type {logo_type})"
    )
    print(f"Wrote {BRAND_LOGO_CONTENTS.relative_to(REPO_ROOT)}")
    print(f"Wrote {DOCS_LOGO.relative_to(REPO_ROOT)} ({logo_w}x{logo_h})")
    return 0


if __name__ == "__main__":
    sys.exit(main())
