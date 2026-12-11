# Saving a finished workout: the model

`SessionSave.tla` models the completion screen's Save: the tap, the request over LiveView, a
connection that drops or a page that reloads at any point, and the server's one transaction.
It covers `saveCompletion`, `disconnected` and `reconnected` in
`assets/js/hooks/session_hook.js`, `session_completed.mjs`, `SessionLive`'s mount and
`save_session`, and `Workouts.complete_session/4`. A video's completion is driven from the
server and is not in it.

## What is checked, and by what

| Property | Kind | Tool |
|---|---|---|
| `SavedOnce`: the server completes a workout once | interleaving | TLC |
| `HomeMeansSaved`: Home after a save means the server has it | interleaving | TLC |
| `StoredIsShown`: what was stored is what the screen showed | interleaving | TLC |
| `Settles`: a Save that was asked for ends in a saved workout, unless the server refuses or the athlete changes the result or reloads | liveness | TLC |
| the code does what the model's actions say | implementation | the JS and LiveView tests; nothing proves it |

Not modelled: the phone's draft failing to write, the pose trace (see `../pose_trace_upload`),
discarding, two tabs, LiveView's own reload after a 30 second timeout (a reload is in the
model, but not as something that must happen).

## The three configurations

`mise run tlc` in `formal/` runs them.

- `MC_fixed.cfg`: the code as it is. A Save without an answer is reported and sent again when
  the connection is back. Passes everything.
- `MC.cfg`: the code until 2026-12-11, which waited for an answer that could not come. Must
  fail `Settles`, two ways: Save tapped while offline, and an answer lost with the
  connection. The button stayed disabled until a reload.
- `MC_late.cfg`: as the code is, plus a request that still reaches the server after its
  connection is gone. Must fail `StoredIsShown`: tap Save, reload at once, change the result;
  the first request lands and the phone goes Home showing the changed result while the
  server has the first. This is open: the window is a few milliseconds and needs a reload or
  a drop in it. Closing it means the server comparing a second save with the first.

Last run 2026-12-11 (TLC 2.19): 370 states for the first two, as recorded above. Two broken
copies failed as they should: a refusal answered as saved (`HomeMeansSaved`), and a server
that completes a completed workout (`SavedOnce`, with late delivery).
