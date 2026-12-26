#!/usr/bin/env python3
"""Draw the app icon and export every size (Python 3, Pillow, NumPy). Takes a minute.

Two of the loader's approved poses, standing in front of the push-up, in ivory on ink.
Around them run echo lines, each the same distance from the figures all the way round
(the Mexico 68 identity), a hairline at the body and wider with every step out (the
progression of Müller-Brockmann's Tonhalle posters).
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
SUPER = 2  # drawn at twice the size, then reduced: smooth lines
STAND, PLANK = 0, 6  # poses in loader-poses.zip

# In 1024px units. `lines`: the first line starts `start` from the figures and is `line`
# wide, the gap after it `gap`; each next pair is `grow` times the last, up to `most`.
ICON = dict(scale=3.9, baseline=852, channel=12,
            lines=dict(start=16, line=4.5, gap=7.5, grow=1.13, most=(44, 56)))
# The favicon sizes: the figures alone, larger. Lines are grey noise at 16px.
SMALL = dict(scale=4.8, baseline=930, channel=26, lines=None)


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


def distance(mask, reach=None):
    """How far each pixel is from the nearest one in the mask (exact, Euclidean)."""
    height, width = mask.shape
    column = np.where(mask, 0, 1e6).astype("float32")
    for y in range(1, height):
        np.minimum(column[y], column[y - 1] + 1, out=column[y])
    for y in range(height - 2, -1, -1):
        np.minimum(column[y], column[y + 1] + 1, out=column[y])
    column = np.minimum(column * column, 1e12)
    squared = column.copy()
    for dx in range(1, min(reach or width, width)):
        np.minimum(squared[:, dx:], column[:, :-dx] + dx * dx, out=squared[:, dx:])
        np.minimum(squared[:, :-dx], column[:, dx:] + dx * dx, out=squared[:, :-dx])
    return np.sqrt(squared)


def smoothed(field):
    """A light blur (binomial, both ways): takes the pixel steps out of the distances."""
    for axis in (0, 1):
        padded = np.concatenate([field.take([0, 0], axis), field, field.take([-1, -1], axis)], axis)
        n = field.shape[axis]
        field = sum(w * padded.take(range(k, k + n), axis) for k, w in enumerate((1, 4, 6, 4, 1))) / 16
    return field


def edge(value):
    """A one-pixel soft step: 0 below, 1 above."""
    return np.clip(value + 0.5, 0, 1)


def rings(far, start, line, gap, grow, most):
    out = np.zeros_like(far)
    at = start
    while at < far.max():
        out = np.maximum(out, edge(far - at) * edge(at + line - far))
        at += line + gap
        line, gap = min(line * grow, most[0]), min(gap * grow, most[1])
    return out


def echo(figures, start, line, gap, grow, most):
    """The lines round the figures, in 1024px units."""
    # They follow the outline, not the muscle lines that open into it: close those
    # notches (grow, then shrink back) before measuring.
    close = 8 * SUPER
    grown = distance(figures >= 0.5, close + 3) <= close
    solid = distance(~grown, close + 3) > close
    far = smoothed(distance(solid | (figures >= 0.5)))
    return rings(far, start * SUPER, line * SUPER, gap * SUPER, grow, tuple(m * SUPER for m in most))


def draw(poses, scale, baseline, channel, lines):
    side = SIZE * SUPER
    stand = pose(poses, STAND, scale * SUPER)
    plank = pose(poses, PLANK, scale * SUPER)
    # The plank's feet go behind the standing legs; the pair is centred.
    overlap = 0.58 * stand.shape[1]
    left = (side - overlap - plank.shape[1]) / 2
    front = placed(side, stand, left, baseline * SUPER)
    behind = placed(side, plank, left + overlap, baseline * SUPER)
    # An ink channel round the figure in front, cut out of the one behind.
    cut = edge(distance(front >= 0.5, channel * SUPER + 3) - channel * SUPER)
    figures = np.maximum(behind * cut, front)
    value = figures if lines is None else np.maximum(figures, echo(figures, **lines))
    value = value[..., None]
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
