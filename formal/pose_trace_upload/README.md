# Pose trace upload: the model

`PoseTraceUpload.tla` models one workout's pose trace going from the phone's store to the
server: recording, leaving and resuming the workout, saving or deleting it, and batches whose
request or reply can be lost. It covers `assets/js/hooks/session_store.mjs`,
`pose_trace_uploader.mjs` and `Workouts.ingest_pose_trace_batch/6`.

## What is checked, and by what

| Property | Kind | Tool |
|---|---|---|
| `NoChunkLost`: a recorded chunk is on the phone or the server, unless the workout was deleted | interleaving | TLC |
| `LocalIndexesDistinct`, `CompleteIsEarned`, `StoredStays` | interleaving | TLC |
| `Settles`: a saved workout's trace ends up whole on the server and off the phone | liveness | TLC |
| the code does what the model's actions say | implementation | the JS and controller tests; nothing proves it |

Not modelled: payloads and size limits, sign-in errors, the "blocked" notices, several
workouts at once, two tabs.

## Running it

`formal/mise.toml` pins Java and fetches the TLA+ tools. Once, `mise trust formal/mise.toml`;
then, from `formal/`:

    mise run tlc

It checks two configurations. `MC_fixed.cfg` keeps the next chunk index across uploads, as the
code does, and passes everything. `MC.cfg` numbers a new capture from the chunks still on the
phone, as the code did until 2026-12-11, and must fail `NoChunkLost`: leave, upload, resume,
and the new chunk reuses index 0, is acknowledged and is dropped.

Last run 2026-12-11 (TLC 2.19): `MC_fixed.cfg` passed with 419 states, and with 5 chunks over
3 captures (2,908 states). Three broken copies each failed the property they should: a reply
that clears every chunk (`NoChunkLost`), a save that always completes the run
(`CompleteIsEarned`), and no fairness on replies (`Settles`).
