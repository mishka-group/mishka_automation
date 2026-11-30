# 2026-11-30: Mishka Automation, the context and where the build stands

For the next agent. It says what exists, where the truth lives, what to build next and what only the
owner can settle. It does not repeat the plan: the issues hold it.

## Where the truth is

1. **The issues of `mishka-group/mishka_automation` (87).** Read them in this order:
   - #2: the plan, its decisions, packages, installer events, page table and build order.
   - #26: the research record behind the plan (closed). It has library verdicts, pins and the
     host's real gaps.
   - #3–#7: Stage 0. #8: Stage 1. #9–#17: the skeleton and the engine. #18–#25: Stages 2–9.
   - #27–#79: one issue for each admin page. **A page's issue wins over every other text about that
     page** (owner, 2026-11-12, #55).
   - #75–#78: the shared rules. #75 navigation and routes, #76 live updates, #77 shared patterns,
     #78 the phone.
   - #44: every row and page is per site. #45: what a plugin developer writes.
2. **The design:** `develop/mishka_automation_design/` holds 39 clickable boards. See its README.
   Serve `site/` with `python3 -m http.server 4388` and open `/#<Board>`. It is the picture of the
   issues, so where the two disagree, the issue wins.
3. **The rules here:** `AGENTS.md` and `docs/INDEX.md`, especially `docs/agents/extension-wiring.md`,
   `testing.md` and `guarded-struct.md`. The host's rules, in `mishka_cms`, stay the main ones.

## Done (branch `design/develop-canvas`, all pushed)

- **Agent files:**
  - `AGENTS.md`: hard rules 1–19, plus a bold rule that migrations and snapshots come only from
    `mix ash.codegen`.
  - `GLOSSARY.md`, `FRICTION.md`, `docs/` (contracts, guardrails, ADR 0001, agent guides) and
    `.claude/` (skills, settings, the hook that blocks dangerous git commands).
- **The project:** an OTP app made with `mix igniter.new --sup` at the repo root.
  - Config, formatter, package and workflows match mishka_blog and mishka_document.
  - Apache-2.0 with REUSE, a `CHANGELOG.md` and a `SECURITY.md`.
- **CI:** `mix ci` runs hex.audit, compile (warnings as errors), format, credo with ex_slop and
  jump_credo_checks, Credence, sobelow, deps.audit, unused deps, dialyzer, ex_dna and the tests. On
  GitHub, the shared `mishka-ci.yml@ci-v1` runs the same, with Postgres and `mix ash.codegen ci`.
- **The `_web` side:**
  - `MishkaAutomationWeb.Routes` mounts `/admin/dashboard/automation` (commit `08829e2`).
  - `MishkaAutomationWeb.SidebarMenu` is a `sidebar:menus` plugin with the gate
    `admin:dashboard:automation:*`.
  - The home page is `Live.Admin.Dashboard.Home.Index`, with an empty frame.
  - `MishkaAutomation` is a domain with no resources, plus `MishkaAutomation.Repo`.
  - `test/support` is a test host copied from mishka_document, booted with
    `MishkaCmsCore.Test.Boot`.

## Checks

- `MIX_ENV=test mix ci`: green. 2 tests in 1.2 s: an admin opens the page, and every route is a
  gated sidebar item.
- `reuse lint`: compliant.
- **Not checked:** the page inside a real `mishka_cms` host (local config lines only, never
  committed); CI on GitHub (it runs on `master`, `main` or a PR, and no PR exists).

## Guessed

- `FRICTION.md` rows dated 2026-11-30:
  - how a private extension's translations ship (open, the owner decides);
  - triage labels (closed);
  - local Hex sign-in and the design server (see below).

## Next, in the plan's order

The plan puts **Stage 0 before #9**, and Stage 0 is not done:

1. **#4, the dependency set:**
   - Add ash_ai 1.5.4, ash_lua 0.2.3, jido, jido_action and jido_ai 2.4.0, jido_signal 2.3.2, and
     req_llm `~> 1.29.0`, with the zoi reason written beside the pin.
   - Use `mix igniter.install`. Prove it compiles alone and inside `mishka_cms`, with the host suite
     green and no host lock entry moved.
   - Keep the Discord adapter out of this set (gun advisory).
2. **#5, host hooks:** each row becomes an issue or a PR in its own repo, or gets a written reason
   why not. The rows: Plug mount, machine sign-in on `:extension_api`, RawBody, the Oban queue
   `automation`, the `vector` extension, and Builder assistant backends.
3. **#6 and #7, the spikes:** the CMS as an MCP server through Ash AI, and the agent loop (Ash AI
   ToolLoop or Jido AI). Also settle ash_jido against the Ash AI `tools` DSL on #3.
4. **Finish #9:**
   - `MishkaAutomation.Plugins.Installer` on `installer:extension:install` with
     `MishkaAutomation.Provision.manifest/0`, which creates the permission names.
   - A `settings:register` plugin.
   - The house-style README and a usage-rules file.
   - Done when: in a local CMS, the page shows for a holder, refuses a user without the permission,
     and the extension can be switched off for one site.
   - Permission names: #9 says `admin:dashboard:automation` and `admin:api:automation`, while
     mishka_document uses `admin:dashboard:document:*` plus one name per area. Follow the core's
     `ExtensionProvision` pattern, and check with the owner.
5. **The rest of Stage 1, in #2's order:**
   - #75 and #77
   - #10 and #11
   - #76
   - #28 and #56
   - #29 and #57, which need #12 and #14
   - #13 and #30
   - #15, #31, #72 and #74
   - #27 and #79
   - #32 and #62
   - #78
   - #17 (Telegram)

   #42 sets the sandbox (#14) as the first priority, so it shapes the step contract first.

## Questions for the owner

Each one is flagged in the issues; this is the short list that blocks building.

- **Service accounts and API keys in core** (open decision 2 on #2). Bots, MCP clients and
  webhooks wait for it.
- **Budgets:** the core holds them (#45) or `mishka_automation_ai` does (#18). Per bot or per team
  (#22). Whether reaching the limit stops a run (#27, #28) or holds it (#37, #38).
- **One vocabulary** for risk classes, step kinds and card kinds (#30, #33, #35, #37 differ). One
  source for model choice: jobs (#31), judge rules (#41) or each part (#43).
- **Roles:** 4 (#32) or 5 (#31), and who may answer cards or raise a level.
- **Menu:** mishka_cms_core#139 and #140 for the nested menu, live counts and the bottom bar. Until
  then, #75's fallback applies.
- **The bot inside a workflow:** a handoff step or the mailbox only, and whose memory, budget and
  level apply (#22). This must be settled before Stage 6.
- **Translations** of a private extension (`FRICTION.md`).

## Suggested skills

- `mishka-code-design` before any Elixir, with its references (`ash.md`, `plugins-and-ui.md`,
  `testing.md`).
- `tdd` for each step, and `domain-modeling` when a term or an ADR settles (#2's decisions are
  candidates).
- `to-spec` and `to-tickets` if a stage needs splitting.
- `code-review` before a PR, and `pr` for its body.
- `writing-for-agents` for the next handoff.
