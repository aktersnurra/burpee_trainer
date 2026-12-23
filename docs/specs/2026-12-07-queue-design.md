# The queue

Status: approved by the owner on 2026-12-07. First half of the headless coach handover
(the owner's spec, "Burpee trainer: headless coach handover spec"): the app runs workouts and
decides nothing; the owner's agent coaches through MCP.

## What the owner sees

Home shows the first planned item of this week: the workout, its day, and, for a coach's item,
the agent and its one-sentence reason. A workout not done on its day stays next ("From Monday")
until it is done, skipped or the week ends. On the last two days of the week, with more workouts
still planned than days left, Home adds one line ("3 workouts left, 2 days") with a link that
opens Claude to reschedule; play still starts the workout shown. The controls are the bar's
(`docs/specs/2026-12-23-bar-and-words-design.md`): play starts it, workouts picks another from the
library by hand, and the coach opens Claude on a new chat with the workout
named (`claude.ai/new?q=…`); a tap on the total opens the sets. The owner says what to change and Claude changes it through MCP. Every link to the coach opens the account's default one (`Coach.Provider`, `Accounts.coaches/1`):
Claude, until another assistant has connected through MCP (noted from the client's name at
`initialize`) and the owner picks it from the menu a long press
(or right click) on the coach opens. The menu is there only with more than one connected. With
nothing planned Home says so and play opens the library. Once today is trained, Home says "Done
for today" and names what is next; the coach then opens Claude with "how did it go" typed, and a
workout picked by hand is Home's next again. Home shows no result: how it went is the agent's.

## Lifecycle

```
planned ── session saved ──▶ done(session)
   ├────── replaced by hand ▶ undone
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
  plain sentence, at most 280 characters, no internal ids. It also needs a review, the
  coach's own criticism of the workout under the same limits; the owner is not shown it.
- Within a day the item scheduled last comes first, so a pick by hand goes ahead of the
  coach's. A day holds one pick by hand: picking another undoes the earlier one.
- A planned item from an earlier day of this week stays planned and is Home's next, earliest
  day first. One from an earlier week stays planned and is not shown; the agent skips it.
- `Home.State.catch_up/1` (pure, property-tested) says when the weekend holds more workouts
  than days. It only asks: the app moves and skips nothing.
- A planned item holds the session started from it; saving the session marks the item done
  in the same transaction.
- An item whose workout was archived is passed over on Home. An edited workout replaces the
  old one in every planned item.
- The agent's name is the app's to set, never a tool argument. Until the app reads its OAuth
  grants it is "Claude".

## MCP

`queue_workout` (date, reason, the coach's review of the workout, and `workout_id` or a new
`workout`) schedules one coach item
and tells open Home screens. `get_queue` (optional `from`) lists items of every status.
`skip_queue_item` marks a planned item skipped; to move a workout the agent skips it and
queues it again.

## Links

`/w/today` starts the workout Home shows (today's, or one left from earlier in the week) and `/w/<queue id>` that item, and both open the
runner. A session already in progress is resumed instead. Anything that cannot start
(nothing planned today, another user's item, a settled item) opens Home.

## Rules the app does not hold

The app reports facts: sessions, the week's minutes, the queue. The next session's type and
length, weekend catch-up, the rep ceiling and progression are text in the coach's prompt
(`Coach.AgentPrompt`); nothing in the app computes or checks them.

## Not yet built

`oauth_grants`, the agent button, the connect screen, the iCal feed, `propose_week` and
`commit_queue` are later milestones. The week reads sessions, by choice: it shows
minutes trained against the target, which the queue cannot.
