# The queue

Status: approved by the owner on 2026-12-07. First half of the headless coach handover
(the owner's spec, "Burpee trainer: headless coach handover spec"): the app runs workouts and
decides nothing; the owner's agent coaches through MCP.

## What the owner sees

Home shows the first planned item of this week: the workout, its day, and, for a coach's item,
the agent and its one-sentence reason. The controls are the bar's
(`docs/specs/2026-12-23-bar-and-words-design.md`): play starts it, workouts picks another from the
library by hand, and the coach opens Claude on a new chat with the workout
named (`claude.ai/new?q=…`); a tap on the total opens the sets. The owner says what to change and Claude changes it through MCP. Every link to the coach opens the account's default one (`Coach.Provider`, `Accounts.coaches/1`):
Claude, until another assistant has connected through MCP (noted from the client's name at
`initialize`) and the owner picks it from the menu a long press
(or right click) on the coach opens. The menu is there only with more than one connected. With
nothing planned Home asks for the week (below) and play opens the library. Once today is trained, Home says "Done
for today" and names what is next; the coach then opens Claude with "how did it go" typed, and a
workout picked by hand is Home's next again. Home shows no result: how it went is the agent's.

## A week that goes off its plan

Decided by the owner on 2026-12-24.

**A missed day.** A workout not done on its day moves to the next day by itself. It pushes that
day's workout to the day after, and so on, a workout a day, until a day with nothing planned takes
up the push. Once today is trained the missed one waits for tomorrow. What is pushed past Sunday
is skipped: nothing is carried into the next week.

**More minutes than days.** On any day of the week, when the minutes left are more than the days
left hold, Home asks: "60 min left, 2 days. 20 min won't fit.", with *Replan* and *Continue*. A
day holds what is planned for it, or 20 minutes with nothing planned, so a replan with longer
workouts answers the question by itself. Replan opens Claude with the numbers typed. Continue is
remembered for the week (`users.short_week`): Home does not ask again until the next one, and
`get_week` tells the coach (`finishing_short`) so that it does not press for more. Play starts
the workout shown whatever the answer.

**A week with nothing planned.** With minutes and days left and nothing planned on them, Home
says how many of each and offers two ways: *Plan it myself* and *Plan it with Claude*. A trained
day with nothing planned after it offers the same. Planning by hand is the library's sheet with
the days on top: a tap on a workout takes the day underlined and moves to the next one free, a tap
on a day plans that one, and the sheet closes once the week's minutes are planned or the days are
full. Two answers to one question are never on Home at once: an unplanned week is planned first.

## Lifecycle

```
planned ── session saved ──▶ done(session)
   ├────── replaced by hand ▶ undone
   └────── agent, or no day left ▶ skipped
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
- The dates themselves change when a day is missed, so Home, the cards and the agent read one
  and the same week. `Queue.Shift` (pure, property-tested) says what moves; `Home.move_missed/2`
  applies it, in one transaction, before Home or an MCP tool reads the queue. There is no job at
  midnight. A session in progress holds everything where it is: it may be the missed day's own,
  finished and not saved yet. An archived workout takes no day.
- An item from an earlier week stays planned and is not shown; the agent skips it.
- `Home.State.shortfall/1` and `unplanned?/1` (pure, property-tested) say what Home asks.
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

`/w/today` starts the workout Home shows, when it is today's, and `/w/<queue id>` that item, and both open the
runner. A session already in progress is resumed instead. Anything that cannot start
(nothing planned today, another user's item, a settled item) opens Home.

## Rules the app does not hold

The app reports facts: sessions, the week's minutes, the queue. The next session's type and
length, what a catch-up looks like, the rep ceiling and progression are text in the coach's prompt
(`Coach.AgentPrompt`); nothing in the app computes or checks them.

## Not yet built

`oauth_grants`, the agent button, the connect screen, the iCal feed, `propose_week` and
`commit_queue` are later milestones. The week reads sessions, by choice: it shows
minutes trained against the target, which the queue cannot.
