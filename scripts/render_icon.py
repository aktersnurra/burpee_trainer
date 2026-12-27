#!/usr/bin/env python3
"""Draw the app icon and export every size (Python 3, Pillow, NumPy).

Leonardo's Vitruvian Man doing a burpee, in the lines of the Mexico 68 identity. One
body on one spot in four of the loader's poses: standing, solid and in front, and behind
it the squat, the hands on the floor and the push-up, each a dark shape with an outline,
the nearer hiding the farther. They stand in a square as tall as the body and as wide as
the push-up, and in a circle about the navel that rests on the ground. Lines follow the
bodies' outline outward, evenly spaced, and fill the circle. The smaller the export, the
fewer and heavier the lines; the favicon sizes are the standing pose and the push-up,
filled. Ivory on ink, and a second set in ink on ivory.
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
SCALE = 3.7  # the 256px poses are drawn this many times their size
POSES = (0, 2, 3, 6)  # in loader-poses.zip: standing, the squat, hands down, the push-up
NAVEL = 0.6  # of the body's height above the ground: the circle's centre and radius
CHANNEL = 11  # ink round the standing pose, in 1024px units
# The standing pose is tidied into one figure. Its back, from NECK of its height down, is
# its outermost line evened out over EVEN px, and the figure is filled from there to
# BEHIND of its width: the channel along the back and the one between the legs close. The
# arm's line stays. Gaps up to twice JOIN wide count as inside when the back is found.
JOIN, NECK, BEHIND, EVEN = 16, 0.14, 0.44, 10

# Lines every `period` px (of 1024), `weight` thick; the poses' outlines are `outline`
# thick and the circle and square `frame`.
ICON = dict(period=13, weight=4.5, outline=6, frame=4.5)
# As the home screen shows it, 180 and 192px.
HOME = dict(period=20, weight=7.5, outline=8, frame=6)
# The favicon sizes: no lines; the push-up is filled and the two poses fill the square.
SMALL = dict(period=None, weight=0, outline=0, frame=0)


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


def tidied(inside):
    """The standing pose as one figure: see JOIN."""
    size = len(inside)
    across = np.arange(size)
    joined = distance(~(distance(inside) < JOIN)) > JOIN
    left = np.where(joined, across[None, :], size).min(1).astype("float32")
    right = np.where(joined, across[None, :], 0).max(1)
    rows = np.where(joined.any(1))[0]
    body = rows[rows > rows[0] + NECK * (rows[-1] - rows[0])]
    weights = np.exp(-0.5 * (np.arange(-3 * EVEN, 3 * EVEN + 1) / EVEN) ** 2)
    even = np.convolve(np.pad(left[body], 3 * EVEN, mode="edge"), weights / weights.sum(),
                       mode="valid")
    # At the neck and the heel the evened line runs into the figure's own.
    blend = np.clip(np.minimum(body - body[0], body[-1] - body) / (2 * EVEN), 0, 1)
    back = left[body] * (1 - blend) + even * blend
    figure = inside.copy()
    for row, start in zip(body, back):
        figure[row, :int(np.ceil(start))] = False
        figure[row, int(np.ceil(start)):int(left[row] + BEHIND * (right[row] - left[row]))] = True
    return distance(~(distance(figure) < 3)) > 3  # pinholes close


def outlined(inside, smooth):
    """Distance to the figure's edge, negative inside it, at SUPER times the size."""
    edge_ = (distance(inside) - distance(~inside)).astype("float32")
    side = SIZE * SUPER
    large = np.asarray(Image.fromarray(edge_).resize((side, side), Image.Resampling.BICUBIC),
                       dtype="float32") * SUPER
    return blurred(large, smooth * SUPER)


def edge(value):
    return np.clip(value + 0.5, 0, 1)


def lines(reach, period, weight):
    """Lines where `reach` is a whole number of periods."""
    away = np.abs(reach / period - np.rint(reach / period)) * period
    return edge(weight / 2 - away)


def fields(poses):
    """Distance to each pose's outline, the standing one tidied."""
    masks = [pose(poses, index) >= 0.5 for index in POSES]
    return [outlined(tidied(masks[0]), 2.2)] + [outlined(mask, 1.2) for mask in masks[1:]]


def draw(edges, period, weight, outline, frame):
    period, weight, outline, frame = (
        value and value * SUPER for value in (period, weight, outline, frame))
    side = SIZE * SUPER
    y, x = np.mgrid[0:side, 0:side].astype("float32")
    stand, plank = edges[0], edges[-1]
    rows = np.where(stand < 0)[0]
    top, ground = rows.min(), rows.max()
    columns = np.where(plank < 0)[1]
    left, right = columns.min(), columns.max()
    value = np.zeros((side, side), dtype="float32")
    if period:
        # The circle about the navel, and the square: the body tall, the push-up wide.
        radius = NAVEL * (ground - top)
        circle = np.hypot(x - (left + right) / 2, y - (ground - radius)) - radius
        margin = 2 * frame
        square = np.maximum(np.abs(x - (left + right) / 2) - (right - left) / 2 - margin,
                            np.maximum(top - margin - y, y - ground - frame))
        bodies = np.min(edges, 0)
        value = lines(bodies, period, weight) * edge(-circle)
        value = np.maximum(value, edge(frame / 2 - np.abs(circle)))
        value = np.maximum(value, edge(frame / 2 - np.abs(square)))
        value *= edge(bodies - period / 2)
        # The farthest pose first; each nearer one hides what is behind it.
        for pose_edge in reversed(edges[1:]):
            value = np.maximum(value * edge(pose_edge - outline / 2),
                               edge(outline / 2 - np.abs(pose_edge + outline / 2)))
    else:
        value = edge(-plank)
    value = np.maximum(value * edge(stand - CHANNEL * SUPER), edge(-stand))
    # Centred on what is drawn.
    rows, columns = np.where(value > 0.5)
    value = np.roll(value, (side // 2 - (rows.min() + rows.max()) // 2,
                            side // 2 - (columns.min() + columns.max()) // 2), (0, 1))
    if not period:
        # Enlarged to fill the square.
        keep = side // 2 - max(rows.max() - rows.min(), columns.max() - columns.min()) // 2
        keep = max(keep - side // 12, 0)
        value = value[keep:side - keep, keep:side - keep]
    value = value[..., None]
    # Ivory on ink, and for a light ground ink on ivory.
    return [Image.fromarray(np.rint(ground_ * (1 - value) + figure * value).astype("uint8"))
            .resize((SIZE, SIZE), Image.Resampling.LANCZOS)
            for ground_, figure in ((INK, IVORY), (IVORY, INK))]


def main():
    with zipfile.ZipFile(BRANDING / "loader-poses.zip") as poses:
        edges = fields(poses)
    icon, home, small = (draw(edges, **how) for how in (ICON, HOME, SMALL))
    for name, at in (("icon", 0), ("icon-light", 1)):
        icon[at].save(BRANDING / f"{name}-1024.png", optimize=True)
        icon[at].resize((512, 512), Image.Resampling.LANCZOS).save(
            STATIC / f"images/{name}-512.png", optimize=True)
        home[at].resize((192, 192), Image.Resampling.LANCZOS).save(
            STATIC / f"images/{name}-192.png", optimize=True)
    home[0].resize((180, 180), Image.Resampling.LANCZOS).save(
        STATIC / "images/apple-touch-icon.png", optimize=True)
    small[0].resize((32, 32), Image.Resampling.LANCZOS).save(
        STATIC / "images/favicon-32.png", optimize=True)
    small[0].resize((48, 48), Image.Resampling.LANCZOS).save(
        STATIC / "favicon.ico", sizes=[(48, 48), (32, 32), (16, 16)])


if __name__ == "__main__":
    main()
