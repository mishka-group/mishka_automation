# Mishka Automation: agent rules

`mishka_automation` is a Mishka CMS extension: workflows, durable runs, human decisions, AI agents
and an MCP hub, built like `mishka_blog` and `mishka_document`. It is plugin-only, wired through
Mishka Installer, with its own Ash domain and admin pages. No feature code goes into
`mishka_cms_core`. The plan is in GitHub issues, the design in `develop/`, the code in `lib/`.

## Read first

- The plan: issue #2 and its sub-issues. Each page has its own issue; the issues win over the design.
- `.claude/skills/mishka-code-design/`: how Mishka code is written. Follow it for every change.
- `docs/agents/extension-wiring.md`: how this extension joins the CMS (`_web`, routes, the sidebar,
  the install plugin, admin pages). Read it before adding a page, a route, a menu entry or a plugin.
- `.claude/skills/mishka-ci/` and `.claude/skills/mishka-release/` once the package has CI and releases.
- `docs/INDEX.md`: the handbook (contracts, guardrails), `GLOSSARY.md`, `docs/adr/`, and the newest
  file in `docs/handoffs/`.
- The host's own rules: `AGENTS.md`, `FRICTION.md` and `docs/` of `mishka-group/mishka_cms`. Where
  they and this file disagree, ask.
- Mishka CMS is the platform this runs on: always read its files and agent structure before
  designing anything (`mishka-group/mishka_cms`: `AGENTS.md`, `FRICTION.md`, `docs/`,
  `.claude/skills/`). Its local checkout links this repo in `__extensions/`.
- UI kit components come from Mishka Chelekom: read its usage rules
  (https://github.com/mishka-group/mishka_chelekom/blob/master/usage-rules.md) before touching a kit.

## Layout

| Path | Holds |
|---|---|
| `develop/mishka_automation_design/` | the clickable design: `site/` (open it), `kit2/` (its sources and tests) |
| `docs/` | the handbook: contracts, guardrails, ADRs, agent docs, handoffs, and `artifacts/` (illustrated guides, one folder per slug) |
| `.githooks/` | the commit hook |
| `.claude/skills/` | Mishka skills (code design, CI, release) and Matt Pocock's engineering skills (MIT) |
| `.claude/hooks/` | the hook that blocks dangerous git commands |

## Where a change goes

Automation is built across several repos. Put each fix in the repo that owns the behaviour, as a
commit in that repo's one open PR:

| The fix is in | Repo |
|---|---|
| workflows, runs, decisions, Automation pages | this repo |
| the canvas: groups, pipes, Tidy up, Layers, Library, Inspector | `mishka_cms_builder` |
| tenants, accounts, events, shared helpers | `mishka_cms_core` |
| events, hooks, plugin registration and order | `mishka_installer` |
| a gervaz form, table or field that cannot do the job | `mishka_gervaz` (a fix there, never a copy here) |
| host wiring, JS bundling, dev config | `mishka_cms` |

The sibling PRs of the first version (core, builder, gervaz, blog, installer) were merged on
2026-12-11; a new fix goes on the repo's open PR, or on one new local branch when none is open. When a fix
needs another package's new release, that package is released first.

## Run it

- The gate: `mix ci` (hex.audit, compile with warnings as errors, format, credo, Credence, sobelow,
  deps.audit, unused deps, dialyzer, ex_dna, tests). Every step passes before a push.
- The design: `cd develop/mishka_automation_design/site && python3 -m http.server 4388`.
- The design's tests: `cd develop/mishka_automation_design/kit2 && node test.mjs smoke --app ../site/index.html`.
- Once per clone: `git config core.hooksPath .githooks` (format and credo on staged Elixir files).
- Local development runs inside the Mishka CMS host, with this repo linked in its `__extensions/`.
  Local config and local `mix.exs` lines of the host are never committed.
- Every link given to the owner, whether in a message, a handoff, an issue or an artifact, uses
  `http://localhost:<port>` (for example `http://localhost:4030/auth?master_user=true`), never
  `127.0.0.1`. An agent may still use `127.0.0.1` inside its own browser to keep sign-ins apart.

## Working in parallel

The owner's checkouts, port 4040 and the `mishka_cms_dev` database are the owner's test bench:
agents read them only. Each agent works in its own clone or worktree (`<repo>_eN`), with its own
port, its own database (`DB_NAME`), its own `MIX_TEST_PARTITION`, and its own browser tab, opened
at `http://127.0.0.1:<port>`. Links given to the owner say `http://localhost:<port>`.

A task is done when every clone it used is committed and pushed to the PR branch (`git status`
clean, not ahead of origin), then the clone is removed.

**A browser check on the shared host (:4030).** The host compiles the main checkout
(`mishka_cms/__extensions/mishka_automation` points at `../mishka_automation`), so a pushed piece
shows only after `git -C ../mishka_automation pull --ff-only` and a server restart. A 500 with
`PendingCodegen` after the restart means a resource changed (yours or another lane's): run
`mix ash.codegen <what_changed>` and `mix ash.migrate` in `mishka_cms` (its migrations are
gitignored), then reload.

**One branch per repo before a merge.** Before a PR is merged, check every repo the work touched:
every worktree, temporary branch and agent clone. Each commit is in the PR branch, or belongs to a PR
already merged; local config lines of a clone are the only thing left out. Nothing of the task lives
on a side branch when its PR merges.

## Dependencies' usage rules

Before using a library, read its usage rules: they are linked at the end of this file, one link for
every dependency that ships them. After a dependency is added, removed or renamed, run
`mix usage_rules.sync --yes` and commit what it writes between its markers; never edit those lines by
hand. Automation's own rules for the extensions that use it are `usage-rules.md`: a change to
`MishkaAutomation.API` changes them too, and `api_test.exs` compiles the code they show.

## Tenants

The words are in `GLOSSARY.md` (Site, Master user, Site user, Global record), the same as the host's.

- Every workflow, run, connection, budget and decision card belongs to one **site** and carries
  `site_id`.
- A **master user** (no `site_id`) reaches every site, limited by its permissions; a full dashboard
  admin can do everything.
- A **site user** reads and writes only its own site: passing another site's tenant or naming another
  site reads nothing.
- A **global record** (no `site_id`, such as a step preset; a saved template always belongs to one site) is seen by every site next
  to its own rows and written only by a master user.
- A step, a tool or an MCP call always acts with the acting user's site and permissions, never more.

## Learn from the existing code

Before writing a new piece, find the same shape already built and follow it:

| For | Read |
|---|---|
| tenant rules, runtime state, boot, orchestration, provisioning | `mishka_cms_core/lib/mishka_cms_core/runtime/` (`handlers/`, `extension_provision.ex`, `extension_kit.ex`, `_tenant_required_errors.ex`) |
| an extension's whole wiring: application, routes, sidebar, provision, kit, repo | `mishka_blog/lib/` and `mishka_document/lib/` |
| plugins on installer events | `mishka_blog/lib/mishka_blog/plugins/` and `mishka_document/lib/mishka_document/plugins/` (`installer.ex`, `agent_operations.ex`, `page_*`, `sitemap_urls.ex`) |
| every mishka_gervaz table, form, filter, search box, site picker and row action | `mishka_cms_core/lib/mishka_cms_core/runtime/resources/` (`page.ex`, `layout.ex`, `redirect.ex`), `mishka_blog/lib/mishka_blog/resources/` (`tag.ex`, `comment.ex`, `team.ex`) and `mishka_document/lib/mishka_document/resources/` (`section.ex`, `workspace_version.ex`) |
| custom mishka_gervaz templates | `mishka_blog/lib/mishka_blog_web/templates/` (`post_card.ex`, `collection_card.ex`) and `mishka_document/lib/mishka_document_web/templates/`, with `MishkaCmsCoreWeb.Templates.CardChrome` |

## Hard rules

> **🛑 MIGRATIONS AND RESOURCE SNAPSHOTS ARE NEVER WRITTEN OR EDITED BY HAND.**
> **Every migration and every snapshot is created or changed only by `mix ash.codegen <name>`**
> (after the resource changes), and run with `mix ash.migrate` / `mix ash.setup`.
> **An agent never creates a file in `priv/repo/migrations/` or `priv/resource_snapshots/`, never
> edits one, never deletes one, and never "fixes" a generated one.** When the generated migration
> looks wrong, change the resource and run `mix ash.codegen` again; when that cannot fix it, stop
> and ask the owner. In this repo those folders are only the suite's database, made from the
> resources and gitignored.


1. **Think before coding**: state your assumptions; when a request can be read more than one way,
   ask instead of guessing; push back with reasons.
2. **Simplicity first**: no unrequested features, abstractions or configurability; if 200 lines could
   be 50, rewrite. Never cut validation, security or error handling to get there.
3. **Reuse before you write, mishka_cms_core first**: mishka_cms_core is in every Mishka project
   and already has most helpers an extension needs (permissions and their checks, tenant and site
   checks, the admin site pick, settings, activity, notifications, install and provision, test
   factories and boot, gettext, the admin UI adapter and components). Search it (`../mishka_cms_core`
   or `deps/mishka_cms_core`) before writing any helper, and use what it has; when it lacks a
   generic one, add it there (on the open core PR, see the handoffs), not here. Then Ash, AshOban,
   mishka_installer events, mishka_gervaz, guarded_struct, Jido, Ash AI, and `Phoenix.LiveView.JS`
   before a JS hook.
4. **Ash for everything**: data, rules and work live in Ash resources and actions (validations,
   changes, preparations, policies, calculations, aggregates, AshOban triggers). No Ecto query, no
   context module and no business logic in a LiveView when Ash can say it.
5. **Plugin-based everywhere**: a step type, trigger, connector, AI provider, check, template,
   channel, memory provider, bot or MCP server is a plugin on a Mishka Installer event, and every
   place another package may want to extend fires an event. The core stays small.
6. **mishka_gervaz for every admin table and form**: declare them in the resource's DSL. When a list
   needs a shape the stock template cannot draw, write a custom template
   (`use MishkaGervaz.Table.Behaviours.Template`), as `MishkaBlogWeb.Templates.PostCard` does, not a
   hand-written page. Before declaring one, read how mishka_cms_core's runtime, mishka_blog and
   mishka_document declare the same kind (the table in "Learn from the existing code") and follow
   that shape: same sections, options, master and site handling, names.
7. **Performance and safety first**: no `rescue`, `try` or `catch` on a path many users hit unless
   nothing else works; count the queries a change adds.
8. **Local-only stays local**: an extension linked for development, and its config lines, are never
   committed.
9. **Newest versions**: every dependency at its newest release. The AI line is **Jido 3** (owner,
   2026-11-30, ADR 0002): `jido` from `agentjido/jido` main at a pinned commit, `ash_jido` from its
   `release/v3` branch, `ash_ai` and `req_llm` from Hex. A pinned commit moves forward only in its
   own commit, after the newer one compiles and the suite passes.
10. **Private stays private**: Mishka Automation will be public. A sibling extension in
    `__extensions/` that is not public on GitHub (check with `gh repo view`) is private: take its
    patterns, never its names, code, text, data or details, into this repo, its issues or commits.
11. **No secrets** in files, issues, commits or chat. API keys live in the site's connections.
12. **Generate with Igniter, never by hand or with plain mix**: every project, dependency, resource,
    domain, migration and install step comes from an Igniter task, never `mix new`, `mix phx.new`
    alone or a hand edit of `mix.exs`:
    - a project: `mix igniter.new <name>` (Phoenix: `mix igniter.new <name> --with phx.new`);
    - a dependency: `mix igniter.install <package>` (it runs the package's own installer);
    - Ash: `mix ash.gen.domain` and `mix ash.gen.resource` (Igniter tasks), then
      `mix ash.codegen <name>` for migrations and snapshots;
    - a new mix task of our own: `mix igniter.gen.task`.
    Edit what the task wrote; never write a migration or a snapshot yourself. Run with `--dry-run`
    first when the change is large.
    **Before writing any Igniter code** (our own task, an installer, a generator), read how
    Mishka Chelekom does it: its mix tasks are the best source to learn Igniter from
    (`mishka_chelekom/lib/mix/tasks/`: `mishka_chelekom.install.ex`, `mishka.ui.gen.component.ex`,
    `mishka.ui.add.ex`, `mishka.assets.install.ex`, and the rest; repo
    https://github.com/mishka-group/mishka_chelekom), with its docs (`README.md`, `usage-rules.md`,
    https://hexdocs.pm/mishka_chelekom) and the Igniter docs (https://igniter.hexdocs.pm/readme.html).
13. **guarded_struct for every shape, in its advanced form**: every struct and map-shaped value, inside
    an Ash resource (`GuardedStruct.AshResource`, `auto_wire true`) or outside it, is a
    guarded_struct; never `defstruct`, a hand-made `new/1` or several small modules for one shape.
    Nest with `sub_field`, `structs: true` and `conditional_field` instead of two or four related
    structs; use `derives:`, `auto:`, `from:`, `on:`, `domain:`, `authorized_fields:`,
    `dynamic_field` and `main_validator` before writing code. Read `docs/agents/guarded-struct.md`
    and the package's usage rules before declaring data.
14. **Read the newest docs first**: before writing Elixir, Phoenix, LiveView, Ash or any extension
    code, read the docs of the version in `mix.lock` (its usage rules,
    `mix usage_rules.search_docs <query> -p <package>`, hexdocs.pm). Never write an API from memory.
15. **Spark DSLs are kept current before every commit**: when the repo defines a Spark DSL (its own
    extension, as `mishka_gervaz` and `guarded_struct` do), run `mix spark.formatter --extensions
    <list>` (the `locals_without_parens` in `.formatter.exs`), `mix spark.cheat_sheets --extensions
    <list>` (the DSL cheat sheets in `documentation/dsls/`) and `mix spark.replace_doc_links`, then
    `mix format`, and commit what they change. CI runs them with `--check`. Pin the extension list
    once in `mix.exs` as aliases, as `guarded_struct/mix.exs` does.

16. **Every macro is a Spark DSL, an Ash extension when it can be**: a DSL, a `use` that writes code
    or any `defmacro` that declares something is built with Spark (`Spark.Dsl`,
    `Spark.Dsl.Extension`: sections, entities, transformers, verifiers, an `Info` module), never
    hand-written macros. When it configures a resource or a domain, make it an Ash extension
    (`extensions: [...]`), as `GuardedStruct.AshResource` and `MishkaGervaz.Resource` are. Plain
    `defmacro` stays only where Spark has no place (an `ExUnit.CaseTemplate`, a one-line guard).
    Then rule 15 applies.

<!-- REUSE-IgnoreStart -->
17. **Apache-2.0 and REUSE**: the code is Apache-2.0 (`LICENSE`). Every new source file starts with
    its SPDX header (`SPDX-FileCopyrightText: 2026 Mishka Group contributors <…/mishka_automation/
    graphs/contributors>` and `SPDX-License-Identifier: Apache-2.0`, as in `mix.exs`); a file that
    cannot carry one is listed in `REUSE.toml`. `reuse lint` passes before a push. `CHANGELOG.md` says only
    `- Initial version` under 0.0.1; from 0.0.2 on, every change a user sees gets a line.
<!-- REUSE-IgnoreEnd -->

18. **Every word a person reads goes through gettext, the CMS's way**: like every CMS extension
    (`mishka_blog`, `mishka_document`, `mishka_file_seller`), the backend is the core's,
    `MishkaCmsCore.Gettext`; this repo has no backend and no `priv/gettext` of its own.
    - A module that shows text: `use Gettext, backend: MishkaCmsCore.Gettext`, then `gettext/1,2`
      and `dgettext/2` (a domain only when the core has it).
    - Messages are MessageFormat 2, as the core's Localize layer reads them: `{$name}` placeholders,
      a literal brace escaped (`\\{`), a plural as one message with `.input {$count :number}` and
      `.match` (no `ngettext`). A page's values come wrapped in bidi isolates; text that is stored or
      leaves a page (an agent's or the API's answer, a step's output, a card, a kept log line, a mail, a
      name) goes through `MishkaCmsCore.Localized.plain/3` with a `gettext_noop/1` msgid, and has
      none. A test compares through `unmarked/1`, `words/1` or `attribute_words/3`.
    - Work in another process (a task, a sandbox) is worded by the caller, or through
      `MishkaGervaz.Messages.start_async/4` and `assign_async/4` on a page: a task has no locale.
    - A permission name is written whole (`~w(admin:dashboard:automation:run admin:api:automation:run)`),
      never glued from pieces; a prefix is `{:under, prefix}` (`test/mishka_automation/permission_names_test.exs`).
    - Text declared at compile time (sidebar items, the installer's `extra`, a step type's label,
      settings): `gettext_noop/1`, translated where it is drawn.
    - The domain and every resource with gervaz tables or forms:
      `use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext`.
    - A refusal or an error a person reads is a translated sentence (`MishkaGervaz.Errors.translate_error/2`
      for Ash errors), never `inspect/1` or an exception's text.
    - Never a literal string in a template, a flash or a notice.
    - The core collects extensions' messages with `mix mishka_cms_core.gettext.extensions <paths>`
      into its public `.pot` files. This repo is private, so never pass its path to that task; how
      its translations ship is the owner's decision (`FRICTION.md`).

19. **The code style is the `mishka-code-design` skill, always**: load
    `.claude/skills/mishka-code-design/` (its `SKILL.md` and the reference for the area: `ash.md`,
    `plugins-and-ui.md`, `structure.md`, `processes.md`, `telemetry.md`, `testing.md`, `workflow.md`)
    before writing or changing any Elixir here, even a small fix. It is the newest copy, taken from Mishka
    File Seller (2026-11-21), which extends the one Mishka Pay and the CMS carry; when a newer copy
    lands in any Mishka repo, bring it here in its own commit.

20. **Jido and Ash AI: read the source and the examples, not memory**: Jido 3 is in beta and changes
    week by week. Before writing anything with Jido, ash_jido or Ash AI, read the source and its
    examples in `tmp/refs/` (gitignored; `docs/agents/jido.md` says how to fetch and refresh it):
    Jido's `examples/` (26 chapters, start with `00_start_here`), its `guides/`, `components.md`
    and `usage-rules.md`; ash_jido's `release/v3` and its Ash-backed state work; Ash AI's `main`.
    The AgentJido skills (`.claude/skills/jido` for Jido 3 agents, Actions, Signals and Flows, with
    `scripts/doctor.exs`; `.claude/skills/elixir` for writing, checking and reviewing Elixir), copied
    from agentjido/skills 0.8.0, are read before Jido work.

21. **The Jido ecosystem first**: before writing a piece that an agent framework would have (chat
    channels, MCP clients, connectors, memory, browser actions, evaluation, telemetry, dashboards,
    durable runs), look for it in the Jido ecosystem: <https://jido.run/ecosystem> and the newest
    repos of <https://github.com/agentjido> (`gh repo list agentjido --limit 100`, sorted by last
    push; new ones appear every month). Use the package when it runs on Jido 3 and fits the rules
    here (Ash rows, site isolation, Igniter install). When it does not, write down why in
    `docs/agents/jido.md` ("Ecosystem packages") with the date, and look again when it moves.
    Never copy its code by hand; never write our own copy of what a fitting package already does.

22. **Telemetry wherever it helps, the mishka_installer way**: every step a person or an operator
    may want to watch, count or alert on emits a `:telemetry` event, so they can build their own
    tools on it (a dashboard, an alert, an audit, a test that waits on it): a span for work that
    takes time (a job, a piece, a request, a publish), an event for a moment (a wait opened, a
    plugin refused, a limit reached). Names are `[:mishka_cms, :automation_<area>, …]`
    (`mishka-code-design` skill, `references/telemetry.md`); metadata names the subject and the
    cause, never a secret, a body or personal data; every event is listed under "Telemetry" in
    the moduledoc of the module that emits it, and a test attaches to it. A new feature without
    its events is not finished.
23. **The Ash ecosystem first, checked deeply in the newest docs**: before designing data, rules,
    reactions, history or jobs, read the newest Ash docs on hexdocs (Ash, AshPostgres, AshOban,
    AshPaperTrail, AshArchival, AshStateMachine, AshEvents…) and the Ash blog
    (<https://ash-hq.org/blog>): new features land there first. Use what the ecosystem offers
    before writing it, and write down in `docs/agents/ash.md` why when it does not fit (with the
    date and the version). This repo is always multi-tenant (`site_id`, attribute strategy),
    versioned and event-based, so the ecosystem pieces for those come first. In particular:
    - **Signals** (Ash 3.36+, `Ash.Signals`, `emit` / `signals_in`, `AshOban.Signals` delivery):
      a resource reacting to another resource's action is a signal, not an `after_action` hook
      that calls the other domain. Inline delivery runs in the emitter's transaction and rolls back
      with it; `AshOban.Signals` delivery runs after commit, as a job that retries. A notifier is
      only for at-most-once effects after commit (PubSub). Another extension still extends us
      through mishka_installer events, never our signals.
    - **Temporal resources** (Ash, experimental; `temporal do … end`, `as_of`): the first choice
      for "the state at a past time" and "a change that takes effect later", before AshPaperTrail,
      AshEvents or event sourcing. The CMS, its CI and this repo run on **PostgreSQL 18+**, which
      they need. A temporal read is one instant: it cannot list a record's history, so a page
      that lists past states (the Versions tab) keeps its own rows. See `docs/agents/ash.md`.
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
    (`lib/mishka_automation/_helpers.ex` → `MishkaAutomation.Helpers` for the whole project,
    `engine/_helpers.ex` → `MishkaAutomation.Engine.Helpers` for one folder), and to
    `__helpers/<topic>.ex` once that file grows. Pure functions with `@doc`, `@spec` and a test; the
    full rules are in the `mishka-code-design` skill, `references/structure.md`.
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
    `waited_by/2`, not `waits_for` for each person, and the benchmark `people/scale_test.exs`
    shows what it costs.

## Planning

The plan is issues in this repository: a plan issue with sub-issues, research as comments. Read the
open issues before starting, and name them in commits and PRs (`Fixes #N`, `Part of #N`).

## The loop

1. Before acting, read the state as text: the server log, page text, the browser console. Not
   screenshots first.
2. After acting, prove it independently: a test written from the requirement that goes red with the
   fix taken out and green with it back, or a review by someone who is not the author (`/code-review`).
   When a result surprises you, re-check your own steps first; suspect the tool or the browser last.
3. Every guess or missing tool is a row in `FRICTION.md`.
4. A stage ends with no `open` row in `FRICTION.md`: each one closed as a check, a rule, a helper or
   a decision.

## Testing

A feature comes with the test structure that helps build it, not only tests of its output: a test
kit in `lib/` (`MishkaAutomation.Test`), a contract case per plugin kind, stand-ins for outside
services, test resources in `test/support/`, and `Igniter.Test` for every mix task. The models:
- **Igniter**: it built its own test framework, `Igniter.Test` (an in-memory project, assertions that
  take and return the igniter so a test is one pipe, asserts on effects as diffs, `puts_diff` on
  failure). Read its source and build ours the same way.
- **Mishka Pay**: `MishkaPay.Test` (setup, plugins awaited by message, per-test stubs) and
  `MishkaPay.ProviderCase` (one `use` line runs a plugin's whole contract).

Read `docs/agents/testing.md` before the first test of a feature.

No sleeps, retries or longer timeouts: wait on messages and telemetry. `async: true` unless the test
changes something every test sees. Run only the tests a change touches while working; the full suite
runs on CI. Browser tests act like a real user (bad input, reload, two tabs, phone size), sign in
once per role, read the server log and the console, and every control has a `data-testid`.

**"e2e" means the owner's Chrome, not Playwright**: when the owner says e2e (or "check it in the
browser"), open the page in the owner's own Chrome through the Claude in Chrome extension
(`mcp__claude-in-chrome__*` tools), sign in as the dev seed admin, and use the page as a person
would: every option on the page, bad input, reload, two tabs, phone width, empty state. Compare it
with its board in the design site. Never write Playwright or Wallaby tests for this, and never
switch to another browser on your own. Chrome cannot reach a server started inside the agent's
sandbox (`FRICTION.md`), so the owner starts the server, or it runs outside the sandbox. Report what was checked,
what broke, and the page's console and server log errors.

**Test accounts on localhost need no ask**: on a local dev server the agent may use the existing
test accounts or create any master or site-admin test account itself, with a generated password.
Keep every password in the local credentials file outside the repo, never in chat, a commit or an
issue. Check both roles. A site admin signs in in a separate browser profile (the built-in browser
pane), so the master session in Chrome is never signed out.

**Dev data for a hand check**: a new permission in `MishkaAutomation.Provision.permissions/0` is on
the local site only after `MishkaCmsCore.Install.Bootstrap.ensure_permissions(MishkaAutomation.Provision.permissions())`
runs against the dev database. To end a card without waiting, set its `until` in UTC
(`(now() at time zone 'utc') - interval '1 minute'`; `until` is stored in UTC and psql's `now()`
is local) and the `:expire` trigger ends it within a minute, or run the Wait `:expire` action as
`test/mishka_automation/decisions/card_test.exs` does.

**A new or changed route**: the core's `extension_routes/1` calls each extension's `Routes`
module in the router's body (mishka_cms_core#228, `65bb81ca`), a compile-time dependency, so a
plain `mix compile` in the host follows a new route. The test router also names `routes.ex` as its
`@external_resource`, for a core from Hex older than that fix; drop it once the core is released.

**Fast, always**: run `mix test --slowest 10` on what changed; a slow test is found, its cause named
and refactored before the commit.

**Insider** (`insider-lab`, dev only, never a dependency) watches a running dev node: which request
is slow and where the time goes, error signatures, repo query timings, process memory and
mailboxes, VM trends. Reach for it when a page hangs, a run stalls, or a test waits on a message
that never comes, before guessing. Run it only against your own clone's node: `docs/agents/insider.md`.

## Commits and pull requests

The exact shapes are in `docs/contracts.md`.

- Every issue and PR gets the existing labels and its version's milestone, and a blocking issue is
  set as a GitHub dependency too (`docs/contracts.md`, "Labels, milestones and what blocks what").

- One open PR per repo; a new task is a commit in it. Commits are
  `type(scope): what the code now does`, staged by path. Push only on the owner's word.
- A PR body is short, for the tester: `## 👀 At a glance` (a Mermaid diagram with emojis), one row
  per problem (**Before**, **Now**, **Test it**), the change shown small where it helps, one checks
  line, and `Fixes #N` (or `Part of #N`).
- Only the owner merges, releases or deploys.

## Known gaps

A gap is a limit, a missing piece or a TODO written anywhere: an artifact, a doc, a handoff, a code
comment, a PR body. A gap lives in the plan: written once, it is tracked in `TODO.md` and an issue.

- The commit that writes a gap adds its `TODO.md` line, with the GitHub issue's link. Search the
  issues first; a new one follows the library-bug shape in `docs/contracts.md` (a fenced example,
  the workaround, `Done when`).
- An artifact's "Gap." callout links its issue.
- The PR that fixes a gap removes its `TODO.md` line and updates every place that names it: the
  guide, the docs, the code comment.
- Before a task ends, `grep -rni "gap" docs` and `grep -rn "# TODO" lib`, and check each hit
  against `TODO.md`.
- `test/mishka_automation/todo_lines_test.exs` fails when a `# TODO` line's file is named by no
  open `- [ ]` line of `TODO.md`. Credo's `TagTODO` only lists the markers.

## Task end

Commits, the check results, the guesses (rows in `FRICTION.md`), what is left, and a handoff
`docs/handoffs/YYYY-MM-DD-<task-slug>.md` written with the `writing-for-agents` skill. There is no
root handoff file: the newest file in `docs/handoffs/` is the handoff.

Before the handoff: CI green on the last pushed commit, the branch not behind `master`, and every
clone clean and pushed.

## Agent skills

### Issue tracker
Issues live in GitHub Issues of `mishka-group/mishka_automation`. See `docs/agents/issue-tracker.md`.

### Triage labels
The five default labels. See `docs/agents/triage-labels.md`.

### Domain docs
Single-context. See `docs/agents/domain.md`.

<!-- usage-rules-start -->
<!-- usage_rules-start -->
## usage_rules usage
_A config-driven dev tool for Elixir projects to manage AGENTS.md files and agent skills from dependencies_

[usage_rules usage rules](deps/usage_rules/usage-rules.md)
<!-- usage_rules-end -->
<!-- usage_rules:elixir-start -->
## usage_rules:elixir usage
[usage_rules:elixir usage rules](deps/usage_rules/usage-rules/elixir.md)
<!-- usage_rules:elixir-end -->
<!-- usage_rules-start -->
## usage_rules usage
_A config-driven dev tool for Elixir projects to manage AGENTS.md files and agent skills from dependencies_

[usage_rules usage rules](deps/usage_rules/usage-rules.md)
<!-- usage_rules-end -->
<!-- usage_rules:otp-start -->
## usage_rules:otp usage
[usage_rules:otp usage rules](deps/usage_rules/usage-rules/otp.md)
<!-- usage_rules:otp-end -->
<!-- ash-start -->
## ash usage
_A declarative, extensible framework for building Elixir applications._

[ash usage rules](deps/ash/usage-rules.md)
<!-- ash-end -->
<!-- ash:actions-start -->
## ash:actions usage
[ash:actions usage rules](deps/ash/usage-rules/actions.md)
<!-- ash:actions-end -->
<!-- ash:aggregates-start -->
## ash:aggregates usage
[ash:aggregates usage rules](deps/ash/usage-rules/aggregates.md)
<!-- ash:aggregates-end -->
<!-- ash:authorization-start -->
## ash:authorization usage
[ash:authorization usage rules](deps/ash/usage-rules/authorization.md)
<!-- ash:authorization-end -->
<!-- ash:calculations-start -->
## ash:calculations usage
[ash:calculations usage rules](deps/ash/usage-rules/calculations.md)
<!-- ash:calculations-end -->
<!-- ash:code_interfaces-start -->
## ash:code_interfaces usage
[ash:code_interfaces usage rules](deps/ash/usage-rules/code_interfaces.md)
<!-- ash:code_interfaces-end -->
<!-- ash:code_structure-start -->
## ash:code_structure usage
[ash:code_structure usage rules](deps/ash/usage-rules/code_structure.md)
<!-- ash:code_structure-end -->
<!-- ash:data_layers-start -->
## ash:data_layers usage
[ash:data_layers usage rules](deps/ash/usage-rules/data_layers.md)
<!-- ash:data_layers-end -->
<!-- ash:exist_expressions-start -->
## ash:exist_expressions usage
[ash:exist_expressions usage rules](deps/ash/usage-rules/exist_expressions.md)
<!-- ash:exist_expressions-end -->
<!-- ash:generating_code-start -->
## ash:generating_code usage
[ash:generating_code usage rules](deps/ash/usage-rules/generating_code.md)
<!-- ash:generating_code-end -->
<!-- ash:migrations-start -->
## ash:migrations usage
[ash:migrations usage rules](deps/ash/usage-rules/migrations.md)
<!-- ash:migrations-end -->
<!-- ash:query_filter-start -->
## ash:query_filter usage
[ash:query_filter usage rules](deps/ash/usage-rules/query_filter.md)
<!-- ash:query_filter-end -->
<!-- ash:querying_data-start -->
## ash:querying_data usage
[ash:querying_data usage rules](deps/ash/usage-rules/querying_data.md)
<!-- ash:querying_data-end -->
<!-- ash:relationships-start -->
## ash:relationships usage
[ash:relationships usage rules](deps/ash/usage-rules/relationships.md)
<!-- ash:relationships-end -->
<!-- ash:signals-start -->
## ash:signals usage
[ash:signals usage rules](deps/ash/usage-rules/signals.md)
<!-- ash:signals-end -->
<!-- ash:temporal-start -->
## ash:temporal usage
[ash:temporal usage rules](deps/ash/usage-rules/temporal.md)
<!-- ash:temporal-end -->
<!-- ash:testing-start -->
## ash:testing usage
[ash:testing usage rules](deps/ash/usage-rules/testing.md)
<!-- ash:testing-end -->
<!-- ash_ai-start -->
## ash_ai usage
_Integrated LLM features for your Ash application._

[ash_ai usage rules](deps/ash_ai/usage-rules.md)
<!-- ash_ai-end -->
<!-- ash_authentication-start -->
## ash_authentication usage
_Authentication extension for the Ash Framework._

[ash_authentication usage rules](deps/ash_authentication/usage-rules.md)
<!-- ash_authentication-end -->
<!-- ash_jido-start -->
## ash_jido usage
_Integration between the Ash Framework and the Jido Agent ecosystem._

[ash_jido usage rules](deps/ash_jido/usage-rules.md)
<!-- ash_jido-end -->
<!-- ash_lua-start -->
## ash_lua usage
_An Ash extension for embedding Lua scripts with a consistent actor, tenant, and context._

[ash_lua usage rules](deps/ash_lua/usage-rules.md)
<!-- ash_lua-end -->
<!-- ash_oban-start -->
## ash_oban usage
_The extension for integrating Ash resources with Oban._

[ash_oban usage rules](deps/ash_oban/usage-rules.md)
<!-- ash_oban-end -->
<!-- ash_oban:best_practices-start -->
## ash_oban:best_practices usage
[ash_oban:best_practices usage rules](deps/ash_oban/usage-rules/best_practices.md)
<!-- ash_oban:best_practices-end -->
<!-- ash_oban:debugging_and_error_handling-start -->
## ash_oban:debugging_and_error_handling usage
[ash_oban:debugging_and_error_handling usage rules](deps/ash_oban/usage-rules/debugging_and_error_handling.md)
<!-- ash_oban:debugging_and_error_handling-end -->
<!-- ash_oban:defining_triggers-start -->
## ash_oban:defining_triggers usage
[ash_oban:defining_triggers usage rules](deps/ash_oban/usage-rules/defining_triggers.md)
<!-- ash_oban:defining_triggers-end -->
<!-- ash_oban:multi_tenancy_support-start -->
## ash_oban:multi_tenancy_support usage
[ash_oban:multi_tenancy_support usage rules](deps/ash_oban/usage-rules/multi_tenancy_support.md)
<!-- ash_oban:multi_tenancy_support-end -->
<!-- ash_oban:scheduled_actions-start -->
## ash_oban:scheduled_actions usage
[ash_oban:scheduled_actions usage rules](deps/ash_oban/usage-rules/scheduled_actions.md)
<!-- ash_oban:scheduled_actions-end -->
<!-- ash_oban:setting_up_ash_oban-start -->
## ash_oban:setting_up_ash_oban usage
[ash_oban:setting_up_ash_oban usage rules](deps/ash_oban/usage-rules/setting_up_ash_oban.md)
<!-- ash_oban:setting_up_ash_oban-end -->
<!-- ash_oban:triggering_jobs_programmatically-start -->
## ash_oban:triggering_jobs_programmatically usage
[ash_oban:triggering_jobs_programmatically usage rules](deps/ash_oban/usage-rules/triggering_jobs_programmatically.md)
<!-- ash_oban:triggering_jobs_programmatically-end -->
<!-- ash_oban:working_with_actors-start -->
## ash_oban:working_with_actors usage
[ash_oban:working_with_actors usage rules](deps/ash_oban/usage-rules/working_with_actors.md)
<!-- ash_oban:working_with_actors-end -->
<!-- ash_phoenix-start -->
## ash_phoenix usage
_Utilities for integrating Ash and Phoenix_

[ash_phoenix usage rules](deps/ash_phoenix/usage-rules.md)
<!-- ash_phoenix-end -->
<!-- ash_phoenix:best_practices-start -->
## ash_phoenix:best_practices usage
[ash_phoenix:best_practices usage rules](deps/ash_phoenix/usage-rules/best_practices.md)
<!-- ash_phoenix:best_practices-end -->
<!-- ash_phoenix:debugging_form_submissions-start -->
## ash_phoenix:debugging_form_submissions usage
[ash_phoenix:debugging_form_submissions usage rules](deps/ash_phoenix/usage-rules/debugging_form_submissions.md)
<!-- ash_phoenix:debugging_form_submissions-end -->
<!-- ash_phoenix:error_handling-start -->
## ash_phoenix:error_handling usage
[ash_phoenix:error_handling usage rules](deps/ash_phoenix/usage-rules/error_handling.md)
<!-- ash_phoenix:error_handling-end -->
<!-- ash_phoenix:form_integration-start -->
## ash_phoenix:form_integration usage
[ash_phoenix:form_integration usage rules](deps/ash_phoenix/usage-rules/form_integration.md)
<!-- ash_phoenix:form_integration-end -->
<!-- ash_phoenix:nested_forms-start -->
## ash_phoenix:nested_forms usage
[ash_phoenix:nested_forms usage rules](deps/ash_phoenix/usage-rules/nested_forms.md)
<!-- ash_phoenix:nested_forms-end -->
<!-- ash_phoenix:union_forms-start -->
## ash_phoenix:union_forms usage
[ash_phoenix:union_forms usage rules](deps/ash_phoenix/usage-rules/union_forms.md)
<!-- ash_phoenix:union_forms-end -->
<!-- ash_postgres-start -->
## ash_postgres usage
_The PostgreSQL data layer for Ash Framework_

[ash_postgres usage rules](deps/ash_postgres/usage-rules.md)
<!-- ash_postgres-end -->
<!-- ash_postgres:advanced_features-start -->
## ash_postgres:advanced_features usage
[ash_postgres:advanced_features usage rules](deps/ash_postgres/usage-rules/advanced_features.md)
<!-- ash_postgres:advanced_features-end -->
<!-- ash_postgres:best_practices-start -->
## ash_postgres:best_practices usage
[ash_postgres:best_practices usage rules](deps/ash_postgres/usage-rules/best_practices.md)
<!-- ash_postgres:best_practices-end -->
<!-- ash_postgres:check_constraints-start -->
## ash_postgres:check_constraints usage
[ash_postgres:check_constraints usage rules](deps/ash_postgres/usage-rules/check_constraints.md)
<!-- ash_postgres:check_constraints-end -->
<!-- ash_postgres:configuration-start -->
## ash_postgres:configuration usage
[ash_postgres:configuration usage rules](deps/ash_postgres/usage-rules/configuration.md)
<!-- ash_postgres:configuration-end -->
<!-- ash_postgres:custom_indexes-start -->
## ash_postgres:custom_indexes usage
[ash_postgres:custom_indexes usage rules](deps/ash_postgres/usage-rules/custom_indexes.md)
<!-- ash_postgres:custom_indexes-end -->
<!-- ash_postgres:custom_sql_statements-start -->
## ash_postgres:custom_sql_statements usage
[ash_postgres:custom_sql_statements usage rules](deps/ash_postgres/usage-rules/custom_sql_statements.md)
<!-- ash_postgres:custom_sql_statements-end -->
<!-- ash_postgres:foreign_keys-start -->
## ash_postgres:foreign_keys usage
[ash_postgres:foreign_keys usage rules](deps/ash_postgres/usage-rules/foreign_keys.md)
<!-- ash_postgres:foreign_keys-end -->
<!-- ash_postgres:migrations-start -->
## ash_postgres:migrations usage
[ash_postgres:migrations usage rules](deps/ash_postgres/usage-rules/migrations.md)
<!-- ash_postgres:migrations-end -->
<!-- ash_postgres:multitenancy-start -->
## ash_postgres:multitenancy usage
[ash_postgres:multitenancy usage rules](deps/ash_postgres/usage-rules/multitenancy.md)
<!-- ash_postgres:multitenancy-end -->
<!-- guarded_struct-start -->
## guarded_struct usage
_Build Elixir structs with validation, sanitization, nested sub-structs, conditional fields, pattern-keyed maps, and an Ash extension. Built on Spark._

[guarded_struct usage rules](deps/guarded_struct/usage-rules.md)
<!-- guarded_struct-end -->
<!-- guarded_struct:api-start -->
## guarded_struct:api usage
[guarded_struct:api usage rules](deps/guarded_struct/usage-rules/api.md)
<!-- guarded_struct:api-end -->
<!-- guarded_struct:ash-start -->
## guarded_struct:ash usage
[guarded_struct:ash usage rules](deps/guarded_struct/usage-rules/ash.md)
<!-- guarded_struct:ash-end -->
<!-- guarded_struct:conditional-start -->
## guarded_struct:conditional usage
[guarded_struct:conditional usage rules](deps/guarded_struct/usage-rules/conditional.md)
<!-- guarded_struct:conditional-end -->
<!-- guarded_struct:core-keys-start -->
## guarded_struct:core-keys usage
[guarded_struct:core-keys usage rules](deps/guarded_struct/usage-rules/core-keys.md)
<!-- guarded_struct:core-keys-end -->
<!-- guarded_struct:derive-start -->
## guarded_struct:derive usage
[guarded_struct:derive usage rules](deps/guarded_struct/usage-rules/derive.md)
<!-- guarded_struct:derive-end -->
<!-- guarded_struct:dsl-start -->
## guarded_struct:dsl usage
[guarded_struct:dsl usage rules](deps/guarded_struct/usage-rules/dsl.md)
<!-- guarded_struct:dsl-end -->
<!-- guarded_struct:errors-start -->
## guarded_struct:errors usage
[guarded_struct:errors usage rules](deps/guarded_struct/usage-rules/errors.md)
<!-- guarded_struct:errors-end -->
<!-- guarded_struct:extensions-start -->
## guarded_struct:extensions usage
[guarded_struct:extensions usage rules](deps/guarded_struct/usage-rules/extensions.md)
<!-- guarded_struct:extensions-end -->
<!-- guarded_struct:validators-start -->
## guarded_struct:validators usage
[guarded_struct:validators usage rules](deps/guarded_struct/usage-rules/validators.md)
<!-- guarded_struct:validators-end -->
<!-- igniter-start -->
## igniter usage
_A code generation and project patching framework_

[igniter usage rules](deps/igniter/usage-rules.md)
<!-- igniter-end -->
<!-- jido-start -->
## jido usage
_A durable actor and agent framework for Elixir_

[jido usage rules](deps/jido/usage-rules.md)
<!-- jido-end -->
<!-- mishka_gervaz-start -->
## mishka_gervaz usage
_Mishka Gervaz is a comprehensive, declarative UI library for the Ash ecosystem — define tables, forms, and data-driven interfaces entirely through DSL, with built-in sorting, filtering, real-time updates, and extensible templates._

[mishka_gervaz usage rules](deps/mishka_gervaz/usage-rules.md)
<!-- mishka_gervaz-end -->
<!-- mishka_gervaz:customization-start -->
## mishka_gervaz:customization usage
[mishka_gervaz:customization usage rules](deps/mishka_gervaz/usage-rules/customization.md)
<!-- mishka_gervaz:customization-end -->
<!-- mishka_gervaz:form-start -->
## mishka_gervaz:form usage
[mishka_gervaz:form usage rules](deps/mishka_gervaz/usage-rules/form.md)
<!-- mishka_gervaz:form-end -->
<!-- mishka_gervaz:mounting-start -->
## mishka_gervaz:mounting usage
[mishka_gervaz:mounting usage rules](deps/mishka_gervaz/usage-rules/mounting.md)
<!-- mishka_gervaz:mounting-end -->
<!-- mishka_gervaz:table-start -->
## mishka_gervaz:table usage
[mishka_gervaz:table usage rules](deps/mishka_gervaz/usage-rules/table.md)
<!-- mishka_gervaz:table-end -->
<!-- mishka_gervaz:troubleshooting-start -->
## mishka_gervaz:troubleshooting usage
[mishka_gervaz:troubleshooting usage rules](deps/mishka_gervaz/usage-rules/troubleshooting.md)
<!-- mishka_gervaz:troubleshooting-end -->
<!-- mishka_slug-start -->
## mishka_slug usage
_URL slugs that keep the original script (Persian, Arabic, Hebrew, Chinese, Japanese, Russian, Hindi, Thai and more), with invisible characters, bidi tricks and mixed-script words taken out, and an Ash change for Mishka CMS._

[mishka_slug usage rules](deps/mishka_slug/usage-rules.md)
<!-- mishka_slug-end -->
<!-- mishka_slug:ash-start -->
## mishka_slug:ash usage
[mishka_slug:ash usage rules](deps/mishka_slug/usage-rules/ash.md)
<!-- mishka_slug:ash-end -->
<!-- mishka_slug:configuration-start -->
## mishka_slug:configuration usage
[mishka_slug:configuration usage rules](deps/mishka_slug/usage-rules/configuration.md)
<!-- mishka_slug:configuration-end -->
<!-- sobelow-start -->
## sobelow usage
_Security-focused static analysis for Elixir & the Phoenix framework_

[sobelow usage rules](deps/sobelow/usage-rules.md)
<!-- sobelow-end -->
<!-- usage_rules-start -->
## usage_rules usage
_A config-driven dev tool for Elixir projects to manage AGENTS.md files and agent skills from dependencies_

[usage_rules usage rules](deps/usage_rules/usage-rules.md)
<!-- usage_rules-end -->
<!-- usage_rules:elixir-start -->
## usage_rules:elixir usage
[usage_rules:elixir usage rules](deps/usage_rules/usage-rules/elixir.md)
<!-- usage_rules:elixir-end -->
<!-- usage_rules:otp-start -->
## usage_rules:otp usage
[usage_rules:otp usage rules](deps/usage_rules/usage-rules/otp.md)
<!-- usage_rules:otp-end -->
<!-- usage-rules-end -->
