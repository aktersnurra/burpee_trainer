# BurpeeTrainer

A personal burpee training application for designing structured workouts, running timer- or camera-tracked sessions, and reviewing progression over time.

Built with Phoenix LiveView, SQLite, Tailwind CSS, and lightweight browser hooks. The deployed application is available at [burpee.gustafrydholm.xyz](https://burpee.gustafrydholm.xyz).

## Features

- **Durable workout library** — `workout_plans` is canonical. Claude creates and edits workouts through the MCP server; each is saved as an immutable, reusable workout. A tap on a workout in the library, opened from the bar, makes it today's (a video starts). Published workouts can be archived without changing completed sessions.
- **Coaching through your own agent** — the app calls no LLM and decides nothing. Claude reads sessions, the week, progress and its own memory of you through the MCP server (`docs/guides/mcp-setup.md`), queues dated workouts with a one-line reason, and leaves a note and a look back.
- **The queue** — Home shows the next queued workout with who queued it and why. Play, in the bar at the foot of every screen, counts five seconds down and starts it (a second tap starts now, a tap outside the bar stops it); a tap on the total opens the sets. The bar also opens the library, to pick another by hand, and Claude, with the workout already named. After today's session Home says "Done for today" and names what is next. A workout you miss moves to the next day and pushes the rest of the week along; what no longer fits before Sunday is dropped. With nothing planned Home asks you to plan the week, by hand or with Claude. `/w/today` and `/w/<queue id>` open the runner directly, for links the agent sends.
- **The week** — the app tracks the 80-minute week (pro-rated on sign-up) for the week on Home and for the agent to read. It never picks a workout: the next session's type and length, catch-up, the rep ceiling and progression are rules in the coach's prompt, not code. When more minutes are left than the days left can hold, Home asks whether to replan or finish the week short.
- **Immutable execution** — Start creates the exact `started` session ID and stores a plan Work/Rest or video snapshot. Resume reads that snapshot; completion updates the same row exactly once and remains offline-capable during the runner.
- **Stable History** — completed views use session snapshots, so later plan archival or video changes cannot rewrite the workout that was performed.
- **Live session runner** — terminal-active timing, audio cues, wake lock, pause/resume, breathing, count-in, and optional BlazePose rep tracking with timer fallback.
- **OIDC authentication** — Pocket ID sign-in with all application data scoped to the local user; identity linking preserves an existing account's history.

## Stack

- Elixir `~> 1.19` and Phoenix 1.8 with LiveView
- Ecto with SQLite via `ecto_sqlite3`
- Tailwind CSS v4
- Vanilla JavaScript modules and LiveView hooks
- OIDC via `oidcc` for Pocket ID authentication

## Local development

### Initial setup

From the repository root:

```bash
mix setup
```

`mix setup` installs Elixir and asset dependencies, creates and migrates the development database, prepares browser assets, and builds the application assets.

Start Phoenix at [http://localhost:4000](http://localhost:4000):

```bash
mix phx.server
```

For an interactive Elixir shell:

```bash
iex -S mix phx.server
```

### Database migrations

Apply migrations after pulling changes that add or modify database tables:

```bash
mix ecto.migrate
```

If Phoenix reports pending migrations, stop the server, run the command above, and restart it.

### Sign in

Configure the OIDC provider and sign in through Pocket ID. OIDC resolves a known subject first, adopts an unlinked matching username, or creates a new local user on first sign-in. Conflicting identity links are refused so existing history is not assigned to another account. Local fixture provisioning uses `Accounts.create_user/1`.

### Assets

Install or refresh frontend dependencies and generated pose assets:

```bash
mix assets.setup
```

Build development assets:

```bash
mix assets.build
```

Run the JavaScript tests:

```bash
cd assets
npm test
```

### Tests and project checks

Run the Elixir test suite:

```bash
mix test
```

Run the full project gates before finishing a change:

```bash
(cd assets && npm test)
mix assets.build
MIX_ENV=test mix precommit
MIX_ENV=test mix ci
```

`mix precommit` compiles with warnings treated as errors, checks for unused dependencies, formats, and runs ExUnit. `mix ci` then checks formatting and tests, strict Credo, and Dialyzer. The test policy and the authenticated browser procedure are in `docs/testing.md` and `docs/guides/workout-session-e2e.md`.

## Production configuration

Production releases read their runtime configuration from environment variables.

| Variable | Required | Purpose |
| --- | --- | --- |
| `DATABASE_PATH` | Yes | Persistent SQLite database path outside the replaceable release directory. |
| `SECRET_KEY_BASE` | Yes | Cookie and application secret. Generate with `mix phx.gen.secret`. |
| `PHX_HOST` | Yes in practice | Public hostname used in generated URLs. |
| `PHX_SERVER` | Yes for a release | Set to `true` so the Phoenix endpoint starts. |
| `PORT` | No | HTTP port; defaults to `4000`. |
| `POOL_SIZE` | No | SQLite connection pool size; defaults to `5`. |
| `DNS_CLUSTER_QUERY` | No | Optional DNS-based cluster discovery query. |
| `OIDC_ISSUER` | Yes in production | Pocket ID issuer URL. |
| `OIDC_CLIENT_ID` | Yes in production | OIDC client identifier. |
| `OIDC_CLIENT_SECRET` | Yes in production | OIDC client secret; keep it outside the repository. |
| `OIDC_REDIRECT_URI` | No | Callback URI; defaults to `https://PHX_HOST/auth/oidc/callback`. |

The SQLite database and uploaded/runtime data must live in persistent paths managed by the target machine, not under the release directory that deployment replaces.

## Deployment

Deployment follows `master`. A push to `master` runs CI (`.github/workflows/ci.yml`: `mix ci` and the JavaScript tests); when it passes, CI moves the `deploy` branch to that commit. On the NUC, `serai update` runs every minute and deploys `deploy`, but only a commit signed with the owner's key. Merge pull requests locally and push the signed result: GitHub's merge and squash buttons sign with GitHub's own key, and the NUC refuses those commits (a signed commit on top deploys both). `serai up burpee --revision <sha>` on the NUC deploys a commit by hand.

Provisioning, service management, TLS, logs, and rollback belong to the private infrastructure repository (nuc-setup, `docs/OPERATIONS.md`), the authoritative deployment documentation.

## Project layout

```text
lib/burpee_trainer/             Domain contexts, planning, compilation, persistence
lib/burpee_trainer_web/         Phoenix endpoint, controllers, components, and LiveViews
assets/css/                     Tailwind entry point and application styles
assets/js/                      LiveView client and browser hooks
priv/repo/migrations/           Ecto migrations
config/                         Compile-time and runtime environment configuration
scripts/                        Repository-owned asset and development helpers
test/                           ExUnit, LiveView, and domain tests
docs/                           Specs, plans in progress, guides, UI and testing rules
```

Deployment infrastructure is deliberately not part of this tree; see Deployment above.
