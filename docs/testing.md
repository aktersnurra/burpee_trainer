# Testing

## Policy

Keep a test only when it would fail on a real regression of user-visible behavior, a data-integrity or ownership rule, or a pure-core invariant.

Delete tests that:

- assert prompt strings, copy, CSS classes, or markup structure **only for styling or structure**. Keep assertions that establish accessibility contracts, including roles, ARIA labels, screen-reader behavior, keyboard operation, `prefers-reduced-motion`, and 44px target size;
- test private helpers or internal call shapes rather than behavior;
- mock the unit under test or replay a provider answer through code that only forwards it;
- cover removed or unreachable code; or
- duplicate a full flow without adding a distinct failure mode.

The app makes no provider calls, so neither do the tests. Property-based tests cover the pure cores: the rest fitter, Home state and what Home asks about the week, how a missed day shifts the queue (`Queue.Shift`), the queue's lifecycle (by example), weekly policy and week window, levels, goals and gauges, fatigue, coach memory batches, insight metrics, the set breakdown, the workout card's payload (`Mcp.WorkoutCard`), and how a longer session's reps scale (`Coach.Endurance`). `PlanCompiler` and `WorkoutRequest` validation are covered by examples.

The camera's rep counter is checked against a reference (`assets/js/hooks/pose_burpee_hsmm_differential_test.mjs`): 1,500 short random recordings, each decoded by the counter and by `pose_burpee_hsmm_reference.mjs`, which tries every phase sequence the model allows and scores it from the model's definition. The counter's phases must be as probable as the best, its reps must be the burpees in those phases, and counting live with a long lag must agree with counting afterwards. It does not cover the live counter at its real lag of four ticks, where deciding early can differ from the best sequence by design; the recorded sessions (item 10 below) cover that.

## Core flow suite

The full-flow suite has one file for each user-visible behavior below:

1. Archiving preserves completed snapshots, and Home passes over a queue item whose workout is gone: `test/burpee_trainer_web/flows/archive_flow_test.exs`
2. Lost completion acknowledgement retry and reconnect settlement: `test/burpee_trainer_web/flows/offline_completion_flow_test.exs`
3. Foreign-user queue, archive, memory, and completion attacks rejected without side effects: `test/burpee_trainer_web/flows/ownership_flow_test.exs`
4. Video selection from Home through logging and History: `test/burpee_trainer_web/flows/video_workout_flow_test.exs`
5. Fresh and upstream-shaped databases reach the final schema and preserve the specified data rules: `test/burpee_trainer/schema_migration_test.exs`
6. A compiled program drives the JavaScript runner and durable session-store finalization end to end: `assets/js/hooks/session_runner_flow_test.mjs`
7. The queue on Home: an empty queue is an unplanned week, with the library in the bar; a workout Claude queues through the MCP server shows on an open Home with Claude's name and reason; starting and saving it marks it done and Home points to the coach and names what is next; `/w/today` and `/w/<id>` open the runner and never another user's item: `test/burpee_trainer_web/flows/queue_flow_test.exs`
8. A fresh user is asked to plan the week, one tap from the workouts: `test/burpee_trainer_web/live/home_first_use_test.exs`; planning it by hand, a tap a day, and choosing to finish a week short: `test/burpee_trainer_web/live/home_plan_week_test.exs`
9. Claude's look back heads Progress, its note stands in when there is none, and the goals it proposed follow; a type's name over the chart hides its line: `test/burpee_trainer_web/flows/history_summary_flow_test.exs`
10. Real recorded 20-minute sessions, replayed through the camera's rep detector (HSMM), count exactly their reps: a steady one (140) and one that slipped with a long pause (135): `assets/js/hooks/pose_burpee_hsmm_session_fixture_test.mjs`. Their features are also rebuilt from the recorded keypoints, must match the recorded ones (within the stored rounding) and still count exactly, and with one frame in 30 made unusable they still count exactly. Each fixture is every usable pose sample the camera recorded, gzipped.
11. A trace the tracker records replays through the counter to exactly the reps it emitted, dropouts included: `assets/js/hooks/pose_tracker_impl_test.mjs`.
12. The bar's play: it arms, starts after five seconds or on a second tap, and every way out stops it: `assets/js/hooks/nav_bar_test.mjs`; starting from Progress and picking another workout after training: `test/burpee_trainer_web/live/home_live_test.exs`

## Commands

Use bounded schedulers and the test environment for Elixir checks:

```bash
ERL_FLAGS='+S 4:4' MIX_ENV=test mix test
ERL_FLAGS='+S 4:4' MIX_ENV=test mix test test/burpee_trainer_web/flows
npm --prefix assets test
```

The final integrated gate additionally runs `ERL_FLAGS='+S 4:4' MIX_ENV=test mix precommit` and `ERL_FLAGS='+S 4:4' MIX_ENV=test mix assets.build`. Do not treat a docs-lane run as the integrated gate.
