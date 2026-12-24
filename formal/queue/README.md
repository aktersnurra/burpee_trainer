# The queue with two writers: the model

`Queue.tla` models one day's queue: the coach schedules and skips through MCP, the owner
picks by hand, starts, saves and discards, on two screens at once (a phone and a desktop, two
tabs, a link opened twice). It covers `BurpeeTrainer.Queue` (`schedule/2`, `start/3`,
`skip/2`, `move_missed/3`, `complete_for_session/1`, `release_for_session/1`) and the session transactions in
`Workouts` that call it.

## What is checked, and by what

| Property | Kind | Tool |
|---|---|---|
| `DoneIsEarned`: an item is done only through a saved session, its own | interleaving | TLC |
| `DoneIsNotOffered`: a workout that was done is not still offered as planned | interleaving | TLC |
| `NoStraySession`: a session in progress belongs to the item it was started from, unless that item was skipped or replaced meanwhile | interleaving | TLC |
| `OneSessionPerItem`: an item is never in progress twice | interleaving | TLC |
| the code does what the model's actions say | implementation | `test/burpee_trainer/queue_test.exs`; nothing proves it |

A missed day's move (`move_missed/3`) is one transaction that changes dates, which are not
modelled, and skips what is left without a day: the model's `CoachSkips`, whoever does it. The
code does it only while no session is in progress.

Not modelled: dates and the week, the workout itself, edits that repoint an item, more than
one user. A screen is taken to be able to start an item whenever the item is planned, since
another screen's start may not have reached it; one screen alone is kept from this by Home
showing the session in progress.

## The two configurations

`mise run tlc` in `formal/` runs them.

- `MC_fixed.cfg`: starting an item is one transaction, and an item that holds a session in
  progress resumes it. Passes everything.
- `MC.cfg`: the start until 2026-12-11, three separate steps (read the item, create the
  session, attach it) that always made a new session. Must fail: two screens start the same
  item, the item ends up holding the second session (`OneSessionPerItem`, `NoStraySession`),
  and saving the first leaves the item planned and the second session in progress
  (`DoneIsNotOffered`). TLC reports whichever of the three it reaches first.

Two things the model allows and the code does, on purpose or not yet decided:

- The coach can skip an item whose session is in progress. The session can still be saved; the
  item stays skipped.
- A pick by hand replaces an earlier pick whose session is in progress, the same way.

Last run 2026-12-11 (TLC 2.19): 1,411 states for `MC_fixed.cfg`. Two broken copies failed as
they should: a start that never resumes, and a save that marks every planned item done.
