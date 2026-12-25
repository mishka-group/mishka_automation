# The map: our repos, and where a file goes

Two questions: **which repo** holds the thing, and **which folder** of this one. Read it before you add a file, a folder or a
dependency, and before you write something another repo may have already.

## The repos

All on `https://github.com/mishka-group/<name>`. To read one: a sibling checkout (`../<name>`) first, then `deps/<name>`, then GitHub.

| Repo | What it is for | Go there when |
|---|---|---|
| **The CMS** | | |
| `mishka_cms` | the Phoenix app that people run: config, installed extensions, demo image, the shared CI workflows | wiring an extension in, CI |
| `mishka_cms_core` | the engine: sites (tenants), accounts, permissions, settings, runtime pages and components, translations, mail, notifications, jobs | anything every extension needs; the reference for patterns |
| `mishka_cms_builder` | the visual editor of pages, layouts and components | the canvas, its panels, drag and drop |
| **Extensions of the CMS** | | |
| `mishka_blog` | posts, bloggers, comments, ratings, feeds | the reference for an extension |
| `mishka_document` | versioned docs in many languages, with reviews | the reference for an extension |
| `mishka_automation` | workflows, AI models and agents, MCP, channels, knowledge | anything with AI: other extensions ask it |
| `mishka_commerce` | the shop: products, stock, carts, orders | selling; still being built |
| `mishka_cms_migration` | brings a WordPress site into the CMS | imports from another system |
| `mishka_cms_auth_google`, `_github`, `_slack`, `_discord` | one sign-in provider each, as a plugin | the smallest real examples of a plugin |
| **Libraries, usable without the CMS** | | |
| `mishka_installer` | plugins, events and hooks | an extension point |
| `mishka_gervaz` | admin tables and forms as a DSL on Ash resources | a table, a form, a field type, an error a person sees |
| `guarded_struct` | structs with validation, sanitizing and nesting | the shape of an input, an option or an answer |
| `mishka_pay` | payments: Stripe, PayPal, more as plugins | any payment; the model for a package's `mix ci`, `AGENTS.md` and test kit |
| `mishka_slug` | slugs that keep the script of the language | an address made from a title |
| `mishka_chelekom` | UI components for Phoenix and LiveView | a component; also how we write Igniter tasks |

Private repos are not listed here, since this page may stand in a public one.

### Who depends on whom

```
guarded_struct
  ├─ mishka_installer ── mishka_pay
  ├─ mishka_slug
  └─ mishka_chelekom
mishka_gervaz

mishka_cms_core          uses installer, guarded_struct, gervaz, slug; so do most extensions
  ├─ mishka_cms_builder
  ├─ mishka_cms_auth_*
  └─ the extensions      blog, document, automation, migration; commerce also uses pay
        └─ mishka_cms    the host; ships with the builder, blog, document and the sign-ins
```

A dependency points up in this tree, never down: the core knows no extension, and a library knows no CMS. What two extensions
share goes into the core or a library. One extension reaches another as an optional dependency only: through its events, or with
modules that are compiled only when the other one is there. Such optional ones today: automation knows the builder, migration the blog.

## This project

```
mishka_automation/
├── AGENTS.md  REVIEW.md         the rules, read first; what a reviewer reports. CLAUDE.md, GEMINI.md, .cursorrules only point to AGENTS.md
├── GLOSSARY.md  FRICTION.md  TODO.md    one word for one idea; what an agent had to guess; the known gaps
├── usage-rules.md               for who builds on this package; ships with it
├── lib/
│   ├── mishka_automation.ex     the Ash domain and its code interfaces
│   ├── mishka_automation/       what it does, no web
│   │   ├── application.ex, provision.ex, repo.ex, plugins.ex, events.ex, topics.ex
│   │   ├── resources/           every resource, with __changes/, __validations/ and the like beside it
│   │   ├── engine/              how a run goes from piece to piece
│   │   ├── hooks/               the hooks on installer events: ours, and those that join other pages
│   │   ├── step_type/, trigger_type/, connection_kind/, channel/ and the like, each with a <kind>.ex: a kind of plugin
│   │   ├── ai/, hub/, knowledge/, decisions/, evals/, coding/, bots/, people/, trust/ and the like: one folder for each area's other code
│   │   ├── __helpers/, __fragments/     code several parts use; pieces of resources
│   │   ├── test/                the test kit plugin authors use
│   │   └── dev/                 the generator, seeds and samples
│   └── mishka_automation_web/   what is seen; may call the part above, never the other way: one folder for each page or area,
│                                with routes.ex, sidebar_menu.ex, ui_adapter.ex, templates/ and field_types/ beside them
├── runner/                      an app of its own: the machine that runs scripts and coding agents
├── test/                        the same paths as lib/; support/, scenarios/, fixtures/
├── develop/mishka_automation_design/    the HTML design the pages are built from
├── documentation/               the DSL cheat sheets, made by a task
├── scripts/                     a check of the MCP hub with a real agent
├── docs/                        INDEX.md first; agents/, principles/, adr/, handoffs/, artifacts/, and a page for each area
├── .claude/
│   ├── skills/                  the steps of a job
│   ├── hooks/                   stops commands that lose work
│   └── settings.json            what an agent may do
├── .github/  .githooks/         CI, thin callers of the shared workflows; the check before a commit, the notes before a push
└── LICENSES/  REUSE.toml        the licence of each file
```

### Resources: two layouts, both agreed

| | Everything in one place | One folder per area |
|---|---|---|
| Who | `mishka_blog`, `mishka_document` | `mishka_commerce` |
| Resources | `resources/<resource>.ex`, with `resources/__changes/` and the like | `<area>/<resource>.ex`, with `<area>/__changes/` and the like |
| Hooks | `plugins/`, since these repos have no plugin kinds of their own | `hooks/` for all, `<area>/hooks/` for one area |
| Domain, routes, menu | one file each | each area has `area.ex`, and the shared files only fold them |
| Choose it when | a few resources, one builder | many areas, several builders at once; the reason is in the decision "one folder per area" |

`mishka_automation` stands between them: a large `resources/`, and a folder for each area's other code. Keep to the layout the repo has.

## Pages a visitor sees: the runtime

They are rows of the site and not files, so its owner can edit them. The core keeps them in `runtime/`:

| Folder of core's `runtime/` | Holds |
|---|---|
| `resources/` | the rows: pages, layouts, components, translations, UI kits, media, sites, settings |
| `compilers/`, `handlers/` | make modules of those rows, install and upgrade kits |
| `states/` | the caches each visit reads |

The host shows them with one LiveView, `MishkaCmsWeb.RuntimeLive`. What an extension gives:

1. **Blocks**: the UI kit in `priv`.
2. **Starting pages**: a list in `provision.ex`. An admin's "set up" writes only what the site is missing and updates nothing.
3. **What a page reads**: a hook on `runtime:page:source`.
4. **Words**: English, registered as the site's translations.

The rules for them: rules 30 and 33 of [AGENTS.md](../AGENTS.md).

## Where does it go?

| You have | It goes to |
|---|---|
| a rule about data | the resource, as a validation, a change or a policy |
| code one part uses | that part's `__` folder |
| code two parts use | the closest folder that holds both; the table of helpers has the details |
| an admin page | `live/admin/dashboard/<page>/`, its route and its menu entry |
| something a visitor sees | a component of the UI kit under `priv` (tree above), never a LiveView or a page route; a route only for an action: a form `POST`, a return from a payment |
| a point where others may join in | an event: its name in `events.ex`, its line in `usage-rules/events.md` |
| a rule for agents | the page of its topic; one line in `AGENTS.md` only when every task needs it |
| a reason somebody will ask for | a decision in `adr/` |

How a folder with `__` names its module, the rules for helpers, and the trees of the core, the builder and the host: the
`mishka-code-design` skill, `references/structure.md`.
