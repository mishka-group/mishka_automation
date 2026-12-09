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
| 2026-11-30 | Hex refused every call on this machine (`Failed to exchange API key for OAuth token`); Hex commands ran with `HEX_HOME` set to an empty folder | local Hex setup | open (owner: `mix hex.user auth`; until then `HEX_OFFLINE=1`, or an empty `HEX_HOME` for `deps.get`) |
| 2026-11-30 | Chrome cannot reach a server started inside the agent's sandbox, so the design was read in the built-in browser pane | design review | decided (the pane, through mishka_cms's local `.claude/launch.json`) |
| 2026-12-01 | #33 says a group compiles to fan-out + join or map + join and "the engine does not change", but the engine runs one step at a time and #12 (branches) is not built | `Workflow.Draft.compile/1`, `Engine.Advance` | check:branches_test, advance_test ("a group whose steps run together runs each of them…"): the engine runs `fan_out` and `for_each` groups as branches with a counting gate (ADR 0005, 2026-12-01) |
| 2026-12-02 | A decision card has three update forms (Reject, Give, Reminders), and gervaz draws one form per resource, so the Decisions page draws them as page forms on the wait's actions, the way the Workflows page's bulk form is drawn | `Decisions.Index` | decided (the actions validate: `AnswerShape`, `GivenMayAnswer`; their sentences are drawn under the field) |
| 2026-12-02 | The deck is not a gervaz table: gervaz's realtime follows `<prefix>:created|updated|destroyed`, and `Wait` publishes `automation:wait:<site>:changed`, while the chosen card lives in the page's address | `Decisions.Index` | decided (`LivePage.follow/3` and a read per burst; the reads are Ash actions) |
| 2026-12-05 | The host page ran old JS hooks (blank canvas, console "unknown hook found for PbFit"): a bun package was never installed and esbuild stalled without a word | host `assets/`, `priv/static/assets/js/app.js` | skill rule (after pulling JS: `cd assets && bun install --frozen-lockfile`, `mix esbuild mishka_cms`, then the served `app.js` holds the new code) |
| 2026-12-05 | A fresh clone's tests failed for missing migrations: they are gitignored and generated | `priv/repo/migrations` | skill rule (`MIX_ENV=test mix ash.codegen setup` first; the host uses `mix dev_reset`) |
| 2026-12-05 | Two suites on one test database failed with a duplicate table | test database | skill rule (each clone runs with its own `MIX_TEST_PARTITION`) |
| 2026-12-05 | localhost answered 431: sign-in cookies from agents on other ports piled up, since cookies are shared by every localhost port | browser | decided (agents use 127.0.0.1; the owner's links say localhost; `dev.exs` stays as it is) |
| 2026-12-05 | A builder test failed only in some orders: two `start_async` reads were queued and the test awaited one | builder `canvas_and_sheets_test` | check:canvas_and_sheets_test (`render_async` once more; passed `--repeat-until-failure 300`) |
| 2026-12-05 | An agent finished with fixes still uncommitted in its clone | agent clones | skill rule (AGENTS.md "Working in parallel": done means committed and pushed) |
| 2026-12-06 | The builder's ••• menu holds only a kind's `place: :status` chips, and a top bar action has no per-person `shown`, so "Save as a template" (#111) cannot be put in it from Automation alone | `MishkaCmsCore.Builder.Kind` `topbar`, `MishkaCmsBuilderWeb.Live.KindTopbar.more_items/1` | open (core: `place: :more` and `shown: {module, function}` on a top bar action; builder: draw them in the menu and refuse a press `shown` denies) |
| 2026-12-06 | #112 asks for Budget, Language and Rooms of a team in "Its setup asks for", but a workflow has no budget, no step type has a language, and there are no rooms | `MishkaAutomation.SavedTemplate` | decided (the form offers Connection and Who answers cards; its moduledoc says why) |
| 2026-12-09 | A refused builder save, publish or preview showed gervaz's "Validation failed: " lead before the rule's sentence (`MishkaGervaz.Errors.format_flash_message/2`) | builder `Document.write/3`, `Preview`, `Publishing` | check:document_test ("a save refused by the workflow says the rule's sentence"), builder/script_writer_test; the builder uses `extract_error_message/2` |
| 2026-12-09 | A Lua step dropped by a person without the script permission landed on the canvas and every later autosave failed | builder `Document.check/3` | check:builder/script_writer_test (the op is refused before it lands; `ScriptWriter.writer?/2` is the one source) |
| 2026-12-09 | Core's code box ignored a read-only field, so a read-only Lua script still took typing | core `UIAdapters.Admin.textarea/1` | check:core content_editor_test (`data-readonly`, mishka_cms_core#180); the automation adapter's read-only override goes once a core with it is released |
| 2026-12-09 | gervaz's native select cannot draw a disabled option, so Done when hides "A Lua expression" for a person without the script permission instead of showing it disabled | gervaz select | decided (Done when hides the option and its note says why; show it disabled once gervaz can draw a disabled option) |
| 2026-12-09 | Ending a card by hand in the dev database did nothing: `until` is stored in UTC and psql's `now()` is local time | dev DB, `Wait` `:expire` trigger | skill rule (in dev set `until = (now() at time zone 'utc') - interval '1 minute'`, or run the Wait `:expire` action as `card_test.exs` does) |
| 2026-12-09 | A new permission in `Provision.permissions/0` did not exist on the local site until `MishkaCmsCore.Install.Bootstrap.ensure_permissions/1` ran | dev DB permissions | skill rule (after adding a permission, run `ensure_permissions(MishkaAutomation.Provision.permissions())` on the dev DB) |
