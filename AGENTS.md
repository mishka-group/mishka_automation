# Mishka Automation: agent rules

`mishka_automation` is a Mishka CMS extension: workflows, durable runs, human decisions, AI agents
and an MCP hub, built like `mishka_blog` and `mishka_document`. It is plugin-only, wired through
Mishka Installer, with its own Ash domain and admin pages. No feature code goes into
`mishka_cms_core`.

This file holds what every task needs and the code does not show. What only some tasks need is
behind the pointers below: read the page when its row matches what you are about to do.

## Read first

- The plan: issue #2 and its sub-issues, one per page. The issues win over the design in `develop/`.
- The newest file in `docs/handoffs/`: where the work stands. `docs/INDEX.md` lists every page.
- The skill `mishka-code-design` (`.claude/skills/mishka-code-design/`) before any Elixir (rule 19).
- The platform this runs on, before designing anything: `AGENTS.md`, `FRICTION.md`, `docs/` and
  `.claude/skills/` of `mishka-group/mishka_cms`. Where they and this file disagree, ask.
- When the skill `mishka-code-design` and this file disagree, follow the skill and write the two lines
  in `FRICTION.md`, so one of them is put right.

| Before you | Read |
|---|---|
| write Elixir: a function, a process, an error, a test, a dependency | the one page of `docs/principles/README.md` that fits |
| add a file or a folder, or look for which repo has something | `docs/STRUCTURE.md` |
| add a page, a route, a menu entry, a hook or an event | `docs/agents/extension-wiring.md` |
| build or change an admin page, a table or a form | `docs/agents/admin-pages.md` |
| start any new piece: which shipped code to copy | `docs/agents/working.md`, "Learn from the existing code" |
| declare a struct, an input, settings or an answer | `docs/agents/guarded-struct.md` |
| design data, rules, reactions, history or jobs, or move Ash | `docs/agents/ash.md` |
| touch Jido, ash_jido, Ash AI or Lua, or write what an agent framework would have | `docs/agents/jido.md` |
| write a word a person reads | `docs/agents/words.md` |
| format a number, a date, a list or an order; touch languages, translations or pictures | the skill `mishka-localize-image` |
| add a dependency, a resource, a mix task, a macro or a DSL | `docs/agents/generators.md` |
| write a feature's first test | `docs/agents/testing.md` |
| see a change working in the browser, before you call a visible change done | the skill `verify` |
| work beside other agents, use the CMS host, or are asked for "e2e" or a browser check | `docs/agents/working.md` |
| meet a page that hangs, a run that stalls, a message that never comes, or memory that grows | `docs/agents/insider.md` to record it, `docs/agents/recon.md` to ask one question; `docs/agents/debugging-tools.md` for a page that breaks on a click |
| change something other code or another repo leans on | the skill `blast-radius` |
| write a TODO, a limit or a missing piece anywhere, or end a task | `docs/agents/working.md`, "Known gaps" |
| commit, open an issue or a PR, or write a handoff | `docs/contracts.md` |
| review a change | `REVIEW.md` |
| meet a domain word or a past decision | `GLOSSARY.md`, `docs/adr/` (`docs/agents/domain.md`) |
| file or label an issue | `docs/agents/issue-tracker.md`, `docs/agents/triage-labels.md` |
| fix CI or release the package | the skills `mishka-ci`, `mishka-release` |
| use a library of `mix.lock` | its rules, linked in `docs/agents/usage-rules.md` |
| touch a UI kit | Mishka Chelekom's [usage rules](https://github.com/mishka-group/mishka_chelekom/blob/master/usage-rules.md) |

## Where a change goes

Automation is built across several repos. A fix goes to the repo that owns the behaviour, as a
commit in that repo's one open PR, or on one new branch when none is open:

| The fix is in | Repo |
|---|---|
| workflows, runs, decisions, Automation pages | this repo |
| the canvas: groups, pipes, Tidy up, Layers, Library, Inspector | `mishka_cms_builder` |
| tenants, accounts, events, shared helpers | `mishka_cms_core` |
| events, hooks, plugin registration and order | `mishka_installer` |
| a gervaz form, table or field that cannot do the job | `mishka_gervaz` (a fix there, never a copy here) |
| host wiring, JS bundling, dev config | `mishka_cms` |

When a fix needs another package's new release, that package is released first.

## Tenants

The words are in `GLOSSARY.md` (Site, Master user, Site user, Global record), the same as the host's.

- Every workflow, run, connection, budget and decision card belongs to one **site** and carries
  `site_id`.
- A **master user** (no `site_id`) reaches every site, limited by its permissions; a full dashboard
  admin can do everything.
- A **site user** reads and writes only its own site: passing another site's tenant or naming another
  site reads nothing.
- A **global record** (no `site_id`, such as a step preset; a saved template always belongs to one
  site) is seen by every site next to its own rows and written only by a master user.
- A step, a tool or an MCP call always acts with the acting user's site and permissions, never more.

## Hard rules

The numbers are fixed: code, tests and docs name them.

**Migrations and resource snapshots come only from `mix ash.codegen <name>`.** Nobody writes, edits
or deletes a file in `priv/repo/migrations/` or `priv/resource_snapshots/` by hand, because a
hand-written migration drifts from the snapshot and the next codegen then writes a wrong one. When a
generated one looks wrong, change the resource and generate again; when that cannot fix it, stop and
ask the owner. They run with `mix ash.migrate` or `mix ash.setup`. Here those folders are only the
suite's database, gitignored; `.claude/settings.json` refuses edits to them.

1. **Think before coding**: state your assumptions; when a request can be read more than one way,
   ask instead of guessing; push back with reasons.
2. **Simplicity first**: no unrequested features, abstractions or configurability; if 200 lines could
   be 50, rewrite. Never cut validation, security or error handling to get there.
3. **Reuse before you write, mishka_cms_core first**: it is in every Mishka project and already has
   most helpers an extension needs (permissions and their checks, tenant and site checks, the admin
   site pick, settings, activity, notifications, install and provision, test factories and boot,
   gettext, the admin UI adapter and components). Search it (`../mishka_cms_core` or
   `deps/mishka_cms_core`) before writing any helper; when it lacks a generic one, add it there (on
   the open core PR), not here. Then Ash, AshOban, mishka_installer events, mishka_gervaz,
   guarded_struct, Jido, Ash AI, and `Phoenix.LiveView.JS` before a JS hook.
4. **Ash for everything**: data, rules and work live in Ash resources and actions (validations,
   changes, preparations, policies, calculations, aggregates, AshOban triggers). No Ecto query, no
   context module and no business logic in a LiveView when Ash can say it.
5. **Plugin-based everywhere**: a step type, trigger, connector, AI provider, check, template,
   channel, memory provider, bot or MCP server is a plugin on a Mishka Installer event, and every
   place another package may want to extend fires an event. The core stays small.
6. **mishka_gervaz for every admin table and form**: declare them in the resource's DSL, in the
   shape mishka_cms_core's runtime, mishka_blog and mishka_document declare the same kind: same
   sections, options, master and site handling, names. Read theirs first (`docs/agents/working.md`,
   "Learn from the existing code"). When a list needs a shape the stock template cannot draw, write a
   custom template (`use MishkaGervaz.Table.Behaviours.Template`), as
   `MishkaBlogWeb.Templates.PostCard` does, not a hand-written page. The same for a look: a custom
   adapter, template or field type **inside this repo**, still run by gervaz.
7. **Performance and safety first**: no `rescue`, `try` or `catch` on a path many users hit unless
   nothing else works; count the queries a change adds.
8. **Local-only stays local**: an extension linked for development, and its config lines, are never
   committed.
9. **Newest versions**: every dependency at its newest release. The AI line is **Jido 3** (owner,
   2026-11-30, ADR 0002): `jido` from `agentjido/jido` main at a pinned commit, `ash_jido` from its
   `release/v3` branch, `ash_ai` and `req_llm` from Hex. A pinned commit moves forward only in its
   own commit, after the newer one compiles and the suite passes.
10. **Private stays private**: Mishka Automation is public. A sibling extension in
    `__extensions/` that is not public on GitHub (check with `gh repo view`) is private: take its
    patterns, never its names, code, text, data or details, into this repo, its issues or commits.
11. **No secrets** in files, issues, commits or chat. API keys live in the site's connections.
    **Nothing of a person is written down when code fails**: never log `Exception.format`,
    `Exception.message` or an `inspect` of a value; the same goes for telemetry.
12. **Generate with Igniter, never by hand or with plain mix**: every project, dependency, resource,
    domain, migration and install step comes from an Igniter task, because the task also does the
    wiring a hand edit forgets. Never `mix new`, `mix phx.new` alone or a hand edit of `mix.exs` for
    these. **Every mix command we ship is an `Igniter.Mix.Task`**; only a check that writes no file may
    be a plain one, and it says why. Which task, and what to read before writing one:
    `docs/agents/generators.md`.
13. **guarded_struct for every shape, in its advanced form**: every struct and map-shaped value, inside
    an Ash resource (`GuardedStruct.AshResource`, `auto_wire true`) or outside it, is a
    guarded_struct; never `defstruct`, a hand-made `new/1` or several small modules for one shape.
    Nest with `sub_field`, `structs: true` and `conditional_field` instead of two or four related
    structs; use `derives:`, `auto:`, `from:`, `on:`, `domain:`, `authorized_fields:`,
    `dynamic_field` and `main_validator` before writing code. One nested shape made through `builder/1`
    takes the place of several small struct modules. Read `docs/agents/guarded-struct.md`
    and the package's usage rules before declaring data.
14. **Read the newest docs first**: before writing Elixir, Phoenix, LiveView, Ash or any extension
    code, read the docs of the version in `mix.lock` (the package's usage rules in
    `deps/<package>/usage-rules.md` and `usage-rules/`, then hexdocs.pm). Never write an API from
    memory.
15. **Spark DSLs are kept current before every commit**: a change to a DSL of ours is committed with
    its formatter entry, cheat sheet and doc links (the commands are in `docs/agents/generators.md`);
    `mix ci` checks them.
16. **Every macro is a Spark DSL, an Ash extension when it can be**: a DSL, a `use` that writes code
    or any `defmacro` that declares something is built with Spark, never as a hand-written macro.
    Plain `defmacro` stays only where Spark has no place (an `ExUnit.CaseTemplate`, a one-line
    guard). How: `docs/agents/generators.md`.
17. **Apache-2.0 and REUSE**: every new source file starts with its SPDX header, as `mix.exs` does; a
    file that cannot carry one is listed in `REUSE.toml`. `reuse lint` passes before a push.
    `CHANGELOG.md` says only `- Initial version` under 0.0.1; from 0.0.2 on, every change a user sees
    gets a line.
18. **Every word a person reads goes through gettext, the CMS's way**: the backend is the core's,
    `MishkaCmsCore.Gettext`; this repo has no backend and no `priv/gettext` of its own. Never a
    literal string in a template, a flash or a notice, and never `inspect/1` or an exception's text
    in a refusal. **An extension brings English alone**: no text in another language in `lib` or `priv`; the
    site translates it. Placeholders, plurals, stored text, permission names and other processes:
    `docs/agents/words.md`.
19. **The code style is the `mishka-code-design` skill, always**: load it (its `SKILL.md` and the
    reference for the area) before writing or changing any Elixir here, even a small fix. This copy
    holds everything of the core's and the other extensions' (2026-12-22); when a newer copy lands in
    any Mishka repo, bring it here in its own commit, with no private repository named.
20. **Jido and Ash AI: read the source and the examples, not memory**: Jido 3 is in beta and changes
    week by week. Before writing anything with Jido, ash_jido or Ash AI, read their source and
    examples in `tmp/refs/` (gitignored; `docs/agents/jido.md` says how to fetch it and what to read)
    and the skills `.claude/skills/jido` and `.claude/skills/elixir`.
21. **The Jido ecosystem first**: before writing a piece that an agent framework would have (chat
    channels, MCP clients, connectors, memory, browser actions, evaluation, telemetry, dashboards,
    durable runs), look for it in <https://jido.run/ecosystem> and the newest repos of
    <https://github.com/agentjido>. Use the package when it runs on Jido 3 and fits the rules here
    (Ash rows, site isolation, Igniter install). When it does not, write down why in
    `docs/agents/jido.md` ("Ecosystem packages") with the date, and look again when it moves. Never
    copy its code by hand; never write our own copy of what a fitting package already does.
22. **Telemetry wherever it helps, the mishka_installer way**: every step a person or an operator
    may want to watch, count or alert on emits a `:telemetry` event: a span for work that takes time
    (a job, a piece, a request, a publish), an event for a moment (a wait opened, a plugin refused, a
    limit reached). Names are `[:mishka_cms, :automation_<area>, …]` (the skill's
    `references/telemetry.md`); metadata names the subject and the cause, never a secret, a body or
    personal data; every event is listed under "Telemetry" in the moduledoc of the module that emits
    it, and a test attaches to it. A new feature without its events is not finished.
23. **The Ash ecosystem first, checked deeply in the newest docs**: before designing data, rules,
    reactions, history or jobs, read the newest Ash docs on hexdocs (Ash, AshPostgres, AshOban,
    AshPaperTrail, AshArchival, AshStateMachine, AshEvents…) and the Ash blog
    (<https://ash-hq.org/blog>), where new features land first. Use what the ecosystem offers before
    writing it, and write down in `docs/agents/ash.md` why when it does not fit (with the date and
    the version). This repo is always multi-tenant (`site_id`, attribute strategy), versioned and
    event-based, so the ecosystem's pieces for those come first. A resource reacting to another resource's action is an Ash **signal**, not an
    `after_action` hook that calls the other domain; "the state at a past time" and "a change that
    takes effect later" are **temporal resources** first. Both are in `docs/agents/ash.md`.
24. **Ash's newest features are re-checked at every Ash bump**: when `mix.lock` moves Ash or an
    Ash extension, read its CHANGELOG and the blog since the last version, and update
    `docs/agents/ash.md` with what we now use or why we do not yet.
25. **Read the library's source before writing a helper for it**: before any helper, wrapper,
    query, worker, check or plugin around a library (Oban, Ash and its extensions, Jido, Phoenix,
    LiveView, Req…), read that library's own code in `deps/<pkg>` (and its companions: Oban Web
    and Oban's plugins for Oban, the Ash extensions and their guides for Ash) for a function,
    plugin or pattern that already does it. When it exists, call it. When it does not, take the
    idea and the shape from how they solved the nearest problem, so ours reads like theirs. The
    commit or the handoff names what you checked (`deps/oban/lib/oban/...`).
26. **One copy of each helper, in the closest folder of its callers**: a function written the same
    way in two modules moves to `_helpers.ex` of the closest folder that holds every caller
    (`lib/mishka_automation/engine/_helpers.ex` → `MishkaAutomation.Engine.Helpers`), and to
    `__helpers/<topic>.ex` once that file grows, as the whole project's have
    (`lib/mishka_automation/__helpers/`). Pure functions with `@doc`, `@spec` and a test; the
    full rules are in the skill's `references/structure.md`.
27. **Every MCP hub key is made in the admin** (owner, 2026-12-13): staff and site users, a store's
    buyers included, get their keys from an admin on the dashboard (New access key with It acts
    as, the person's Agent access tab, the client pages). No site page, kit block or header link
    lets a signed-in visitor make or manage their own; agents still sign in through OAuth and the
    consent page.
28. **Every new Ash action is a hub tool or skipped with a reason** (#205). A resource on
    `"agent:actions"` (`Hooks.AgentActions`) lists the action, or skips it with a reason a reader
    understands; a site read that bypasses its tenant also gets its fence in
    `security_review_test.exs` and `docs/hub-security-review.md`. `coverage_test.exs` fails on an
    undeclared action, `security_review_test.exs` on an unreviewed bypass.
29. **Who may answer a card is asked of `Decisions.Audience` alone** (owner, 2026-12-19): the
    deck, the answer and its give and take back, People's rows and numbers, the card's notices
    and any new reader use the Wait's `waits_for` and `hub_lock` calculations or the Audience
    filters (`answering/2`, `named_role/2`, `reaches/2`, `covers/2`, and `waited_by/2` to find
    many people at once, person first). Never a second copy in Elixir: a change to the rule is
    one change there, made to both forms, and `audience_property_test.exs` checks them against
    the frozen reference in `test/support/audience_reference.ex`. A read of many people asks
    `waited_by/2`, not `waits_for` for each person; the benchmark `people/scale_test.exs` shows what
    it costs.
30. **What a visitor is not shown, no answer tells**: a filter, a sort, a relationship or a count gives
    a hidden value away too.
31. **Event names follow one rule**: `automation:<record>:before_<verb>` asks, a past tense tells. A
    `before_` point that fails refuses the action.
32. **A final action has no Undo.** Its confirm says "This cannot be taken back."
33. **Use what the CMS has**: Activity, `MishkaCmsCore.Notify`, `MishkaCmsCore.Mail`, dashboard
    widgets. A public page is made of kit components on a CMS page.

## The loop

1. Do what was asked. Other useful work you see is listed at the end of your report and left alone.
2. Before acting, read the state as text: the server log, page text, the browser console. Not
   screenshots first.
3. After acting, prove it independently: a test written from the requirement that goes red with the
   fix taken out and green with it back, or a review by someone who is not the author (`/code-review`).
   When a result surprises you, re-check your own steps first; suspect the tool or the browser last.
   Say how far you proved it: unit test, a browser, another repo, or the released package. Name what you
   could not reach and why, never pass over it in silence.
4. Check what another agent reports, in the code or by running it, before you act on it.
5. Every guess or missing tool is a row in `FRICTION.md`. A stage ends with no `open` row there: each
   one closed as a check, a rule, a helper or a decision.

## Testing

- Run the tests of what you changed while you work, then the full gate, `mix ci`, once at the end and
  before the push. A test that passed is not run again, and nothing is benchmarked, unless asked:
  the repeats cost minutes and prove nothing new. For permissions, money, site isolation, migrations
  and bugs that are hard to repeat, check as much as the risk needs.
- A feature comes with the test structure that helps build it (a kit in `lib/`, contract cases,
  stand-ins), not only tests of its output: `docs/agents/testing.md`, read before its first test.
- No sleeps, retries or longer timeouts: wait on messages and telemetry. `async: true` unless the
  test changes something every test sees.
- Run `mix test --slowest 10` once on what changed; a slow test is refactored before the commit.
- A fresh clone has no migrations: `MIX_ENV=test mix ash.codegen setup` first. Each clone runs with its
  own `MIX_TEST_PARTITION`, since two suites on one database break each other.
- Every control has a `data-testid`.
- **"e2e" means the owner's Chrome, not Playwright** (`docs/agents/working.md`).
- **The truth test**: a stage that talks to an outside service is done only after it ran once against
  that service's test side.

## Commits and pull requests

The exact shapes are in `docs/contracts.md`; read it before the first commit.

- Read the open issues before starting, and name them in commits and PRs (`Fixes #N`, `Part of #N`).
  Research goes on the issue as a comment. Every issue and PR carries its labels, its version's
  milestone and what blocks it.
- One open PR per repo; a new task is a commit in it. Commits are
  `type(scope): what the code now does`, staged by path.
- Branches are pushed; `master` changes only through a PR (owner, 2026-12-22), and nobody
  force-pushes. The git hook refuses every push an agent makes until the owner changes it: hand a
  refused command to the owner, never try another spelling. Only the owner merges, releases or
  deploys. What refuses what: `docs/guardrails.md`.
- Once per clone: `git config core.hooksPath .githooks` (format and credo on staged Elixir files).
- Links given to the owner say `http://localhost:<port>`, never `127.0.0.1`.
- **A shared file for agents that changes or is added here goes to [my-ai-project-setup](https://github.com/shahryarjb/my-ai-project-setup) too, as a PR**: a skill,
  a hook, a check, a principle, a guide or a rule that holds in every project. The steps: `docs/contracts.md`, "A shared file changed".
- The commit that leaves a gap adds its `TODO.md` line; the one that fixes it removes the line.

## Task end

Commits, the check results, the guesses (rows in `FRICTION.md`), what is left, and a handoff
`docs/handoffs/YYYY-MM-DD-<task-slug>.md` written with the `writing-for-agents` skill. There is no
root handoff file: the newest file in `docs/handoffs/` is the handoff.

Before the handoff: CI green on the last pushed commit, the branch not behind `master`, and every
clone clean and pushed.
