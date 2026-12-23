# Working here: the host, other agents, browser checks, gaps

What only some tasks need; `AGENTS.md` has the rules every task needs. Current (2026-12-22).

## The host

- Local development runs inside the Mishka CMS host, with this repo linked in its `__extensions/`
  (how to turn it on: `docs/agents/extension-wiring.md`, section 6). Local config and local
  `mix.exs` lines of the host are never committed.
- Every link given to the owner, whether in a message, a handoff, an issue or an artifact, uses
  `http://localhost:<port>` (for example `http://localhost:4030/auth?master_user=true`), never
  `127.0.0.1`. An agent may still use `127.0.0.1` inside its own browser to keep sign-ins apart.

**A new or changed route**: the core's `extension_routes/1` calls each extension's `Routes`
module in the router's body (mishka_cms_core#228, `65bb81ca`), a compile-time dependency, so a
plain `mix compile` in the host follows a new route. The test router also names `routes.ex` as its
`@external_resource`, for a core from Hex older than that fix; drop it once the core is released.

**Dev data for a hand check**: a new permission in `MishkaAutomation.Provision.permissions/0` is on
the local site only after `MishkaCmsCore.Install.Bootstrap.ensure_permissions(MishkaAutomation.Provision.permissions())`
runs against the dev database. To end a card without waiting, set its `until` in UTC
(`(now() at time zone 'utc') - interval '1 minute'`; `until` is stored in UTC and psql's `now()`
is local) and the `:expire` trigger ends it within a minute, or run the Wait `:expire` action as
`test/mishka_automation/decisions/card_test.exs` does.

## The design

- Open it: `cd develop/mishka_automation_design/site && python3 -m http.server 4388`.
- Its tests: `cd develop/mishka_automation_design/kit2 && node test.mjs smoke --app ../site/index.html`.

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

## A browser check

The steps, from a fresh clone, are the skill `verify` (`.claude/skills/verify/SKILL.md`).

A check acts like a real user (bad input, reload, two tabs, phone size), signs in once per role and
reads the server log and the console.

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

## Learn from the existing code

Before writing a new piece, find the same shape already built and follow it:

| For | Read |
|---|---|
| tenant rules, runtime state, boot, orchestration, provisioning | `mishka_cms_core/lib/mishka_cms_core/runtime/` (`handlers/`, `extension_provision.ex`, `extension_kit.ex`, `_tenant_required_errors.ex`) |
| an extension's whole wiring: application, routes, sidebar, provision, kit, repo | `mishka_blog/lib/` and `mishka_document/lib/` |
| plugins on installer events | `mishka_blog/lib/mishka_blog/plugins/` and `mishka_document/lib/mishka_document/plugins/` (`installer.ex`, `agent_operations.ex`, `page_*`, `sitemap_urls.ex`) |
| every mishka_gervaz table, form, filter, search box, site picker and row action | `mishka_cms_core/lib/mishka_cms_core/runtime/resources/` (`page.ex`, `layout.ex`, `redirect.ex`), `mishka_blog/lib/mishka_blog/resources/` (`tag.ex`, `comment.ex`, `team.ex`) and `mishka_document/lib/mishka_document/resources/` (`section.ex`, `workspace_version.ex`) |
| custom mishka_gervaz templates | `mishka_blog/lib/mishka_blog_web/templates/` (`post_card.ex`, `collection_card.ex`) and `mishka_document/lib/mishka_document_web/templates/`, with `MishkaCmsCoreWeb.Templates.CardChrome` |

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
