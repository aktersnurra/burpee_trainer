# BurpeeTrainer — CLAUDE.md

## Tech stack

- Elixir / Phoenix 1.8, LiveView 1.1, Ecto + SQLite (`ecto_sqlite3`)
- Tailwind CSS and esbuild
- Server-rendered LiveView with browser hooks; no React or Node server

## Module map

| Module | Responsibility |
|---|---|
| `BurpeeTrainer.Accounts` / `BurpeeTrainer.Accounts.{User, Scope}` | Local OIDC-scoped user records, identity resolution, and the `%Scope{}` every user-facing context function takes; how the account last started a workout (camera, warm-up), which the workout card starts from; the week the owner chose to finish short of its target; the assistants that have connected as coaches, the default first |
| `BurpeeTrainer.Coach.Provider` | The assistants that can coach (Claude, ChatGPT): how an MCP client's name maps to one, its name, its site and the link that opens it on a new chat with a prompt typed (pure) |
| `BurpeeTrainer.Coach.{Icon, Icons}` / `BurpeeTrainerWeb.CoachIconController` | A coach's own icon: which of the icons an MCP client sends or its site links to can be used (`Icon`, pure), fetched once when the assistant first connects and stored (`Icons`), and served to Home at `/coach-icons/<provider>` (a plain mark until one is stored). Claude's ships with the app |
| `BurpeeTrainer.Auth.Oidc` | OIDC provider integration |
| `BurpeeTrainer.Home` / `BurpeeTrainer.Home.{Facts, Next, State}` | Loads Home facts once and derives exactly one Home state (pure, property-tested): a session in progress, a day already trained (unless another workout was picked by hand for it), this week's next planned queue item, a week with nothing planned (Home asks to plan it, by hand or with Claude), a later week's item, or the library. `State.shortfall/1` says when more minutes are left than the days left hold, and Home then asks whether to replan with Claude or go on and finish short |
| `BurpeeTrainer.Queue` / `BurpeeTrainer.Queue.{Draft, Item, Error, Shift}` | The owner's queue of dated workouts: an agent or the owner schedules a checked `Draft` (a coach's carries its reason and its own review of the workout); an `Item` stays planned until its session is saved (done); starting it again resumes the session it holds, a later pick by hand replaces it (undone), or the agent skips it; nothing is deleted. A workout not done on its day moves to the next and pushes the rest of the week, a workout a day; what is pushed past Sunday is skipped (`Shift`, pure, property-tested; applied by `Home.move_missed/2` whenever Home or an MCP tool reads the queue). A pick by hand goes ahead of the coach's for the day and replaces an earlier pick (`docs/specs/2026-12-07-queue-design.md`) |
| `BurpeeTrainer.History` | Completed-session History queries and results |
| `BurpeeTrainer.Coach.{RestFitter, WorkoutLayout, WorkoutRequest}` | The authoring form Claude writes a workout in, its checked request, and the pure rest fitter that computes exact rests |
| `BurpeeTrainer.Coach.{AgentPrompt, Tool, Tools.*}` | The owner's training rules as text (the week, catch-up, the rep ceiling, progression), the glossary and bounded context Claude coaches by, the tool contract, and the memory and goal tools the MCP tools wrap. The app computes none of the rules |
| `BurpeeTrainer.Coach.Endurance` | How a session longer than 20 minutes scales reps, fatigue counted: forty minutes holds 1.5 times a 20-minute session's reps (pure, property-tested); levels in the library and the Progress series read it |
| `BurpeeTrainer.Coach.{Voice, Rationale}` | The athlete-facing voice Claude's prompt starts with, and the check a rationale or note passes before it reaches Home |
| `BurpeeTrainer.Coach.{Memory, Memory.Ops}` | Claude's memory of the owner: two bounded parts (`user`, `memory`), written by the memory tool (`Coach.Tools.Memory`) in all-or-nothing batches checked by `Memory.Ops`, read as a snapshot in the coach context (`docs/specs/2026-10-30-coach-memory-design.md`) |
| `BurpeeTrainer.Coach.Summary` | The look back and note Claude writes (`set_coach_note`); Progress shows the look back, or the note when there is none |
| `BurpeeTrainer.Mcp` / `BurpeeTrainer.Mcp.{Token, Sessions, Workouts, CoachPrompt, WorkoutFormat, AnalyticsGuide, FatigueGuide, FeedbackFatigue}` | The MCP server Claude coaches through: JSON-RPC dispatch, Pocket ID token checks, the history, workout, prompt and format shapes Claude reads and writes, the guides it reads them by, and camera fatigue grouped by feedback |
| `BurpeeTrainer.Mcp.{WorkoutCard, WorkoutCardView}` / `priv/mcp/workout_card.html` | The workout card Claude shows in the chat (MCP Apps): its payload for a queue item (`build/1` pure, property-tested), and the one self-contained page the host draws; `show_workout` shows it and the card re-reads its item through `get_workout_card` (`docs/specs/2026-12-08-workout-card-design.md`). `Mcp.{WeekCard, WeekCardView}` / `priv/mcp/week_card.html` are the same for the week: `show_week` shows minutes against the target, each day's session done or queued, and the next workout with play. Each card page also offers Claude one tool of its own (`update_card`, `refresh_week_card`) to redraw it in place |
| `BurpeeTrainer.Mcp.Tools.*` | The MCP tools, each a `Coach.Tool`; see `docs/specs/2026-10-16-mcp-design.md` and `docs/guides/mcp-setup.md` |
| `BurpeeTrainerWeb.{McpAuth, McpController, McpMetadataController}` | Bearer sign-in for `/mcp`, the endpoint, and its protected-resource metadata |
| `BurpeeTrainer.Coach.{Catalog, Policy, AuthoritativeSession}` / `BurpeeTrainer.WeekWindow` | The week's facts (minutes done and left, whether today is trained, its sessions) that Home's week, Progress and the MCP tools read, and the library's order and filters; none picks a workout |
| `BurpeeTrainer.Coach.Policy.Week` | A training week as data: its target (the sign-up week is pro-rated); every weekly target reads it |
| `BurpeeTrainer.Insights.Metrics` | Computed progress metrics (pure, property-tested) |
| `BurpeeTrainer.Workouts.{Fatigue, SetBreakdown}` | How a camera session went inside it: fatigue against the beat, and each set's window, slack, fade and comparison with the last time (pure, property-tested) |
| `BurpeeTrainer.Workouts.Shape` | A workout's sets as lines: equal neighbours joined, how often a rep starts, the rest after (pure, property-tested); Home, the library and the workout card in Claude read it |
| `BurpeeTrainer.PlanCompiler` and `BurpeeTrainer.PlanCompiler.*` | Validation and compilation of workout definitions into programs |
| `BurpeeTrainer.Workouts` and `BurpeeTrainer.Workouts.*` | Workout library, immutable session snapshots, starting and completing sessions (a save marks its queue item done), and pose capture persistence |
| `BurpeeTrainer.Videos` / `BurpeeTrainer.Workouts.WorkoutVideo` | Video workout lookup and session sources |
| `BurpeeTrainer.Goals`, `BurpeeTrainer.Levels`, `BurpeeTrainer.Milestones`, `BurpeeTrainer.Scoring`, `BurpeeTrainer.Stats.Series` | Progress and scoring domain queries |
| `BurpeeTrainer.UserTime` | User-local date and time calculations |
| `BurpeeTrainerWeb.HomeLive` | One LiveView for `/` and `/progress` (live actions `:home`, `:history`); it calls no LLM and picks no workout. It renders the screen, then the library and the bar, which stay put between screens. Home shows the next queue item with why and the coach's name; its total opens the sets. Progress shows the level and streak, Claude's look back (its note when there is none), goals Claude proposed (`HomeCoach`), a gauge a type, the chart (each type can be hidden) and the days trained. Both update when Claude writes through MCP |
| `BurpeeTrainerWeb.{HomeScreen, HistoryScreen}` | Screen modules rendered by `HomeLive` |
| `BurpeeTrainerWeb.NavBar` / `assets/js/hooks/nav_bar.mjs` | The bar at the foot of Home and Progress: home, workouts, play, progress, coach. Play arms, counts five seconds and starts or resumes; with nothing to start it opens the library (`docs/specs/2026-12-23-bar-and-words-design.md`). `assets/js/session_curtain.mjs` is the ink's way from the bar to the runner and back |
| `BurpeeTrainerWeb.{HomeChooser, HomeWorkspace}` | The library sheet, over Home and Progress (a tap on a workout queues it for today by hand and shows it on Home, a video starts; from an unplanned week it plans the days left, a tap a day), and the next item Home shows |
| `BurpeeTrainerWeb.SessionLive` / `BurpeeTrainerWeb.VideoLive.Show` | Plan and video session runners; both end on `SessionComponents.completion_review` (a video drives it through `events`), and a video counts reps with the camera when the device's toggle is on. A running plan keeps its place on the phone (`assets/js/hooks/session_progress.mjs`) and is picked up there when its page was closed |
| `BurpeeTrainerWeb.VideoFinish` / `assets/js/hooks/video_finish.mjs` | A video's finish screen as the device keeps it, sent at every join, so a dropped connection or a closed page opens it again |
| `BurpeeTrainerWeb.HomeDayBoundary` | Local-day boundary scheduling |
| `BurpeeTrainerWeb.HomeArrival` | Home arriving from a save (`/?saved=<id>`): the day whose ✓ pops in, and the week whose flame pops on Progress when the save met the target; only the owner's own session from this week |
| `BurpeeTrainerWeb.Components.*` | Shared layout, Home, History, Coach, workout, and session components |
| `BurpeeTrainerWeb.Router` / `BurpeeTrainerWeb.QueueLinkController` | OIDC, authenticated Home/Progress/session/video, MCP, pose upload, and video stream routes; `/w/today` and `/w/<queue id>` open the runner on a queued workout (`?camera=1&warmup=0` starts it that way; the runner then waits for a tap on play) |

`formal/` holds TLA+ models checked with TLC (`mise run tlc` there); `formal/pose_trace_upload/` models the phone-to-server pose trace upload, `formal/session_save/` the completion screen's Save over a connection that drops, `formal/queue/` the queue with the coach and two of the owner's screens writing. A model covers the design, not the code: the JS and controller tests tie the code to it.

## Data and authentication boundaries

- A completed session keeps an immutable program or video snapshot; later edits or archival do not rewrite History.
- The app calls no LLM and decides nothing: Claude coaches through the MCP server and queues dated workouts, each with a reason; the owner swaps one from the library or asks Claude to change it. A workout Claude writes is checked and compiled before it is stored.
- Auth is OIDC-only. `Accounts.resolve_oidc_identity/2` resolves a subject first, adopts an unlinked matching username, and rejects a username bound to another subject. Setup is in `README.md` (Sign in).
- SQLite has no array column type; persisted collections use JSON text where the schema requires it.

## UI rules

See `docs/ui.md` for the visual system. Use the application palette and existing Phoenix components; do not add inline scripts to HEEx templates.

## Testing policy

Keep a test only when it would fail on a real user-visible regression, data-integrity or ownership violation, or pure-core invariant. Delete styling-, copy-, CSS-, or markup-only assertions, private/internal call-shape checks, mocked forwarding behavior, removed-code coverage, and full-flow duplicates without a distinct failure mode. Keep accessibility contracts even when they use markup or styling assertions: roles, ARIA labels and screen-reader behavior, keyboard operation, reduced-motion behavior, and 44px target-size coverage are user-visible regression protection.

Property tests cover the pure cores (listed in `docs/testing.md`). The core-flow suite is documented in `docs/testing.md`.

## Documentation

Committed documentation lives in `docs/` (index: `docs/README.md`):

- `docs/specs/` — dated design specs, `YYYY-MM-DD-<topic>-design.md`. New specs go here.
- `docs/plans/` — implementation plans in progress, `YYYY-MM-DD-<topic>.md`. Delete a plan
  once it is complete; version control keeps it.
- `docs/guides/` — runbooks and checklists.
- `docs/ui.md` (visual system) and `docs/testing.md` (test policy and core flows).

Local notes, reviews, evidence and scratch documents go in the git-ignored `.docs/`. Delete
a spec when the code it describes is removed.

## Precommit

Run before marking work done:

```bash
ERL_FLAGS='+S 4:4' MIX_ENV=test mix precommit
```
