# Handoff: safe defaults, rules about input, one error shape, what a caller finds, stage 4 (#201) (2026-12-14)

Branch `stage4-rules` in the worktree `_wt_stage4`, rebased on master `1a859d8b` (stage 5 and
stage 8 in). Not pushed, not merged. Plan #197, issue #201. Decisions: ADR 0030.

## Done

- **Classes.** A destroy that archives with an `unarchive` is a change with that undo; any other
  is permanent (asks first); `permanent_destroy` is a person's (`MishkaAutomation.Tools`). The
  `Delete` risk class claims every removal with no undo, so workflow steps that remove still
  wait for a person.
- **The hub's defaults.** `Hooks.HubDefaultRules` on `"hub:rules"`: Never, a person's and Ask
  first lists by tool name, supervised with the hub's hooks. The hub page's Rules section lists
  them with "An extension" as source, locked; the plugin page names the event.
- **Rules about input.** `Hub.Rule` `when`, `Rules.with_input/6`, the door's `matched` step and
  the dry run's `"rule"`. An input left out is read as the action's default, so stage 8's
  `Run :start` is `{:ask, when: [sandbox: [false]]}`: a real start asks, a sandbox one runs alone.
- **What a caller finds.** `Hub.Reach` (no query) hides a derived tool whose policies certainly
  refuse the caller; a call by name answers `not_found`.
- **Twin by id.** A master's twin update or removal by `id` that names a site refuses a record of
  another site (one read on that path).
- **Real mode.** A full group over its budget is drawn as searched with no wire names
  (`Full.as_listed/2`), and its not-found hint names `find_tools`.
- **One error table.** `Hub.Error` for every refusal and failure; MCP results are `isError: true`
  with the table as text and `structuredContent`; Ash AI's error lines map to `AshLua.Error`
  codes; the door's guarded_struct input gives its own codes with keys.
- **Counts.** Tools only a person runs are counted as "a person's" (server rows, client tabs,
  Library filter and segment), apart from Never and off.
- **Limits.** `Hub.Limits` puts Ash `one_of`/`string_length` and guarded_struct derives into
  `describe_tool`; sensitive fields are out of the schema, `fields`, reads, answers and the log.
- **Search.** `Tool.words` is split once at build.
- Docs: ADR 0030, ADR 0025 point 6 and ADR 0026 points 4 and "What it costs" point to it;
  GLOSSARY (rule about input, the hub's defaults, certainly refused, error table, a person's);
  TODO.md (six #201/#199 lines removed, two added); FRICTION rows.

## Open

- TODO.md, MCP hub: the action's own codes are read from Ash AI's text; the door's own argument
  checks answer `invalid_input` with no fields. Both under #197.
- `Hub.Reach` knows only a few checks; anything else leaves the tool shown (by design).
- No Chrome check on :4030 in this lane; the full suite was not run (hub dir, hub web pages and the
  touched tests were).

## Gotchas

- Rebasing needs the local `mix.lock` set aside (no stash): copy it out, `git checkout mix.lock`,
  rebase, copy it back. It is never staged.
- After a sibling's resource change, run `MIX_ENV=test MIX_TEST_PARTITION=_stage4 mix ash.codegen
  <name> --dev` and `mix ash.migrate` in the lane (ignored `priv/`).
- A full-list test sets its own budget (`:hub_full_budget`): `dev` is over the default window.
- A test that refutes a word on the whole hub page can break when the Rules list grows: check the
  element's own words.
