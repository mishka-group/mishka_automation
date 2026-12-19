# Handoff: the MCP hub close-out, #205 (2026-12-19)

The last stage of the hub plan #197. Most of #205 was already on master (the action coverage
test, `security_review_test.exs`, `docs/hub-security-review.md`). This task added what was left,
committed on local `master`, not pushed.

## Done

- **Sections.** `test/mishka_automation/hub/coverage_test.exs` also checks that every CMS section
  the hub promises has its tools in the catalogue (workflows, runs, cards, connections, the hub,
  settings, pages, media, layouts, sites, redirects, translations, people, notifications, the
  builder). Blog, Document, Migration and File seller are not dependencies here; each names the
  `agent/actions_test.exs` in its own repo that holds it. Counted: 1,298 actions, 746 reached,
  552 skipped, 0 undeclared.
- **The review.** `docs/hub-security-review.md` has a new part, "The wider surface": keys, rules,
  open MCPs, OAuth, outside servers, the body parser, Lua and the call log, each with its code and
  test. No new finding; the open ones stay on TODO.md (#186 `readOnlyHint`, #188 one node's
  counts, #223 host body parser).
- **Docs.** `docs/mcp-hub.md`, a short page (what the hub is, an MCP and a key, connecting a
  client, what limits an agent), in `docs/INDEX.md`.
- **Gaps with issues.** The hub's "Issue: to file" lines now name mishka_gervaz#77 (four points),
  mishka_cms_core#227, #223 and #224; #193 stage 6 has its own TODO.md line.

## Open on #205

- Part 3, the Chrome pass, done by a separate agent; its findings come through the coordinator.
- Part 4's owner test guide links per stage of the plan, and the owner test queue entry.
- A real agent client on `http://localhost:4030` (TODO.md, MCP hub; the guide
  `docs/artifacts/mcp-hub-real-agent-test/`).

## Gotchas

- The main checkout cannot run `mix test` as it is: see the 2026-12-19 rows in `FRICTION.md`.
  The tests ran in a scratch copy (`../_hubco_run`, removed) with `MIX_TEST_PARTITION=_hubco`.
