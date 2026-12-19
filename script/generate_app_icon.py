#!/usr/bin/env python3
from pathlib import Path
import json
import shutil
import sys

from PIL import Image, ImageChops


ROOT = Path(__file__).resolve().parents[1]
ASSETS = ROOT / "Assets"
SOURCE_PATH = ASSETS / "TubeCatchSource.png"
XCASSETS = ROOT / "Assets.xcassets"
APPICONSET = XCASSETS / "AppIcon.appiconset"
RESOURCES = ROOT / "Sources" / "TubeCatch" / "Resources"
APP_LOGO_PATH = RESOURCES / "TubeCatchLogo.png"

ICON_ENTRIES = [
    (16, "16x16", "1x", "icon_16x16.png"),
    (32, "16x16", "2x", "icon_16x16@2x.png"),
    (32, "32x32", "1x", "icon_32x32.png"),
    (64, "32x32", "2x", "icon_32x32@2x.png"),
    (128, "128x128", "1x", "icon_128x128.png"),
    (256, "128x128", "2x", "icon_128x128@2x.png"),
    (256, "256x256", "1x", "icon_256x256.png"),
    (512, "256x256", "2x", "icon_256x256@2x.png"),
    (512, "512x512", "1x", "icon_512x512.png"),
    (1024, "512x512", "2x", "icon_512x512@2x.png"),
]


def load_source() -> Image.Image:
    if not SOURCE_PATH.exists():
        raise FileNotFoundError(f"Missing required source image: {SOURCE_PATH}")

    image = Image.open(SOURCE_PATH).convert("RGBA")
    if image.size != (1024, 1024):
        raise ValueError(f"{SOURCE_PATH} must be exactly 1024x1024, got {image.size[0]}x{image.size[1]}")
    return image


def assert_dark_opaque_corners(image: Image.Image, label: str) -> None:
    rgba = image.convert("RGBA")
    width, height = rgba.size
    corners = [
        rgba.getpixel((0, 0)),
        rgba.getpixel((width - 1, 0)),
        rgba.getpixel((0, height - 1)),
        rgba.getpixel((width - 1, height - 1)),
    ]

    bad = []
    for red, green, blue, alpha in corners:
        brightness = max(red, green, blue)
        if alpha < 250 or brightness > 110:
            bad.append((red, green, blue, alpha))

    if bad:
        raise ValueError(f"{label} has non-dark or transparent corners: {bad}")


def assert_direct_resize(source: Image.Image, resized: Image.Image, pixels: int, filename: str) -> None:
    expected = source.resize((pixels, pixels), Image.Resampling.LANCZOS)
    diff = ImageChops.difference(expected, resized)
    if diff.getbbox() is not None:
        raise ValueError(f"{filename} is not a direct full-image resize of {SOURCE_PATH}")


def reset_outputs() -> None:
    stale_paths = [APPICONSET]
    stale_paths.extend(ASSETS.glob("*.icns"))
    stale_paths.extend(ASSETS.glob("*.iconset"))
    stale_paths.extend((ROOT / "dist").glob("*.icns"))
    stale_paths.extend((ROOT / "dist").glob("*.iconset"))

    for path in stale_paths:
        if path.exists():
            if path.is_dir():
                shutil.rmtree(path)
            else:
                path.unlink()

    XCASSETS.mkdir(parents=True, exist_ok=True)
    APPICONSET.mkdir(parents=True, exist_ok=True)
    RESOURCES.mkdir(parents=True, exist_ok=True)


def write_contents_json() -> None:
    (XCASSETS / "Contents.json").write_text(
        json.dumps({"info": {"author": "xcode", "version": 1}}, indent=2) + "\n",
        encoding="utf-8",
    )

    images = [
        {
            "filename": filename,
            "idiom": "mac",
            "scale": scale,
            "size": logical_size,
        }
        for _, logical_size, scale, filename in ICON_ENTRIES
    ]
    (APPICONSET / "Contents.json").write_text(
        json.dumps({"images": images, "info": {"author": "xcode", "version": 1}}, indent=2)
        + "\n",
        encoding="utf-8",
    )


def generate() -> None:
    source = load_source()
    assert_dark_opaque_corners(source, "Assets/TubeCatchSource.png")
    reset_outputs()

    source.save(APP_LOGO_PATH)

    for pixels, _, _, filename in ICON_ENTRIES:
        resized = source.resize((pixels, pixels), Image.Resampling.LANCZOS)
        assert_direct_resize(source, resized, pixels, filename)
        assert_dark_opaque_corners(resized, filename)
        resized.save(APPICONSET / filename)

    write_contents_json()


if __name__ == "__main__":
    try:
        generate()
    except Exception as error:
        print(f"generate_app_icon.py: {error}", file=sys.stderr)
        sys.exit(1)
