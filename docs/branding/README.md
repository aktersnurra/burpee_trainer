# Burpee Trainer icon

The icon is the whole burpee on one spot, in ivory (`#F4F2EE`) on ink (`#20201D`). The
loader's standing pose is solid and in front. Behind it the body goes down through the
squat to the push-up, and the ground it covers on the way is striped by when it gets
there: each pose's outline flows into the next, so the squat's heads are rings and the
hips a fan. The push-up is drawn in outline over the stripes. Where the stripes of
two steps meet and do not match, a line of ink parts them; where they would crowd into
grey there are half as many, or none. The 180 and 192px exports have wider stripes, and the favicon
sizes fewer and a solid push-up.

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
`loader-poses.zip` and writes every file above; which poses it goes through and how many
stripes there are to a step are its settings. Rerun the launch screens after it.

The root layout links the favicons and Apple touch icon. The existing
`priv/static/manifest.webmanifest` lists the install icons and retains the app's
name, start URL, scope, and warm-stone launch colors.

On iPhone, open the app in Safari and choose Share → Add to Home Screen. If an
existing installation still shows the old icon, remove and re-add its home-screen
shortcut. Run the normal `mix assets.deploy` step when deploying to regenerate
digested assets.

## Approved loading animation

The loader uses illustrated poses: a sculpted ivory silhouette with black contour
channels. The icon is drawn from two of them. It performs a six-count military burpee, including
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
