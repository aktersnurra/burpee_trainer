# The workout card in Claude

Status: approved by the owner on 2026-12-08 and built, the coach's review included. The
drawings are the "Final" rows of the design canvas ("Burpee trainer: queue Home UI"). The
card has run only against a stand-in host, not yet in Claude.

## What the owner sees

Asked "what's today?", Claude answers with one sentence of why and a card the app draws inside
the chat:

- the day, the workout's name as the heading, and one line (minutes, reps, the change from
  last time), centred as on Home;
- the path: reps per session of this goal so far, today as an open ring, and a dotted line
  from the goal's baseline to its target;
- the reps in each minute of the workout as bars, so the work and the rests show at a glance
  (a set's change from last time is in the open list);
- centred: the play pill with the camera toggle on its left and the warm-up on its right; under them
  "All 8 sets", which opens the list below.

The toggles say how play starts the workout: a solid icon is on, an outline struck through
is off. They begin as the
account last started a workout (on Home, or from a card), or as the owner told Claude for
this one ("with the camera today"). A tap changes this card only; play starts that way, sets
the device's own toggles on Home to match, and the account remembers it.

The open list shows each set's reps, work and rest. Under it is one sentence and up to two
suggestions Claude wrote for the whole workout. A tap on a set shows that set's sentence and
suggestions under its row. A tap on a suggestion sends it as the owner's message; Claude
changes the workout through the queue tools and shows a new card. A long session folds equal
sets into runs ("7–16"); a tap opens a run.

A card that is no longer the plan has no play button and no suggestions: done ("Done, 43
reps" and the path), left undone in an earlier week ("Not done"), replaced or skipped ("No
longer planned"). A workout not done on its day keeps its play button until its week ends, as
on Home.
A past day shows its date. A card for a day other than today names the day.
With no goal there is no dotted line; with no history there is no graph.

## Changing a card in place

Each card registers one tool of its own with the host (a view's `tools/list` and `tools/call`,
from the specification's draft; the stable 2026-01-26 text has only the view calling the
server). The workout card's `update_card` takes what `show_workout` takes; the card calls
`show_workout` itself, so the server checks it the same way, and then shows that item in place
of the one it had, with the new sentence and suggestions. The week card's `refresh_week_card`
takes nothing and reads the week again. A host without this never asks for the tools, and
Claude shows a new card as before. Not yet seen working in Claude.

## Rules

- The card draws and decides nothing. Every number comes from the app's facts; every sentence
  and suggestion comes from Claude.
- Tools that read or plan stay text only. One tool shows the card, so Claude reads and plans
  as often as it needs and shows once.
- What the card shows, the model gets as data: one payload feeds both.
- A suggestion is a message, never an edit. The card writes nothing to the app.
- The card reads the item's status every time it is drawn, so an old card in the chat goes
  quiet by itself.

## MCP

`show_workout` takes a queue item `id` and what Claude wrote: `why` and up to two
`suggestions` for the workout, and optionally, per set, a `why` and up to two `suggestions`.
`camera` and `warmup` (booleans) are given only when the owner said how to start this one.
Each sentence passes `Coach.Rationale`. It returns the card's payload as `structuredContent`
and names the card (`_meta.ui.resourceUri`). Its description says the result is shown to the
athlete as a card and is not to be repeated in text.

The payload, built by a pure function from the queue item, its workout, the goal for that
burpee type and the sessions since the goal's baseline:

- `item`: id, date, status, the app's link (`/w/<id>`);
- `workout`: name, minutes, reps, and each set's reps, work and rest;
- `previous`: the last session of the same burpee type and length (within ten seconds,
  warm-ups left out) before the item's day: what was done, what was planned, and the
  planned reps per set. "Up from 40" is against what was planned then. A set carries `was`
  only when both workouts have as many sets;
- `path`: dated reps per session of that type and length, and the goal's baseline and
  target when a goal is active and the workout is 20 minutes (a goal is counted in those).
  Without a goal the path looks back eight weeks;
- `start`: `camera` and `warmup`, as the account last started (`users.start_camera`,
  `users.start_warmup`; a Home toggle and a link that says both write them), with what
  `show_workout` was given on top. The card takes it once; later reads do not move its toggles;
- `coach`: the sentences and suggestions, as given.

`get_workout_card` (queue item `id`) returns the same payload without `coach`. Only the card
calls it (`_meta.ui.visibility: ["app"]`), when it is drawn again.

The card is one HTML resource, `ui://burpee/workout-card`, type `text/html;profile=mcp-app`,
listed and read through the server's existing `resources/*`. It takes the host's theme and
type, has no background or border of its own, reports its height, and holds no scroll.

What the card tells the host:

| The owner | The card |
|---|---|
| taps play | opens `/w/<id>?camera=1&warmup=0` as its toggles stand (`ui/open-link`) |
| taps a suggestion | sends its text as the owner's message (`ui/message`) |
| taps a set | tells the model which set is selected (`ui/update-model-context`) |

The runner a link opens (`/session/<id>?wait=1`) shows the workout's name and a play mark and
starts on a tap: nobody has pressed play on that page yet, and the count-in would otherwise
run while it opens. A video already waits for a tap.

A link that carries both choices sets the device's two start cookies, which the runner reads,
and the account's memory, then starts as any link does. The card cannot read the device's
cookies (it runs on the host's origin), which is why the account remembers.

A host that draws no cards still gets the payload as text, and `get_queue` already tells
Claude to link to `/w/<id>`.

## The coach reviews its plan

`Coach.AgentPrompt` has a step: before
queueing, Claude checks its workout against the last sessions and the rules and says what it
would criticise. `queue_workout` takes a `review` (one sentence, checked like a reason) and
refuses without it. The app stores it with the item (`queue_items.review`), returns it in
`get_queue` and shows it nowhere.

## The week card

Asked how the week is going, Claude calls `show_week` (no arguments) and the app draws a
second card, `ui://burpee/week-card`:

- the week bar from the top of Home: minutes done of the target, the week's dates, the line;
- the seven days, a letter each with a mark under it in the type's colour: filled is a session
  done, a ring is one queued, a speck is a free day. Today's letter is bold;
- the next queued workout set as Home sets it, centred: the day ("Today", "From Monday"), the
  name as the heading, minutes and reps, and the play pill with the camera toggle on its left and the
  warm-up on its right, as on the workout card: they start as the account last started a workout and
  play opens the runner as they stand. With nothing queued it says "Nothing planned", or "Done"
  with the sessions and the streak once the target is met.

Both cards use the app's own pieces (its week bar, heading, play pill and type colours) so
they read as the app; the font is the host's. What is not planned yet is Claude's to say.

The payload (`Mcp.WeekCard`, `build/1` pure): `week` (start, today, minutes done and target,
streak), `sessions` (done ones, then this week's queued ones by day: status, date, type,
minutes, queue id) and `next`, the workout card's payload for the next queued workout. The
card's actions are play and its two toggles. Drawn again, it calls `show_week` itself and shows the week as it stands.

## Not in this spec

The card that eases off (the beat line over the path) is drawn on the canvas and comes
later. A done card seen on a later day is not drawn.

## To check in the build

- Whether Claude's mobile apps draw MCP cards; the web and desktop apps do.
- The domain Claude needs for the card's frame (`_meta.ui.domain`) and its content policy.
- That a short inert card does not jump while it loads: the payload a card was drawn from
  carries its status.

## Tests

The week card: a property that its row is what was done, then this week's queued workouts by
day, never next week's; a tool test that `show_week` returns the owner's week and names its
card, and that an empty week has no rows.

A property for the payload function: differences against `previous` add up to the change in
total reps. Folding sets into runs is the card's own drawing and has no test. Tool tests: `show_workout` and `get_workout_card`
refuse another user's item; a sentence that fails `Rationale` shows nothing. The card's
accessibility contract (the play button's name, the expander's `aria-expanded`, the toggles' `aria-pressed`, 44px targets,
reduced motion) was checked by hand in a browser; the page has no automated test.
