# The suggested ecosystem: Mishka, Ash and Jido libraries to look at first

Before you write a piece yourself or add a dependency, look here. The lists hold what is kept up today in
[mishka-group](https://github.com/mishka-group), [ash-project](https://github.com/ash-project), [team-alembic](https://github.com/team-alembic) and
[agentjido](https://github.com/agentjido). What is deprecated is not suggested.

Read in each repo's README and `mix.exs` on 2026-12-28. A list is a hint, not a proof: read the newest README, CHANGELOG and
`mix.exs` before you use a package.

## How to choose

1. **Our own docs first**: [agents/ash.md](agents/ash.md) for Ash, and `jido.md` beside it when the project builds on Jido. They say what is used,
   what was tried, and why something does not fit.
2. **What is already there**: a dependency in `mix.exs`, then our own libraries, from the first list below.
3. **Ash**, from the lists below.
4. **Jido 3**, from the lists below.
5. **A library of another author** has no priority. Never add one yourself: suggest it to the owner, who decides. It must be very
   good: kept up, tested, used by others, on the newest Ash or Jido 3, and clearly better than what stands above. Say in a few
   lines what it gives, what it costs and what we would do without it.
   Taken this way: `mdex` (MIT) for Markdown, with its two parsers `mdex_pure` (Apache-2.0) and `mdex_native` (MIT, with
   comrak, BSD-2-Clause), and `nimble_csv` (Apache-2.0) for CSV,
   [ADR 0101](adr/0101-knowledge-reads-markdown-and-csv-with-libraries.md). Read either format through
   `MishkaAutomation.Knowledge.Parser`, and Markdown's tree through `MishkaAutomation.Markdown`, never with a reader of your
   own.

A new dependency fits only when it works with many sites in one database (tenant and actor), and at its newest release. When one
of these does not fit, write why in `ash.md` or `jido.md`, with the date and the version.

## Mishka: our own, before any other

What each repo holds and who depends on whom: [STRUCTURE.md](STRUCTURE.md). A gap in one of these is fixed there, never copied or
worked around here.

### Necessary: always this one when the need is there

| Library | For | State |
|---|---|---|
| [mishka_cms_core](https://github.com/mishka-group/mishka_cms_core) | what every extension of the CMS needs: sites, accounts, permissions, settings, pages, translations, mail, notifications | on Hex |
| [mishka_installer](https://github.com/mishka-group/mishka_installer) | plugins, events and hooks: every extension point | on Hex |
| [mishka_gervaz](https://github.com/mishka-group/mishka_gervaz) | every admin table and form, as a DSL on Ash resources | on Hex |
| [guarded_struct](https://github.com/mishka-group/guarded_struct) | the shape of every input, option and answer: checked, cleaned, nested | on Hex |
| [mishka_slug](https://github.com/mishka-group/mishka_slug) | an address made from a title, in the script of its language | on Hex |
| [mishka_chelekom](https://github.com/mishka-group/mishka_chelekom) | UI components for Phoenix and LiveView | on Hex, a `dev` dependency: it writes the components into the project |
| [mishka_pay](https://github.com/mishka-group/mishka_pay) | every payment: Stripe, PayPal, others as plugins | on Hex |

### Suggested: when the project needs what they do

One extension reaches another as an optional dependency only, through its events.

| Extension | For | State |
|---|---|---|
| [mishka_cms](https://github.com/mishka-group/mishka_cms) | the app people run: where an extension is wired in and tried | tagged on GitHub, not a package |
| [mishka_cms_builder](https://github.com/mishka-group/mishka_cms_builder) | the visual editor of pages, layouts and components | on Hex |
| [mishka_blog](https://github.com/mishka-group/mishka_blog) | posts, comments, ratings, feeds; an extension to copy patterns from | on Hex |
| [mishka_document](https://github.com/mishka-group/mishka_document) | versioned docs in many languages, with reviews; an extension to copy patterns from | on Hex |
| [mishka_automation](https://github.com/mishka-group/mishka_automation) | workflows, AI models and agents, MCP, knowledge: ask it for anything with AI | not on Hex yet |
| [mishka_commerce](https://github.com/mishka-group/mishka_commerce) | the shop: products, stock, carts, orders | at its first stage, not on Hex |
| [mishka_cms_migration](https://github.com/mishka-group/mishka_cms_migration) | a WordPress site brought into the CMS | on Hex |
| [mishka_cms_auth_google](https://github.com/mishka-group/mishka_cms_auth_google), [mishka_cms_auth_github](https://github.com/mishka-group/mishka_cms_auth_github), [mishka_cms_auth_slack](https://github.com/mishka-group/mishka_cms_auth_slack), [mishka_cms_auth_discord](https://github.com/mishka-group/mishka_cms_auth_discord) | one way to sign in each; the smallest plugins to read | on Hex |

`mishka_developer_tools` is not suggested: it takes only pull requests now, and `guarded_struct` moved out of it. Private repos are not
named here, since this page is public.

## Ash

**Used** marks what a Mishka package has in its `mix.exs` already. "Early" is the author's own word, or a package with no release
on Hex: ask the owner before you build on it.

### Data and storage

| Library | For | State |
|---|---|---|
| [ash](https://github.com/ash-project/ash) | resources, actions, policies, signals, temporal resources | Used |
| [ash_postgres](https://github.com/ash-project/ash_postgres) | PostgreSQL | Used |
| [ash_sql](https://github.com/ash-project/ash_sql) | the shared SQL part of the data layers | comes with `ash_postgres` |
| [ash_sqlite](https://github.com/ash-project/ash_sqlite) | SQLite | |
| [ash_mysql](https://github.com/ash-project/ash_mysql) | MySQL | Early, not on Hex |
| [ash_csv](https://github.com/ash-project/ash_csv) | a CSV file as a data layer | |
| [ash_storage](https://github.com/ash-project/ash_storage), [ash_storage_s3](https://github.com/ash-project/ash_storage_s3), [ash_storage_azure](https://github.com/ash-project/ash_storage_azure) | files and attachments | Early, not on Hex |

### History, state and rules on a resource

| Library | For | State |
|---|---|---|
| [ash_paper_trail](https://github.com/ash-project/ash_paper_trail) | versions of a row | Used |
| [ash_events](https://github.com/ash-project/ash_events) | an event log that can be replayed | Used |
| [ash_archival](https://github.com/ash-project/ash_archival) | archive instead of delete | Used |
| [ash_state_machine](https://github.com/ash-project/ash_state_machine) | which action moves a row from which state to which | Used |
| [ash_rate_limiter](https://github.com/ash-project/ash_rate_limiter) | a limit on one action | Used |
| [ash_cloak](https://github.com/ash-project/ash_cloak) | encrypted attributes | |
| [ash_slug](https://github.com/ash-project/ash_slug) | a slug from a string | `mishka_slug` first |
| [ash_money](https://github.com/ash-project/ash_money) | money types | |
| [ash_double_entry](https://github.com/ash-project/ash_double_entry) | double entry bookkeeping | |

### Jobs and longer work

| Library | For | State |
|---|---|---|
| [ash_oban](https://github.com/ash-project/ash_oban) | jobs and triggers from actions | Used |
| [reactor](https://github.com/ash-project/reactor) | steps with undo (a saga) | comes with `ash` |
| [reactor_file](https://github.com/ash-project/reactor_file), [reactor_process](https://github.com/ash-project/reactor_process), [reactor_req](https://github.com/ash-project/reactor_req) | Reactor steps for files, processes and HTTP | |
| [ash_workflow](https://github.com/team-alembic/ash_workflow) | people, jobs and deadlines in one DSL, on AshStateMachine and AshOban | |

### Sign-in

| Library | For | State |
|---|---|---|
| [ash_authentication](https://github.com/team-alembic/ash_authentication), [ash_authentication_phoenix](https://github.com/team-alembic/ash_authentication_phoenix) | sign-in, tokens, API keys and their pages | Used |
| [ash_authentication_oauth2_server](https://github.com/ash-project/ash_authentication_oauth2_server) | an OAuth 2 server, for agents that sign in | Used |
| [ash_scim](https://github.com/ash-project/ash_scim) | users and groups from a company's directory (SCIM 2.0) | |

### APIs, clients and pages

| Library | For | State |
|---|---|---|
| [ash_phoenix](https://github.com/ash-project/ash_phoenix) | forms and LiveView | Used, through `mishka_gervaz` |
| [ash_json_api](https://github.com/ash-project/ash_json_api) | JSON:API and OpenAPI | Used |
| [ash_graphql](https://github.com/ash-project/ash_graphql) | GraphQL | Used |
| [ash_typescript](https://github.com/ash-project/ash_typescript) | typed TypeScript clients | |
| [ash_rpc](https://github.com/ash-project/ash_rpc) | the runtime for writing an RPC client of your own | |
| [ash_json_api_wrapper](https://github.com/ash-project/ash_json_api_wrapper) | another service's JSON API as resources | Early, not on Hex |
| [ash_smithy](https://github.com/ash-project/ash_smithy) | Smithy models | Early, not on Hex |
| [ash_admin](https://github.com/ash-project/ash_admin) | a plain admin for developers | our admin pages are `mishka_gervaz` |
| [iguazu](https://github.com/team-alembic/iguazu) | pages to explore data | Early, not on Hex |
| [flicker](https://github.com/team-alembic/flicker) | searchable selects, facets and command palettes in LiveView | tables and forms are `mishka_gervaz` first |
| [ash_csv_interchange](https://github.com/team-alembic/ash_csv_interchange) | CSV in and out, with a check before it writes | |
| [ash_localize](https://github.com/team-alembic/ash_localize) | Localize types and formats in Ash | Early, not on Hex |

### AI and scripts

| Library | For | State |
|---|---|---|
| [ash_ai](https://github.com/ash-project/ash_ai) | tools, structured answers, vectors, an MCP server | Used |
| [ash_lua](https://github.com/ash-project/ash_lua) | actions from sandboxed Lua scripts | Used |
| [usage_rules](https://github.com/ash-project/usage_rules) | the rules of each dependency, for agents | Used |
| [evals](https://github.com/ash-project/evals) | how well models write Elixir | not on Hex |

### Watching, tools and building blocks

| Library | For | State |
|---|---|---|
| [opentelemetry_ash](https://github.com/ash-project/opentelemetry_ash) | OpenTelemetry traces | |
| [ash_appsignal](https://github.com/ash-project/ash_appsignal) | AppSignal | |
| [ash_ops](https://github.com/ash-project/ash_ops) | an action as a mix task | |
| [clarity](https://github.com/team-alembic/clarity) | explore an app's domains, resources and routes | Early |
| [ash_diagram](https://github.com/team-alembic/ash_diagram) | diagrams of domains and resources | |
| [igniter](https://github.com/ash-project/igniter), [igniter_js](https://github.com/ash-project/igniter_js), [igniter_css](https://github.com/ash-project/igniter_css) | generators, and reading and changing Elixir, JS and CSS | Used |
| [phx_install](https://github.com/team-alembic/phx_install) | Phoenix added part by part | |
| [spark](https://github.com/ash-project/spark) | every DSL of ours | Used |
| [splode](https://github.com/ash-project/splode) | error classes | Used |
| [crux](https://github.com/ash-project/crux), [simple_sat](https://github.com/ash-project/simple_sat) | logic solving | `crux` comes with `ash` |
| [iterex](https://github.com/ash-project/iterex) | iterators that pause and go on | |

## Jido

**We build on Jido 3**, never on Jido 2. Read `jido.md` first: much of what used to be a package of its own is inside Jido 3 now.

### Inside Jido 3: no package needed

| You need | In [jido](https://github.com/agentjido/jido) 3 | So not |
|---|---|---|
| actions, signals, AI agents and reasoning | the core and `Jido.AI` | `jido_action`, `jido_signal`, `jido_ai` |
| runs that survive a restart | `Jido.Durable` | `jizoku`, `kansoku` |
| storage in Ecto | `Jido.Persistence.Ecto` | `jido_ecto`, `jido_bedrock` |
| flows on Runic | `Jido.Flow` | `jido_runic` |
| behavior trees and statecharts | their built-in plugins | `jido_behaviortree`, `jido_statechart` |
| web search and page reading for agents | `Jido.AI.Browser` | `jido_browser` |
| telemetry and OpenTelemetry | its own guide, `guides/operations/` | `jido_otel` |
| one agent per key in a cluster | on `main`, in the release after 3.0.0-beta.3 | `jido_cluster` |

### On Jido 3

Most are not on Hex in this version, so they are Git dependencies at a pinned commit. A Hex package can't depend on one.

| Library | For | Where Jido 3 is | Our work |
|---|---|---|---|
| [ash_jido](https://github.com/agentjido/ash_jido) | Ash actions as Jido actions | `main`, 3.0.0-beta.1 | it pins its own Jido commit, so ours needs `override: true` |
| [jido_chat](https://github.com/agentjido/jido_chat) | chats, with Slack, Telegram, Discord, Teams, WhatsApp, Signal, GitHub and X inside | `main`, 3.0.0-dev; Hex has 1.x | store rooms and accounts in Ash rows of a site |
| [jido_connect](https://github.com/agentjido/jido_connect) | connectors to outside services | `main`; Jido 2 is on `v2.x` | not on Hex; keys and leases per site |
| [jido_memory](https://github.com/agentjido/jido_memory) | memory of an agent | `main`, 2.0.0; Hex has 1.x | asks for exactly 3.0.0-beta.3; site and permissions are ours to add |
| [jido_harness](https://github.com/agentjido/jido_harness) | run Claude Code, Codex, OpenCode and other coding agents | `main`, 3.0.0-rc.1 | its runs do not survive a restart |
| [jido_realm](https://github.com/agentjido/jido_realm) | files and closed places to run code for an agent | `main`, 0.1.0 | check what each runner really closes off |
| [jido_studio](https://github.com/agentjido/jido_studio) | a page to look into running agents | `main`, 1.0.0 | a tool for developers, not an admin page |

A package asks for a published beta while we may pin a newer commit of Jido. Then it needs an override and a run of its tests and
ours; when it does not compile, look for a branch (`release/v3`, `v3`, or one with `v3` in its name) before you change anything. The
work we do for a package goes upstream as a pull request, and is not kept as a copy here.

### Beside Jido, with no Jido dependency

| Library | For | State |
|---|---|---|
| [req_llm](https://github.com/agentjido/req_llm) | calls to every model provider | comes with Jido 3 |
| [llmdb](https://github.com/agentjido/llmdb) (Hex: `llm_db`) | models, their limits and prices | comes with `req_llm` |
| [tune](https://github.com/agentjido/tune) | scoring and improving prompts; takes the place of `jido_eval` and `jido_evolve` | on Hex |
| [jido_character](https://github.com/agentjido/jido_character) | a persona for a model | on Hex; its Jido 3 work is on branches, so try it first |
| [plumbline](https://github.com/agentjido/plumbline) | quality checks of a package | compare with our shared CI first |
| [term_ui](https://github.com/agentjido/term_ui) | pages in a terminal | 2.0 is a release candidate |
| [skills](https://github.com/agentjido/skills) | skills for coding agents (`jido`, `elixir`) | copied into `.claude/skills` where they are used |

### Do not use

Deprecated, or planned for it by their author: `jido_mcp` (use `ash_ai`), `jido_shell` and `jido_vfs` (use `jido_realm`),
`jido_eval` and `jido_evolve` (use `tune`), `jido_live_dashboard` (nothing takes its place yet), and the packages in the "So not" column
above. The single chat packages (`jido_chat_slack` and the like) are the old line for Jido Chat 1.x.

## Keep it current

Look again when a task needs a piece, and at each bump of Ash or Jido:

```bash
gh repo list mishka-group --visibility public --no-archived --limit 200 --json name,description,pushedAt
gh repo list ash-project --no-archived --limit 200 --json name,description,pushedAt
gh repo list team-alembic --no-archived --limit 200 --json name,description,pushedAt
gh repo list agentjido --no-archived --limit 200 --json name,description,pushedAt
```

Then change the line here, with the new date at the top, and bring the change to
[my-ai-project-setup](https://github.com/shahryarjb/my-ai-project-setup), where this page comes from.
