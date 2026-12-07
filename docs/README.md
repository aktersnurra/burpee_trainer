# Documentation

| Path | Contents |
|---|---|
| `specs/` | Design specs for the code as it is, named `YYYY-MM-DD-<topic>-design.md`. `specs/2026-10-05-coach-first-architecture-design.md` was the umbrella while the app had its own coach; the app no longer calls an LLM, and Claude coaches through the MCP server (`specs/2026-10-16-mcp-design.md`). |
| `plans/` | Implementation plans still in progress, named `YYYY-MM-DD-<topic>.md`. A plan is deleted once it is complete; version control keeps it. |
| `guides/` | Runbooks and checklists: browser E2E, pose capture smoke test, replaying recorded camera sessions (`pose-corpus.md`). |
| `guides/ios-device-check.md` | What only a phone can check: the keyboard dock, iOS gestures, the launch screen. |
| `guides/mcp-analytics.md` | Comparing deterministic MCP history ranges, units and coverage. |
| `ui.md` | The visual system: palette, typography, spacing, and how screens connect. |
| `testing.md` | Test policy and the core-flow suite. |
| `branding/` | Burpee icon master artwork, exports, and browser/home-screen integration notes. |

Local notes, reviews, evidence and scratch documents belong in the git-ignored `.docs/`
at the repository root, not here. When the code a spec describes is removed, delete the
spec.
