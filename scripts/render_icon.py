#!/usr/bin/env python3
"""Draw the app icon and export every size (Python 3, Pillow, NumPy).

A strobe photograph of the drop, drawn: the loader's standing pose tips forward about
its feet and lands in the push-up. Each stripe is the front of the body a moment later,
each step wider than the last as the body gathers speed, and the plank lies where the
next stripe would be. Lines that repeat a form are the Mexico 68 identity; the
progression is Müller-Brockmann's Tonhalle posters. Ivory on ink.
"""
from io import BytesIO
from pathlib import Path
import zipfile

import numpy as np
from PIL import Image, ImageFilter

ROOT = Path(__file__).resolve().parents[1]
BRANDING = ROOT / "docs/branding"
STATIC = ROOT / "priv/static"
IVORY = np.array([244, 242, 238], dtype="float32")  # base-100 #F4F2EE
INK = np.array([32, 32, 29], dtype="float32")  # base-content #20201D
SIZE = 1024
SUPER = 2  # drawn at twice the size, then reduced: smooth edges
STAND, PLANK = 0, 6  # poses in loader-poses.zip
CHANNEL = 13  # ink between the figures and round them, in 1024px units
FEET = 0.58  # the plank's feet start this far across the standing figure, behind its legs
PIVOT = 0.42  # the body tips about this point across the standing figure's feet
HEAD = 0.87  # the head starts this far up the standing figure
SOFTEN = 10  # the stripes' edges follow the body's front averaged over this many px of radius

# The stripes, in degrees tipped: the first starts at `start` and is `line` wide, the gap
# after it `gap`; each next pair is `grow` times the last. After `count` of them the plank
# lies where the next would start.
ICON = dict(scale=4.5, start=2, line=1.2, gap=1.6, grow=1.22, count=9)
# The favicon sizes: larger figures and three heavy stripes.
SMALL = dict(scale=4.8, start=8, line=9, gap=8, grow=1.4, count=3)


def pose(poses, index, scale):
    """A pose as a crisp silhouette, 0 to 1, at `scale` times its 256px source."""
    source = Image.open(BytesIO(poses.read(f"{index:03}.png"))).convert("L")
    side = round(256 * scale)
    soft = source.resize((side, side), Image.Resampling.BICUBIC).filter(
        ImageFilter.GaussianBlur(scale * 0.55))
    alpha = np.clip((np.asarray(soft, dtype="float32") / 255 - 0.5) * scale * 1.2 + 0.5, 0, 1)
    rows, columns = np.where(alpha > 0.5)
    return alpha[rows.min():rows.max() + 1, columns.min():columns.max() + 1]


def placed(side, alpha, left, bottom):
    canvas = np.zeros((side, side), dtype="float32")
    height, width = alpha.shape
    left, top = round(left), round(bottom) - height
    canvas[top:top + height, left:left + width] = alpha
    return canvas


def distance(mask, reach):
    """How far each pixel is from the nearest one in the mask, exact up to `reach`."""
    height, width = mask.shape
    column = np.where(mask, 0, 1e6).astype("float32")
    for y in range(1, height):
        np.minimum(column[y], column[y - 1] + 1, out=column[y])
    for y in range(height - 2, -1, -1):
        np.minimum(column[y], column[y + 1] + 1, out=column[y])
    column = np.minimum(column * column, 1e12)
    squared = column.copy()
    for dx in range(1, reach):
        np.minimum(squared[:, dx:], column[:, :-dx] + dx * dx, out=squared[:, dx:])
        np.minimum(squared[:, :-dx], column[:, dx:] + dx * dx, out=squared[:, :-dx])
    return np.sqrt(squared)


def edge(value):
    """A one-pixel soft step: 0 below, 1 above."""
    return np.clip(value + 0.5, 0, 1)


def outline(mask, radius, angle, pick, soften, beyond=False):
    """The figure's edge as seen from the pivot: at each radius, its least (`np.minimum`)
    or greatest angle, averaged over `soften` radii. Returned for every pixel's radius;
    NaN where the figure has none, or with `beyond` its outermost angle carried on."""
    bins = np.rint(radius[mask]).astype(int)
    found = np.full(bins.max() + 2, np.inf if pick is np.minimum else -np.inf)
    pick.at(found, bins, angle[mask])
    known = np.where(np.isfinite(found))[0]
    span = np.arange(known[0], known[-1] + 1)
    line = np.interp(span, known, found[known])
    line = np.convolve(np.pad(line, soften // 2, mode="edge"), np.ones(soften) / soften, mode="valid")
    return np.interp(radius, span, line, left=np.nan, right=line[-1] if beyond else np.nan)


def draw(poses, scale, start, line, gap, grow, count):
    side = SIZE * SUPER
    channel = CHANNEL * SUPER
    stand = pose(poses, STAND, scale * SUPER)
    plank = pose(poses, PLANK, scale * SUPER)
    # The pair is centred; the plank's feet go behind the standing legs.
    left = (side - FEET * stand.shape[1] - plank.shape[1]) / 2
    ground = (side + stand.shape[0]) / 2
    front = placed(side, stand, left, ground)
    behind = placed(side, plank, left + FEET * stand.shape[1], ground)
    figures = np.maximum(behind * edge(distance(front >= 0.5, channel + 3) - channel), front)

    y, x = np.mgrid[0:side, 0:side].astype("float32")
    x -= left + PIVOT * stand.shape[1]
    y = ground - y
    radius, angle = np.hypot(x, y), np.degrees(np.arctan2(y, x))
    # The standing body as seen from the pivot: its front, and how thick it is.
    face = outline(front >= 0.5, radius, angle, np.minimum, soften=SOFTEN * SUPER + 1)
    thick = outline(front >= 0.5, radius, angle, np.maximum, soften=SOFTEN * SUPER + 1) - face
    # Only the head counts as thin: below it the stripes run on unbroken.
    thick += np.maximum(HEAD * stand.shape[0] - radius, 0) * 0.3 / SUPER
    # Where the plank's back lies.
    back = outline(behind >= 0.5, radius, angle, np.maximum, soften=40 * SUPER + 1, beyond=True)
    between = np.isfinite(face) & np.isfinite(back)
    swing = np.maximum(np.where(between, face - back, 1), 1)
    # How far the body's front has come when it gets here: 0 standing, 1 on the plank.
    come = np.where(between, face - angle, 0) / swing
    body = np.where(between, thick, 0) / swing
    spans = []
    for _ in range(count):
        spans.append((start, start + line))
        start += line + gap
        line, gap = line * grow, gap * grow
    per_unit = np.maximum(radius, 1) * np.pi / 180 * swing
    stripes = np.zeros((side, side), dtype="float32")
    for a, b in spans:  # `start` is now where the plank lies
        # The body as it is at b, as far back as where its front was at a: where the body
        # is thinner than the step (the head, late on) the stripe ends in its own shape.
        tail = np.maximum(a / start, b / start - body)
        stripes = np.maximum(stripes, edge((come - tail) * per_unit) * edge((b / start - come) * per_unit))
    stripes *= between * edge(distance(figures >= 0.5, channel + 3) - channel)

    value = np.maximum(figures, stripes)[..., None]
    image = Image.fromarray(np.rint(INK * (1 - value) + IVORY * value).astype("uint8"))
    return image.resize((SIZE, SIZE), Image.Resampling.LANCZOS)


def main():
    with zipfile.ZipFile(BRANDING / "loader-poses.zip") as poses:
        icon = draw(poses, **ICON)
        small = draw(poses, **SMALL)
    icon.save(BRANDING / "icon-1024.png", optimize=True)
    for side, name in [(512, "icon-512.png"), (192, "icon-192.png"), (180, "apple-touch-icon.png")]:
        icon.resize((side, side), Image.Resampling.LANCZOS).save(STATIC / "images" / name, optimize=True)
    small.resize((32, 32), Image.Resampling.LANCZOS).save(STATIC / "images/favicon-32.png", optimize=True)
    small.save(STATIC / "favicon.ico", format="ICO", sizes=[(48, 48), (32, 32), (16, 16)])


if __name__ == "__main__":
    main()
