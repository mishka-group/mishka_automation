# Generators, macros and DSLs

Hard rules 12, 15 and 16 in detail. Read it before you add a dependency, a resource, a mix task, a
macro or a DSL. Current (2026-12-22).

## Which task

- a project: `mix igniter.new <name>` (Phoenix: `mix igniter.new <name> --with phx.new`);
- a dependency: `mix igniter.install <package>` (it runs the package's own installer);
- Ash: `mix ash.gen.domain` and `mix ash.gen.resource` (Igniter tasks), then
  `mix ash.codegen <name>` for migrations and snapshots;
- a new mix task of our own: `mix igniter.gen.task`.

Edit what the task wrote; never write a migration or a snapshot yourself. Run with `--dry-run` first
when the change is large.

## Before writing Igniter code

**Before writing any Igniter code** (our own task, an installer, a generator), read how
Mishka Chelekom does it: its mix tasks are the best source to learn Igniter from
(`mishka_chelekom/lib/mix/tasks/`: `mishka_chelekom.install.ex`, `mishka.ui.gen.component.ex`,
`mishka.ui.add.ex`, `mishka.assets.install.ex`, and the rest; repo
https://github.com/mishka-group/mishka_chelekom), with its docs (`README.md`, `usage-rules.md`,
https://hexdocs.pm/mishka_chelekom) and the Igniter docs (https://igniter.hexdocs.pm/readme.html).

## A macro

A DSL, a `use` that writes code or any `defmacro` that declares something is built with Spark
(`Spark.Dsl`, `Spark.Dsl.Extension`: sections, entities, transformers, verifiers, an `Info` module),
never as a hand-written macro. When it configures a resource or a domain, make it an Ash extension
(`extensions: [...]`), as `GuardedStruct.AshResource` and `MishkaGervaz.Resource` are. Plain
`defmacro` stays only where Spark has no place (an `ExUnit.CaseTemplate`, a one-line guard).

## A change to a DSL

This repo defines one, `MishkaAutomation.Hub.AgentRules`. Before the commit:

1. `mix spark.formatter`: the `locals_without_parens` in `.formatter.exs`.
2. `mix spark.cheat_sheets`: the cheat sheets in `documentation/dsls/`.
3. `mix spark.replace_doc_links`, then `mix format`.

Commit what they change; `mix ci` runs the first two with `--check`. The extension list stands in the
aliases of `mix.exs`, in the two tasks and in `ci`: a new DSL is added there.

## Usage rules of a library

Read `deps/<package>/usage-rules.md` and its `usage-rules/` folder before using the library. This repo
keeps no generated list of them: it does not depend on `usage_rules` yet. When it is added (dev only,
newest release, a `usage_rules:` entry in `project/0` as in the host's `mix.exs`), the list goes to
a page of its own in this folder, `usage-rules.md`, never into `AGENTS.md`, which every session loads: set `file:` to it,
run `mix usage_rules.sync --yes`, check that its links resolve from there and that no package is
listed twice, and leave one pointer in `AGENTS.md`. Until then `mix usage_rules.search_docs` runs in
the CMS host, which has it.
