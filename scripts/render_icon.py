#!/usr/bin/env python3
"""Draw the app icon as SVG (Python 3, standard library only).

An ivory athlete at the top of the push-up, the sun behind the shoulders, rays to the
edges. Writes `docs/branding/icon.svg` (the icon) and `docs/branding/icon-small.svg`
(fewer rays, heavier outline, no muscle lines: the favicon sizes).
"""
import math
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
OUTPUT = ROOT / "docs/branding"
IVORY = "#F4F2EE"  # base-100, the app's paper
INK = "#20201D"  # base-content
SUN = "#FFA557"  # pace-steady, the runner's on-the-beat orange
RAY = "#E8622C"

# The head in profile, facing right, around its own centre.
HEAD = [
    (0, -56), (26, -51), (41, -34), (46, -17), (45, -8), (57, 7), (47, 13), (49, 21),
    (46, 28), (43, 35), (45, 46), (31, 55), (8, 50), (-12, 40), (-28, 30), (-45, 12),
    (-51, -12), (-40, -40), (-22, -52),
]
# Heel to skull along the body's axis: (share of the ankle-to-shoulder length, back, front).
BODY = [
    (0.0, 16, 13), (0.05, 21, 16), (0.15, 41, 21), (0.25, 30, 23), (0.31, 28, 29),
    (0.40, 45, 43), (0.52, 52, 48), (0.60, 67, 43), (0.66, 59, 42), (0.73, 42, 45),
    (0.80, 45, 50), (0.88, 60, 66), (0.95, 69, 76), (1.00, 63, 64), (1.05, 55, 46),
    (1.10, 44, 26), (1.15, 36, 17), (1.19, 30, 14),
]
# Shoulder to wrist: deltoid, triceps, elbow, forearm.
ARM = [
    (-0.16, 16, 14), (-0.11, 40, 36), (0.0, 56, 52), (0.12, 55, 53), (0.27, 43, 50),
    (0.40, 40, 45), (0.52, 32, 34), (0.60, 27, 28), (0.68, 34, 30), (0.78, 31, 27),
    (0.90, 22, 20), (1.0, 19, 18), (1.09, 19, 18),
]
FOOT = [(160, 694), (196, 702), (207, 727), (222, 743), (240, 753), (240, 761), (198, 761),
        (181, 748), (158, 729), (149, 711)]
HAND = [(744, 742), (778, 738), (802, 745), (838, 750), (868, 755), (875, 760), (866, 765),
        (744, 765)]
ANKLE, SHOULDER = (176, 716), (742, 474)
ARM_TOP, WRIST = (750, 468), (757, 730)


def sub(a, b): return (a[0] - b[0], a[1] - b[1])
def add(a, b): return (a[0] + b[0], a[1] + b[1])
def mul(a, k): return (a[0] * k, a[1] * k)


def unit(a):
    length = math.hypot(*a)
    return (a[0] / length, a[1] / length)


def smooth(points):
    """A closed Catmull-Rom curve through the points, as SVG path data."""
    n = len(points)
    d = f"M{points[0][0]:.1f} {points[0][1]:.1f}"
    for i in range(n):
        p0, p1, p2, p3 = (points[(i + k) % n] for k in (-1, 0, 1, 2))
        c1 = add(p1, mul(sub(p2, p0), 1 / 6))
        c2 = sub(p2, mul(sub(p3, p1), 1 / 6))
        d += f"C{c1[0]:.1f} {c1[1]:.1f} {c2[0]:.1f} {c2[1]:.1f} {p2[0]:.1f} {p2[1]:.1f}"
    return d + "Z"


def limb(start, end, profile):
    """The outline of a limb: at each share of start-to-end, so far out on either side."""
    d = unit(sub(end, start))
    length = math.hypot(*sub(end, start))
    n = (d[1], -d[0])
    centres = [(add(start, mul(d, t * length)), a, b) for t, a, b in profile]
    return [add(c, mul(n, a)) for c, a, _ in centres] + [sub(c, mul(n, b)) for c, _, b in centres][::-1]


def sample(points, per=12):
    """Points along an open Catmull-Rom curve through the points."""
    out = []
    n = len(points)
    for i in range(n - 1):
        p0, p1, p2, p3 = points[max(i - 1, 0)], points[i], points[i + 1], points[min(i + 2, n - 1)]
        for s in range(per):
            t = s / per
            out.append(tuple(
                0.5 * (2 * p1[k] + (p2[k] - p0[k]) * t
                       + (2 * p0[k] - 5 * p1[k] + 4 * p2[k] - p3[k]) * t * t
                       + (3 * p1[k] - p0[k] - 3 * p2[k] + p3[k]) * t ** 3)
                for k in (0, 1)))
    return out + [points[-1]]


def muscle_line(points, width):
    """A stroke through the points that swells to `width` mid-way and ends in points."""
    pts = sample(points)
    n = len(pts)
    left, right = [], []
    for i, p in enumerate(pts):
        d = unit(sub(pts[min(i + 1, n - 1)], pts[max(i - 1, 0)]))
        half = width / 2 * math.sin(math.pi * i / (n - 1)) ** 0.8
        left.append(add(p, (d[1] * half, -d[0] * half)))
        right.append(sub(p, (d[1] * half, -d[0] * half)))
    outline = " L".join(f"{x:.1f} {y:.1f}" for x, y in left + right[::-1])
    return f'<path d="M{outline}Z" fill="{INK}"/>'


def shape(points, outline=0):
    stroke = (f' stroke="{INK}" stroke-width="{outline}" stroke-linejoin="round"' if outline else "")
    return f'<path d="{smooth(points)}" fill="{INK if outline else IVORY}"{stroke}/>'


def figure(outline, muscles):
    """The athlete, facing right, hands and toes on y = 764."""
    d = unit(sub(SHOULDER, ANKLE))
    length = math.hypot(*sub(SHOULDER, ANKLE))

    def on_body(t, back):
        return add(add(ANKLE, mul(d, t * length)), mul((d[1], -d[0]), back))

    def on_arm(t, front):
        return (ARM_TOP[0] + (WRIST[0] - ARM_TOP[0]) * t + front, ARM_TOP[1] + (WRIST[1] - ARM_TOP[1]) * t)

    turn = math.radians(10)
    head = [(858 + 0.93 * (x * math.cos(turn) - y * math.sin(turn)),
             408 + 0.93 * (x * math.sin(turn) + y * math.cos(turn))) for x, y in HEAD]
    behind = [limb(ANKLE, SHOULDER, BODY), FOOT, head]
    arm = [limb(ARM_TOP, WRIST, ARM), HAND]
    # An ink edge round everything, then the body, then the arm with its own ink edge:
    # the arm reads in front of the chest.
    out = [shape(s, outline * 2) for s in behind + arm] + [shape(s) for s in behind]
    if muscles:
        out += [muscle_line([on_body(t, back) for t, back in line], width) for line, width in [
            ([(0.965, -4), (0.90, 2), (0.83, 18), (0.775, 34)], 7),  # lat
            ([(0.865, -52), (0.85, -36), (0.845, -22)], 6),  # ribs
            ([(0.825, -46), (0.81, -32), (0.805, -19)], 6),
            ([(0.785, -42), (0.772, -29), (0.768, -17)], 5),
            ([(0.565, 48), (0.575, 24), (0.60, 6), (0.635, -6)], 8),  # glute
            ([(0.55, 2), (0.47, 4), (0.40, 3), (0.34, 2)], 7),  # thigh
            ([(0.265, 5), (0.20, 9), (0.13, 8), (0.07, 4)], 6),  # calf
        ]]
    out += [shape(s, outline) for s in arm] + [shape(s) for s in arm]
    if muscles:
        out += [muscle_line([on_arm(t, front) for t, front in line], width) for line, width in [
            ([(0.10, -52), (0.24, -22), (0.31, 0), (0.22, 26), (0.12, 44)], 7),  # deltoid
            ([(0.33, -6), (0.42, -14), (0.52, -12)], 6),  # triceps
            ([(0.66, 4), (0.76, 0), (0.88, -2)], 5),  # forearm
        ]]
    return "".join(out)


def rays(cx, cy, inner, count, ground):
    """Rays from the sun to past the edges, one straight up; none that only peeks over the ground."""
    out = []
    step = 2 * math.pi / count
    for i in range(count):
        a0 = -math.pi / 2 - step / 4 + step * i
        a1 = a0 + step / 2
        if cy + (inner + 60) * math.sin((a0 + a1) / 2) > ground:
            continue
        corners = [(cx + r * math.cos(a), cy + r * math.sin(a)) for r, a in
                   [(inner, a0), (1400, a0), (1400, a1), (inner, a1)]]
        out.append('<path d="M' + " L".join(f"{x:.1f} {y:.1f}" for x, y in corners) + f'Z" fill="{RAY}"/>')
    return "".join(out)


def icon(sun, radius, gap, count, ground, scale, shift, outline, muscles):
    cx, cy = sun
    return (
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024">'
        f'<rect width="1024" height="1024" fill="{INK}"/>'
        + rays(cx, cy, radius + gap, count, ground)
        + f'<circle cx="{cx}" cy="{cy}" r="{radius}" fill="{SUN}"/>'
        f'<rect y="{ground}" width="1024" height="{1024 - ground}" fill="{INK}"/>'
        f'<g transform="translate({512 + shift} {ground}) scale({scale}) translate(-512 -764)">'
        + figure(outline, muscles) + "</g></svg>\n"
    )


def main():
    (OUTPUT / "icon.svg").write_text(icon(
        sun=(676, 590), radius=318, gap=34, count=16, ground=862, scale=1.08, shift=-28,
        outline=11, muscles=True))
    (OUTPUT / "icon-small.svg").write_text(icon(
        sun=(676, 590), radius=330, gap=44, count=12, ground=880, scale=1.16, shift=-24,
        outline=17, muscles=False))


if __name__ == "__main__":
    main()
