# Friction log

A row for every guess, or every missing tool to see the real result. **Rows are never deleted**:
closing a row fills the last column with what catches it now, one of:

- `check:<name>`: a step in `mix ci`, a CI job, or a test
- `skill rule`: written in `AGENTS.md` or a skill
- `helper:<name>`: a test helper (its doc says what it does not prove)
- `decided`: a design choice, written where the code is
- `open`: nothing yet. An `open` row seen twice must become a `check`.

| Date | What was missing or guessed | Where | How it is caught now |
|---|---|---|---|
| 2026-11-30 | The five triage labels of `docs/agents/triage-labels.md` do not exist on the tracker yet (only `wontfix`) | GitHub labels | decided (labels created on the tracker, 2026-11-30; names in `docs/agents/triage-labels.md`) |
| 2026-11-30 | Where the translations of a private extension's words live: `mix mishka_cms_core.gettext.extensions` would write them into the core's public `.pot` files, and `mishka_file_seller` has none there | gettext | open (owner decides) |
| 2026-11-30 | Hex refused every call on this machine (`Failed to exchange API key for OAuth token`); Hex commands ran with `HEX_HOME` set to an empty folder | local Hex setup | open (owner: `mix hex.user auth`) |
| 2026-11-30 | Chrome cannot reach a server started inside the agent's sandbox, so the design was read in the built-in browser pane | design review | decided (the pane, through mishka_cms's local `.claude/launch.json`) |
| 2026-12-01 | #33 says a group compiles to fan-out + join or map + join and "the engine does not change", but the engine runs one step at a time and #12 (branches) is not built | `Workflow.Draft.compile/1`, `Engine.Advance` | check:branches_test, advance_test ("a group whose steps run together runs each of them…"): the engine runs `fan_out` and `for_each` groups as branches with a counting gate (ADR 0005, 2026-12-01) |
| 2026-12-02 | A decision card has three update forms (Reject, Give, Reminders), and gervaz draws one form per resource, so the Decisions page draws them as page forms on the wait's actions, the way the Workflows page's bulk form is drawn | `Decisions.Index` | decided (the actions validate: `AnswerShape`, `GivenMayAnswer`; their sentences are drawn under the field) |
| 2026-12-02 | The deck is not a gervaz table: gervaz's realtime follows `<prefix>:created|updated|destroyed`, and `Wait` publishes `automation:wait:<site>:changed`, while the chosen card lives in the page's address | `Decisions.Index` | decided (`LivePage.follow/3` and a read per burst; the reads are Ash actions) |
