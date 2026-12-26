#!/usr/bin/env python3
"""Draw the app icon and export every size (Python 3, Pillow, NumPy).

The whole burpee on one spot. The loader's standing pose is solid and in front; behind it
are the poses on the way down: the squat, the hands on the floor, the push-up. Each one
sends out rings like a stone in water, a ring following its outline, and where the rings
of two poses meet they run into each other. Lines that repeat a form are the Mexico 68
identity. Ivory on ink.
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
SUPER = 2  # painted at twice the size, then reduced: smooth edges
SCALE = 4.1  # the 256px poses are drawn this many times their size
POSES = (0, 2, 3, 6)  # in loader-poses.zip: standing, the squat, hands down, the push-up
CHANNEL = 11  # ink round the solid figures, in 1024px units
ROUND = 8  # the rings follow the outlines evened out over this many px
MERGE = 5  # how soon the rings of two poses run into each other: higher is later

# A ring and the gap after it are `period` px (of 1024) and reach `margin` px outside the
# poses; each pose's rings are `lag` of a period behind the last one's. `solid` poses are
# filled, the first in front.
ICON = dict(period=20, lag=0.5, margin=48, solid=(0,))
# The favicon sizes: the standing pose and the push-up, filled, and no rings.
SMALL = dict(period=20, lag=0.5, margin=None, solid=(0, 3))


def pose(poses, index):
    """A pose as a crisp silhouette, 0 to 1, on the SIZE canvas."""
    source = Image.open(BytesIO(poses.read(f"{index:03}.png"))).convert("L")
    side = round(256 * SCALE)
    soft = source.resize((side, side), Image.Resampling.BICUBIC).filter(
        ImageFilter.GaussianBlur(SCALE * 0.55))
    alpha = np.clip((np.asarray(soft, dtype="float32") / 255 - 0.5) * SCALE * 1.2 + 0.5, 0, 1)
    canvas = np.zeros((SIZE, SIZE), dtype="float32")
    trim = (side - SIZE) // 2
    if trim >= 0:
        canvas[:] = alpha[trim:trim + SIZE, trim:trim + SIZE]
    else:
        canvas[-trim:-trim + side, -trim:-trim + side] = alpha
    return canvas


def distance(mask):
    """How far each pixel is from the nearest one in the mask."""
    height, width = mask.shape
    down = np.where(mask, 0, 1e6).astype("float32")
    for y in range(1, height):
        np.minimum(down[y], down[y - 1] + 1, out=down[y])
    for y in range(height - 2, -1, -1):
        np.minimum(down[y], down[y + 1] + 1, out=down[y])
    down = np.minimum(down * down, 1e12)
    squared = down.copy()
    for step in range(1, width):
        np.minimum(squared[:, step:], down[:, :-step] + step * step, out=squared[:, step:])
        np.minimum(squared[:, :-step], down[:, step:] + step * step, out=squared[:, :-step])
    return np.sqrt(squared)


def signed(alpha):
    """Distance to the figure's edge: negative inside it."""
    inside = alpha >= 0.5
    return distance(inside) - distance(~inside)


def enlarged(field):
    side = SIZE * SUPER
    return np.asarray(Image.fromarray(field).resize((side, side), Image.Resampling.BICUBIC),
                      dtype="float32")


def edge(value):
    return np.clip(value + 0.5, 0, 1)


def blurred(field, radius):
    """A Gaussian blur of a float field."""
    reach = int(3 * radius)
    weights = np.exp(-0.5 * (np.arange(-reach, reach + 1) / radius) ** 2)
    weights /= weights.sum()
    for axis in (0, 1):
        padded = np.concatenate([field.take([0] * reach, axis), field,
                                 field.take([-1] * reach, axis)], axis)
        size = field.shape[axis]
        field = sum(weight * padded.take(range(at, at + size), axis)
                    for at, weight in enumerate(weights)).astype("float32")
    return field


def fields(poses):
    """Each pose filled, and the distance to its outline, negative inside it."""
    alphas = [pose(poses, index) for index in POSES]
    edges = [blurred(enlarged(signed(alpha)) * SUPER, ROUND * SUPER) for alpha in alphas]
    return [np.clip(enlarged(alpha), 0, 1) for alpha in alphas], edges


def draw(alphas, edges, period, lag, margin, solid):
    period, channel = period * SUPER, CHANNEL * SUPER
    # In periods: how far each pose's rings have come here. The nearest pose wins, softly.
    rings = np.stack([at * lag + reach / period for at, reach in enumerate(edges)])
    nearest = rings.min(0)
    rings = nearest - np.log(np.exp(-MERGE * (rings - nearest)).sum(0)) / MERGE
    phase = rings - np.floor(rings)
    value = edge((0.25 - np.abs(phase - 0.25)) * period)
    value *= edge(margin * SUPER - np.min(edges, 0)) if margin is not None else 0
    for index in reversed(solid):
        value = np.maximum(value * edge(edges[index] - channel), alphas[index])
    # Centred on what is drawn.
    rows, columns = np.where(value > 0.5)
    side = SIZE * SUPER
    value = np.roll(value, (side // 2 - (rows.min() + rows.max()) // 2,
                            side // 2 - (columns.min() + columns.max()) // 2), (0, 1))[..., None]
    image = Image.fromarray(np.rint(INK * (1 - value) + IVORY * value).astype("uint8"))
    return image.resize((SIZE, SIZE), Image.Resampling.LANCZOS)


def main():
    with zipfile.ZipFile(BRANDING / "loader-poses.zip") as poses:
        drawn = fields(poses)
    icon, small = draw(*drawn, **ICON), draw(*drawn, **SMALL)
    icon.save(BRANDING / "icon-1024.png", optimize=True)
    for name, size in (("icon-512", 512), ("icon-192", 192), ("apple-touch-icon", 180)):
        icon.resize((size, size), Image.Resampling.LANCZOS).save(
            STATIC / f"images/{name}.png", optimize=True)
    small.resize((32, 32), Image.Resampling.LANCZOS).save(
        STATIC / "images/favicon-32.png", optimize=True)
    small.resize((48, 48), Image.Resampling.LANCZOS).save(
        STATIC / "favicon.ico", sizes=[(48, 48), (32, 32), (16, 16)])


if __name__ == "__main__":
    main()
