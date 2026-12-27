# Burpee Trainer icon

The icon is Leonardo's Vitruvian Man doing a burpee, in the lines of the Mexico 68
identity, ivory (`#F4F2EE`) on ink (`#20201D`). One body stands on one spot in four of
the loader's poses: standing, solid and in front, and behind it the squat, the hands on
the floor and the push-up, each a dark shape with an outline, the nearer hiding the
farther. They stand in a square as tall as the body and as wide as the push-up, and in a
circle about the navel that rests on the ground. Lines follow the bodies' outline
outward, evenly spaced, and fill the circle. The standing pose is tidied into one
figure: the channels along its back and between its legs are filled and the back's line
is evened out; the arm's line stays. The 180 and
192px exports have fewer, heavier lines; the favicon sizes are the standing pose and
the push-up, filled.

| File | Purpose |
|---|---|
| `icon-1024.png` | 1024 × 1024 master export |
| `../../priv/static/images/icon-512.png` | 512 × 512 PWA icon |
| `../../priv/static/images/icon-192.png` | 192 × 192 PWA icon |
| `../../priv/static/images/apple-touch-icon.png` | 180 × 180 iOS home-screen icon |
| `../../priv/static/images/favicon-32.png` | 32 × 32 browser icon |
| `../../priv/static/favicon.ico` | Multi-size ICO browser fallback |
| `icon-light-1024.png`, `../../priv/static/images/icon-light-512.png`, `icon-light-192.png` | The same in ink on ivory, for a light ground; the launch screens are drawn from the first |

The exports have an opaque background, ink but for the light set; the 1024px export stays outside the public
assets. `python3 scripts/render_icon.py` (Pillow and NumPy required) draws the icon from
`loader-poses.zip` and writes every file above; which poses it draws and how far apart
and how thick the lines are are its settings. Rerun the launch screens after it.

The root layout links the favicons and Apple touch icon. The existing
`priv/static/manifest.webmanifest` lists the install icons and retains the app's
name, start URL, scope, and warm-stone launch colors.

On iPhone, open the app in Safari and choose Share → Add to Home Screen. If an
existing installation still shows the old icon, remove and re-add its home-screen
shortcut. Run the normal `mix assets.deploy` step when deploying to regenerate
digested assets.

## Approved loading animation

The loader uses illustrated poses: a sculpted ivory silhouette with black contour
channels. The icon is drawn from four of them. It performs a six-count military burpee, including
the push-up, with no upward jump or clap.

The approved version has a deliberate pose-by-pose rhythm: 19 source frames over
2.8 seconds. The first and last standing poses match. Identical holds may be
coalesced by the encoders. This version does not use optical-flow interpolation.

The poses are ivory on black; the exports invert them for the light-only app: a dark
ink silhouette (`#20201D`) on a transparent background, so the loader sits on any surface.

Exports under `priv/static/images/`:

- `burpee-loader.webp`: preferred lossless animation with smooth alpha.
- `burpee-loader.gif`: fallback with binary alpha, soft edges matted against the stone.
- `burpee-loader-still.png`: standing pose for reduced motion.

All exports are 192px square. The shared `burpee_loader/1` component selects the still
image when `prefers-reduced-motion: reduce` is enabled. Existing status labels provide
accessible loading announcements.

## Launch screens

`apple-touch-startup-image` files in `priv/static/images/startup/` show the light icon's
drawing, in ink with no tile, on the warm-stone background while a home-screen launch
loads. Regenerate them with
`python3 scripts/render_startup_screens.py` (Pillow required). iOS caches launch images
per home-screen shortcut: remove and re-add the shortcut to see a new one.

The approved source poses are preserved in `loader-poses.zip`. Reproduce all
exports with `python3 scripts/render_burpee_loader.py` (Pillow and NumPy required).
