#!/usr/bin/env python3
"""Draw the app icon and export every size (Python 3, Pillow, NumPy).

The whole burpee on one spot. The loader's standing pose is solid and in front; behind it
the body goes down through the squat to the push-up. The ground the body covers on the
way is striped by when it gets there: each pose's outline flows into the next, so the
squat's heads are rings and the hips a fan. The push-up is drawn in outline over the
stripes. The smaller the export, the fewer and wider the stripes; at the favicon sizes
the push-up is solid. Ivory on ink, and a second set in ink on ivory.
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
SCALE = 4.8  # the 256px poses are drawn this many times their size
POSES = (0, 1, 2, 3, 5, 6, 7)  # the way down, in loader-poses.zip: standing first
PLANK = 6  # the push-up, drawn behind the standing pose
CHANNEL = 11  # ink round the solid figures, in 1024px units
LINE = 7  # the push-up's outline
GAP = 5  # ink on each side of that outline
SEAM = 2.5  # half the ink line where the stripes of two steps meet and do not match
JUMP = 0.05  # they do not match where the time jumps this much of a step in a pixel
SHIFT = 0.25  # of a stripe and its gap: where the stripes fall; here the squat's head closes
CHEST = 0.27  # this far down the standing pose; above it the first lean leaves no stripes

# `stripes` to each step from one pose to the next, a stripe `duty` of its pair wide.
# Where a stripe and its gap would be narrower than `least` px (of 1024) there are half
# as many, or a quarter, and where they would still be narrower than `clear` px there is
# ink; stripes thinner than about `soften` px close up or drop out.
ICON = dict(stripes=3, duty=0.5, least=8, clear=8, soften=2.5, solid=False)
# As the home screen shows it, 180 and 192px: wider stripes.
HOME = dict(stripes=3, duty=0.5, least=9, clear=9, soften=3.0, solid=False)
# The favicon sizes: fewer and heavier still, and a solid push-up.
SMALL = dict(stripes=2, duty=0.55, least=0, clear=0, soften=5.0, solid=True)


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


def softened(value, radius):
    """Blurred and made crisp again: stripes thinner than the radius close up or go."""
    blurred = Image.fromarray(np.rint(value * 255).astype("uint8")).filter(
        ImageFilter.GaussianBlur(radius))
    return np.clip((np.asarray(blurred, dtype="float32") / 255 - 0.5) * radius * 3 + 0.5, 0, 1)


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
    """The two solid figures with the distance to each one's edge, and for every pixel
    when the body first covers it: 0 standing, 1 in the next pose, and between the two
    where the one outline flows into the other."""
    alphas = [pose(poses, index) for index in POSES]
    edges = [enlarged(signed(alpha)) * SUPER for alpha in alphas]
    when = np.where(edges[0] <= 0, 0, np.inf).astype("float32")
    for step in range(len(edges) - 1):
        here, there = edges[step], edges[step + 1]
        with np.errstate(divide="ignore", invalid="ignore"):
            crossing = step + here / (here - there)
        when = np.where(np.isinf(when) & (there <= 0), crossing, when)
    plank = POSES.index(PLANK)
    # Where ground one step covered lies against ground a later one did, the time jumps.
    known = np.where(np.isfinite(when), when, np.nan)
    jump = np.zeros_like(when)
    for axis in (0, 1):
        step = np.abs(np.diff(known, axis=axis, append=np.nan))
        step = np.nan_to_num(step)
        jump = np.maximum(jump, np.maximum(step, np.roll(step, 1, axis)))
    seams = np.asarray(Image.fromarray(((jump > JUMP) * 255).astype("uint8")).filter(
        ImageFilter.GaussianBlur(SEAM * SUPER)), dtype="float32") / 255
    return (np.clip(enlarged(alphas[0]), 0, 1), np.clip(enlarged(alphas[plank]), 0, 1),
            edges[0], edges[plank], seams, when)


def draw(stand, plank, stand_edge, plank_edge, seams, when, stripes, duty, least, soften,
         clear, solid):
    channel = CHANNEL * SUPER
    rows = np.where(stand > 0.5)[0]
    chest = rows.min() + CHEST * (rows.max() - rows.min())
    covered = np.isfinite(when) & (when > 0)
    covered &= ~((when <= 1) & (np.arange(len(when))[:, None] < chest))
    when = np.where(covered, when, 0)
    phase = when * stripes + SHIFT
    down, across = np.gradient(when)
    pace = stripes * np.hypot(down, across)
    if least:
        # How fast the stripes come, evened out over the ground round about.
        crowd = blurred(np.where(covered, np.minimum(np.hypot(down, across), 0.2), 0),
                        10 * SUPER) / np.maximum(blurred(covered.astype("float32"),
                                                         10 * SUPER), 1e-3)
        halvings = np.ceil(np.log2(np.maximum(least * SUPER * crowd * stripes, 1e-6)))
        phase = phase / 2 ** np.clip(halvings, 0, 5)
        pace = pace / 2 ** np.clip(halvings, 0, 5)
    value = softened((covered & (phase - np.floor(phase) < duty)).astype("float32"),
                     soften * SUPER)
    if clear:
        # Ink where a stripe and its gap would still be narrower than `clear` px.
        pace = blurred(np.where(covered, np.minimum(pace, 1), 0).astype("float32"), 4 * SUPER)
        value *= edge((1 / (clear * SUPER) - pace) * 400)
    value *= 1 - np.clip((seams - 0.12) * 8, 0, 1)
    if solid:
        value = np.maximum(value * edge(plank_edge - channel), plank)
    else:
        line = LINE * SUPER / 2
        value *= edge(np.abs(plank_edge + line) - line - GAP * SUPER)
        value = np.maximum(value, edge(line - np.abs(plank_edge + line)))
    value = np.maximum(value * edge(stand_edge - channel), stand)
    # Centred on what is drawn.
    rows, columns = np.where(value > 0.5)
    side = SIZE * SUPER
    value = np.roll(value, (side // 2 - (rows.min() + rows.max()) // 2,
                            side // 2 - (columns.min() + columns.max()) // 2), (0, 1))[..., None]
    # Ivory on ink, and for a light ground ink on ivory.
    return [Image.fromarray(np.rint(ground * (1 - value) + figure * value).astype("uint8"))
            .resize((SIZE, SIZE), Image.Resampling.LANCZOS)
            for ground, figure in ((INK, IVORY), (IVORY, INK))]


def main():
    with zipfile.ZipFile(BRANDING / "loader-poses.zip") as poses:
        drawn = fields(poses)
    icon, home, small = (draw(*drawn, **how) for how in (ICON, HOME, SMALL))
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
