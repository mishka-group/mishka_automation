# Handoff: current state of Mishka Automation (2026-12-12)

For the next agent. It replaces the dated handoffs of 2026-11-30 to 2026-12-11 (they are in git history: `git log --diff-filter=D --name-only -- docs/handoffs`). The plan is in the issues, the rules in `AGENTS.md`, the gaps in `TODO.md`, the guesses in `FRICTION.md`.

## Where things are

- **Repo:** `mishka-group/mishka_automation` (private), local `master`. `origin/master` has everything to `319d137c` (owner pushed 2026-12-11). Later commits are local only: the owner pushes; never push.
- **Sibling repos** (all merged to their `master` on 2026-12-11: core #183 and #184, gervaz #67, builder #73, blog #85, installer #134): `mishka_cms_core`, `mishka_cms_builder`, `mishka_gervaz`, `mishka_blog`, `mishka_installer`, host `mishka_cms`. Automation uses them through `mishka_dep` path deps until the owner releases (gervaz, core, builder, blog, installer 0.1.19), then bumps Automation off the siblings. Builder CI stays red until the core release.
- **Host:** `:4030` runs it (local wiring, host `mix.lock`/config/`mix.exs` never committed). Master sign-in `/auth?master_user=true`; test accounts are in the scratchpad's local-cms credentials file, not in the repo.
- **Design:** `develop/mishka_automation_design/` (site + kit2). Guides: `docs/artifacts/automation-test-guide/` (64 pictures, 167 checks, private artifact) and `docs/artifacts/workflow-builder-guide/`.
- **Newer handoffs kept** (Trust, People, states, step type page): `2026-12-12-levels-v2.md`, `-trust-ui.md`, `-people-pages.md`, `-states-sandbox-tags.md`, `-step-type-page-tables-try-run.md`, and `2026-12-01-engine-branches.md` (ADR 0005 links it).

## What is real (no AI needed)

Workflows (lanes, board, six states on AshStateMachine, versions, roll back, typed-name delete), runs and the durable engine on AshOban (branches, capped loops, waits, map/join, subflow, retries, held runs, several starts, memory runs #142), decisions (cards, give/take back, expiry, bell and mail), people and roles, autonomy levels as one page (ladder, requests, raise/refuse/undo, history, never allowed, automatic drop after failed runs; #168), templates (gallery, wizard, saved templates, three non-AI ones), library (step types, tools with policy, the step type page #63), settings (connections with who may use them, triggers, limits, plugins, pipeline, roles), overview, control room (map, vitals, log, trace, alerts, export, receipts as log lines), the builder parts (Step Guard, group level, value picker, Lua with autocomplete and Audit, pipe kinds from plugins, compare versions), triggers (CMS event picker with taps, loop guard with origin and depth, webhooks), step types `flow.subflow`, `data.transform`, `cms.send_email`, `cms.tool_call`, script languages as a plugin kind (Lua; Elixir expressions through an allow-listed interpreter), receipts saved per site (#81).

## What is Sample (needs AI, the hub, bots or budgets)

Every block with the Sample chip and a `# TODO:` in `lib/`, listed in `TODO.md`: model providers, models and jobs, cost and spend everywhere, budgets, AI steps and prompts, skills, knowledge, bots and teams, coding agents and machines, checks and evals, chat channels and the chat trigger, the MCP hub (Library hub group, Try it, Connect a tool server, Kept safe), "Describe what you want". Hidden until real: budgets, bots on each level, the row after a failed check.

## Open issues (2026-12-12, after the close-out)

- **Closed this day:** #4, #63, #81, #138, #142 (earlier: #94, #96-#104, #106-#116, #119, #121, #122, #124, #131-#137, #139-#141, #160-#163, #167).
- **Partly done, boxes ticked or commented:** #3, #5, #8-#16, #19-#21, #27-#35, #37, #42, #44, #45, #55-#57, #62, #64, #72-#80, #82, #92, #127, #128, #144, #147-#156, #168. Each comment says what is done and left.
- **Still to do, non-AI:** #146 (answer the caller; #142 is done), #158 (Layers hover, builder repo), #159 (cluster-wide memory caps), #164 (runs of a deleted workflow stay on an open list), #165 (re-check Ash temporal at each bump), #166 (Run and Wait on AshStateMachine), #129/#130 (Python and C++ script steps, later), #143 and #157 (later version, 0.0.2), the "Live everywhere" lines of `TODO.md` (#76), pictures and a few tests named in the boxes of #148-#156.
- **Needs the AI line or the hub:** #1, #18, #22-#25, #36, #38-#41, #43, #46-#54, #58-#61, #65-#71, #83-#87.
- **Why not closed:** #151, #153-#156 have all code and tests but keep a pictures box open; #16 and the stage 1 children keep cost/budget/Evals stand-ins.

## Next

1. The owner tests with the test guide and pastes its report; each Broken line is verified (Haiku/Sonnet), fixed (Opus) and committed on local master.
2. Releases by the owner, then bump Automation off the siblings.
3. Trust page: another lane is finishing its filters and the People menu; check them in Chrome on `:4030` (master on All sites and one site, a site admin, phone width) as `2026-12-12-levels-v2.md` says.
4. Then the **MCP hub** (#36, #66, #67, #83) and the AI parts, starting from the Sample rows in `TODO.md`. Read the Jido and Ash AI sources first (AGENTS.md rule 20).

## Gotchas

- Owner decisions still waiting: Runs page "24 hours" option shows only with `range=24h`; receipts keep no `meta`, save nothing for a site without Automation and are a parallel log source (export and 2-minute bars cover runs only); Countdown minutes round down; whether `:restore` bumps `draft_revision`; Lua's allow-list is the `lua` dep's sandbox (a call through another name is refused at run time, not by Audit); should an extension's trigger type be a workflow's main trigger; should "Send a test" be hidden below the runner role; the Python script step waits for the Elixir one's measurements (#128).
- `FRICTION.md` has the traps: a new route needs `MIX_ENV=test mix compile --force` and `mix compile --force` in the host; `mix ash.codegen --dry-run` needs `< /dev/null`; the local blog and document suites fail against the sibling core (not yet checked against core `master` alone); `mix ci` stops on old `ex_dna` and Credence findings no lane owns.
- Worktrees: `deps` is a symlink, `mix.lock` and `priv/repo/migrations` are never committed; run tests with `MIX_TEST_PARTITION=<name> MIX_ENV=test`; `MIX_ENV=test mix format`.
- Dev DB is disposable; scratch rows from browser tests (E2E memory 1 and 2, "(copy)" drafts) are expected.
- Dev seeds install Automation through `Extensions.install`; a DB seeded before that needs one `Extensions.install(site, :mishka_automation, %{}, master)`. Receipts need core's global `agent.receipts` setting on.
- Every link given to the owner uses `http://localhost:<port>`.
