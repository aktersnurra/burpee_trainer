#!/usr/bin/env python3
"""Export the iPhone launch images (Python 3, Pillow): the light icon's drawing on the
stone background, which is its own ground, so no tile shows."""
from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parents[1]
OUTPUT = ROOT / "priv/static/images/startup"
STONE = (244, 242, 238)  # base-100 #F4F2EE
SCREENS = [
    (1125, 2436), (1170, 2532), (1179, 2556), (1206, 2622), (1242, 2688),
    (1260, 2736), (1284, 2778), (1290, 2796), (1320, 2868), (750, 1334), (828, 1792),
]
WIDTH = 0.56  # the icon's square as a share of the screen width


def main():
    icon = Image.open(ROOT / "docs/branding/icon-light-1024.png").convert("RGB")
    for width, height in SCREENS:
        side = round(width * WIDTH)
        screen = Image.new("RGB", (width, height), STONE)
        # Optically centred: a touch above the middle, where the app's content starts.
        screen.paste(icon.resize((side, side), Image.Resampling.LANCZOS),
                     ((width - side) // 2, (height - side) // 2 - round(height * 0.02)))
        screen.save(OUTPUT / f"iphone-{width}x{height}.png", optimize=True)


if __name__ == "__main__":
    main()
