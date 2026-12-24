# A bar on every screen; the workout and the week as words

Status: approved by the owner on 2026-12-23 from the drawn screens. The visual rules are in
`docs/ui.md`; this is why, and how the parts behave.

## Why

Home's controls moved from state to state, each screen had its own way to the next, and the
workout was boxes that said little. The owner asked for one place for every control, one way to
write a workout whether its sets are even or not, fewer sizes of type, and to stop an accidental
start.

## The bar

`BurpeeTrainerWeb.NavBar` is rendered once by `HomeLive`, outside the screen, so its places and
its state survive moving between Home and Progress. What play does follows Home's state:

| Home's state | Play |
|---|---|
| a workout is next, or one picked by hand after training | arms, then starts it |
| a session is in progress | arms, then resumes it; the library is off |
| trained, nothing planned, or the week's facts could not be read | an outline that opens the library |

Arming lives in the browser (`js/hooks/nav_bar.mjs`): `data-play` is `armed`, then `starting`. The
start is LiveView's own click on play, held back. It is sent when the ink has covered the screen:
sent earlier, a fast server showed the count-in, had it covered, and showed it again. A second
tap within 400ms of the first is the same tap. A start the server refuses gives the bar back
after 1.5 s. If the workout goes away while play counts (trained on another device), it stops.

iOS lets a page make sound only from a tap, and the start may come five seconds after one, so the
first tap on play makes the audio context the runner then uses (`primeAudio`).

A link from the chat opens the runner without the bar and waits for a tap, as before.

## The library

It opens over either screen, at any time but during a session. A pick queues the workout for
today by hand, as before; after training, today's pick by hand is Home's workout again, so
training twice in a day needs no other way in. From a week with nothing planned it plans the days
left instead (`docs/specs/2026-12-07-queue-design.md`). Removing a workout is the coach's (`archive_workout`):
the trash in the list is gone.

## One way to write a workout

`Workouts.Shape.lines/1` gives a line for each run of equal sets: how many of how many, how often a
rep starts, the rest after each. The last set joins the run before it although nothing rests after
it. Home's table, the library's rows and the workout card in Claude read the same lines.

## The coach's words

Progress shows the look back (`set_coach_note`'s `review`), or the note when there is none. Home
shows only the workout's own reason.

## Checked by hand

In headless Chrome at 390, 820 and 1440px: the start and the return frame by frame, the five
seconds, every way of stopping it, the library from both screens, the chart's types and points,
the coach menu. Left for the phone: the sound after an automatic start, the long press on the coach
icon, the sheet's pull, and the browser's swipe back.
