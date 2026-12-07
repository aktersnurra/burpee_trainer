# The queue

Status: approved by the owner on 2026-12-07. First half of the headless coach handover
(the owner's spec, "Burpee trainer: headless coach handover spec"): the app runs workouts and
decides nothing; the owner's agent coaches through MCP.

## What the owner sees

Home shows the first planned item dated today or later: the workout, its day when that is not
today, and, for a coach's item, the agent and its one-sentence reason. Start runs it. Undo
takes it off in one tap. The drawer picks another by hand. With nothing planned Home is the
library. Once today is trained, Home shows the result and points to the agent for how it went.

## Lifecycle

```
planned ── session saved ──▶ done(session)
   ├────── Undo ───────────▶ undone
   └────── agent ──────────▶ skipped
```

Only a planned item changes. Nothing is deleted, so the agent sees what was rejected.
Deleting a saved session plans its item again.

## Rules

- An item is a `Queue.Item`: its workout (`{:plan, id}` or `{:video, id}`), day, source
  (`:manual` or `{:coach, agent}`), reason and status (`:planned`, `{:done, session_id}`,
  `:undone`, `:skipped`). An agent exists only in a coach source and a session only in a done
  status; `CHECK` constraints on `queue_items` hold the same.
- Input becomes a `Queue.Draft` before it is scheduled. A coach's draft needs a reason: one
  plain sentence, at most 280 characters, no internal ids.
- Within a day the item scheduled last comes first, so a pick by hand goes ahead of the
  coach's. A day holds one pick by hand: picking another undoes the earlier one.
- A planned item from a past day stays planned; Home does not show it. The agent moves or
  skips it.
- A planned item holds the session started from it; saving the session marks the item done
  in the same transaction.
- An item whose workout was archived is passed over on Home. An edited workout replaces the
  old one in every planned item.
- The agent's name is the app's to set, never a tool argument. Until the app reads its OAuth
  grants it is "Claude".

## MCP

`queue_workout` (date, reason, and `workout_id` or a new `workout`) schedules one coach item
and tells open Home screens. `get_queue` (optional `from`) lists items of every status.

## Not yet built

`skipped` has no writer. `oauth_grants`, the agent button, the connect screen, `/w/<id>`
deep links, the iCal feed, `propose_week` and `commit_queue` are later milestones. The week
bar still reads sessions, not the queue.
