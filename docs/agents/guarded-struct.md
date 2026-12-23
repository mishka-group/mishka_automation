# guarded_struct: how Mishka Automation shapes data

Every struct and every map-shaped value in this repo is a guarded_struct, inside an Ash resource or
outside it. Never write `defstruct`, a hand-made `new/1`, or several small modules for one shape.
Read this page before you declare data; read the package's own rules before you use a feature.

## Where the truth is

- The package's usage rules: `deps/guarded_struct/usage-rules.md` and `usage-rules/*.md` (local
  checkout: `../guarded_struct/usage-rules/`). One file per topic: `dsl`, `derive`, `conditional`,
  `core-keys`, `validators`, `ash`, `api`, `errors`, `extensions`.
- The runnable walkthrough: `../guarded_struct/guidance/guarded-struct.livemd`.
- Docs: https://hexdocs.pm/guarded_struct. Search: `mix usage_rules.search_docs <q> -p guarded_struct`.
- Mishka code that uses it: `mishka_cms_core/lib/mishka_cms_core/runtime/resources/page.ex` (in a
  resource, `auto_wire true`), `mishka_cms_core/lib/mishka_cms_core/sidebar.ex` and
  `ui_kit/contract.ex` (standalone).

## Pick the feature from the shape

| The data | Use | Not |
|---|---|---|
| A flat record with rules | `field` with `derives:` | `defstruct` + a `validate/1` |
| A record inside a record | `sub_field :x, struct() do … end` | a second module by hand |
| A list of records | `sub_field :xs, list(struct()), structs: true do … end` | `Enum.map` over a hand-made `new/1` |
| A shape already defined elsewhere | `field :x, struct(), struct: Mod` / `structs: Mod` | copying its fields |
| One key, several possible shapes (a step's settings by step type) | `conditional_field` with a `validator:` per child, `hint:` on each | `case` on a type key |
| Input that must not reach the struct (a confirmation) | `virtual_field` + `main_validator` | dropping it by hand later |
| Free-form, attacker-controlled maps (webhook payload, metadata) | `dynamic_field` (keys never become atoms) | `field :x, :map` |
| A value set by the system (id, slug, timestamps) | `auto: {Mod, :fun}` | setting it in the caller |
| A value copied from elsewhere in the input (site, actor) | `from: "root::site_id"` | copying it in the caller |
| A field allowed only with another one | `on: "path"`, or `domain: "!role=String[admin]"` to compare | an `if` in a validator |
| Unknown keys must be refused | `authorized_fields: true` on the section or the `sub_field` | `Map.take` |
| Rules across fields | `main_validator: {Mod, :fun}` | a check after `builder/1` |
| A rule used in many places | a derive extension (`use GuardedStruct.Derive.Extension`) | a copied validator |
| A map attribute of an Ash resource | `extensions: [GuardedStruct.AshResource]`, `guardedstruct do auto_wire true … end` | a custom Ash change |

## One shape, nested: not four modules

A workflow step as data. One declaration builds the step, its retry policy, its list of branches and
its settings, whose shape depends on the step type:

```elixir
defmodule MishkaAutomation.Graph.Step do
  use GuardedStruct

  guardedstruct authorized_fields: true do
    field :id, :string, auto: {Ecto.UUID, :generate}
    field :site_id, :string, from: "root::site_id", enforce: true

    field :type, :string,
      enforce: true,
      derives: "sanitize(trim, downcase) validate(enum=String[http::cms_action::ai::human])"

    field :name, :string, derives: "sanitize(trim, squish) validate(string, not_empty, max_len=120)"

    sub_field :retry, struct(), authorized_fields: true do
      field :max_attempts, :integer, default: 3, derives: "validate(integer, min_len=1, max_len=10)"
      field :backoff_ms, :integer, default: 1_000, derives: "validate(integer)"
    end

    sub_field :branches, list(struct()), structs: true do
      field :to, :string, enforce: true, derives: "validate(string, not_empty)"
      field :when, :string, derives: "sanitize(trim) validate(optional=[string, max_len=500])"
    end

    conditional_field :settings, any(), priority: true do
      field :settings, struct(), struct: MishkaAutomation.Steps.HttpSettings,
        validator: {MishkaAutomation.Graph.Checks, :http_settings}, hint: "http"

      field :settings, struct(), struct: MishkaAutomation.Steps.HumanSettings,
        validator: {MishkaAutomation.Graph.Checks, :human_settings}, hint: "human"
    end

    dynamic_field :metadata
  end
end
```

`builder/1` returns `{:ok, %Step{retry: %Step.Retry{}, branches: [%Step.Branches{}], …}}` or
`{:error, [%{field:, action:, message:}]}`. The submodules (`Step.Retry`, `Step.Branches`) are
generated; their types are linked in `t()`. Check every op above against `usage-rules/derive.md`
before copying: the example shows the shape, not a tested contract.

## The workflow definition: one shape, one way in

The whole workflow (what the Builder page edits and what a version freezes) is **one** guarded
shape, `MishkaAutomation.Workflow.Definition`, nested to the bottom:

```text
Definition
├── meta          sub_field: name, description, tags, owner
├── trigger       conditional_field by type: manual · schedule · cms_event · webhook · chat
├── inputs        sub_field list: name, type, required, default
├── steps         list of Graph.Step (above): id, type, name, retry, timeout,
│                 settings (conditional_field by step type), branches
├── edges         sub_field list: from, to, when
├── limits        sub_field: max_run_time, max_cost, max_steps, autonomy level
└── metadata      dynamic_field
```

- **One way in.** The Builder, a template, an import file, the assistant, an MCP tool and a test
  all make it only through `Definition.builder/1`. No page or tool assembles a definition by hand,
  so the same field rules and the same error list apply everywhere.
- **The Builder shows its errors.** `{:error, [%{field:, message:}]}` maps to the field on the
  Builder page; the page never re-checks with its own rules.
- **Graph rules live in the shape too**: every edge points at a step that exists, step ids are
  unique, a `human` step has who-answers and a timeout. They are `main_validator` checks of the
  Definition, not checks in the engine or the LiveView.
- **Each step type brings its own settings module** (`MishkaAutomation.StepType`, `settings:`),
  and the Definition builds a step's settings with the module its type names. Not a
  `conditional_field`: step types are plugins an extension adds at runtime
  (`automation:step_types`), so the list cannot be fixed at compile time. The same settings
  module is the step's form and its MCP input.
- **The engine reads only a built Definition.** A version row stores the built map; the run starts
  from that frozen version.
- **Tests:** one builder test per step type and trigger type, the graph rules, and a round trip
  (build, store, load, build again, equal).

### Admin-defined shapes: schemas as data (owner, 2026-11-30)

An admin can make their own shapes in the admin: a workflow's inputs, a custom trigger payload,
a form a human step asks, a custom step type's settings. These cannot be compiled modules, so a
shape made in the admin is **data that guarded_struct checks at runtime**:

- **`Schema` (a guarded_struct module) describes one admin-made shape**: a list of `FieldSpec`
  (name, type, required, default, label, help, a list of options, nested `FieldSpec`s for a
  group or a list) and a `derives` string built from the ops the form offers.
- **The schema of a schema is compiled**, so what an admin saves is itself checked by
  `Schema.builder/1`: names are unique and safe, types come from a fixed list, and every `derives`
  string parses (`GuardedStruct.Validate.run/2` returns `:bad_parameters` for a bad one and never
  raises). Ops come from a list the form offers, never free text.
- **Values are checked at runtime** by walking the saved `Schema`: each field with
  `GuardedStruct.Validate.run(derives, value)`, nested groups and lists recursively, with errors
  in guarded_struct's shape (`%{field:, action:, message:}`) so the form shows them on the field.
- **Where it sits in a compiled shape**: the slot is a `dynamic_field` (keys kept as given) next
  to the id of the `Schema` version it follows. A `Definition` stores the `Schema` it uses for its
  inputs, so a version freezes both.
- **Never `Code.eval_*`, `Module.create` or atoms from admin input.** Field names stay strings.
- One component renders any `Schema` as a form (the same one for workflow inputs, a human step's
  question and a custom step type), so a new admin shape needs no new code.

Built (2026-11-30): `MishkaAutomation.Workflow.Definition` (with `Trigger`, `Step`, `Edge`,
`Definition.Meta`, `Definition.Limits`) and `MishkaAutomation.Schema`, `Schema.Field`, `Schema.Option`
(`lib/mishka_automation/schema*`). The rules an admin picks are numbers and choices (`min`, `max`,
`format`, `options`); `Schema.derives/1` turns them into the `derives` string, so no admin text is
ever parsed as one. `url` is checked by `cast/2` itself, because guarded_struct's `url` op asks DNS.

## A page a plugin describes: one shape

`MishkaAutomation.Channels.Platform.Guide` is every word, step and field of the connect page of a chat
platform. A list `sub_field` in it says `structs: true, default: []`: without the default a missing list
is `nil`, and the page would have to ask each time.

## A main_validator sees the input, not the struct

Found while building `Schema` (guarded_struct 0.1.11, `runtime.ex` `build_prepared/2`):

- It runs **before** the fields' `derives`, on the values as given: a `type` of `" STRING "` is not
  trimmed or downcased yet. Clean what you compare inside the validator.
- It gets **only the keys the input has**: a missing key is not there with its default. Read with
  `Map.get(attrs, key)`, never `%{attrs | key: …}` or a pattern on the key.
- It gets `sub_field` and `structs:` data as they were given, not built, and a `sub_field` with `default: %{}` is
  built only when the key was sent; when it is missing the struct holds the raw `%{}`. So a part
  that must always be built (a workflow's `meta` and `limits`, a step's `retry`) is a plain
  `map()` field the main validator builds with its own module (`Definition.part/3`).
- When a rule needs the built children
  (unique names across a list), make the slot a plain `list()` field and build each item in the
  main validator with the child module's `builder/1`, as `Schema.Field.build_list/1` does.
- Inside an Ash resource's `guardedstruct` every nested builder returns a **plain map**, the
  `struct:` module's own included, and so does any builder its main validator calls. Match on
  maps (`%{form: nil}`), never on the struct (`%Human{form: nil}`), in code a shape's rules run,
  so the shape works in a resource and on its own. `Version.definition` relies on this.
- Declare a field's type as a type, `String.t()` or `boolean()`, not `:string`: the second argument
  is the typespec, and `:string` makes it the atom, which Dialyzer then reports.

## Inside an Ash resource

```elixir
use Ash.Resource, domain: MishkaAutomation.Domain, extensions: [GuardedStruct.AshResource]

guardedstruct do
  auto_wire true
  field :name, :string, derives: "sanitize(trim) validate(string, not_empty, max_len=200)"
end
```

`auto_wire true` adds `GuardedStruct.AshResource.Change`; plain values keep update actions atomic.
Write `derives:` on the field (the `@derives` decorator is for `use GuardedStruct` only). A map
attribute that holds a nested shape points at a standalone guarded module (`struct:`), so one
declaration serves the resource, a step's settings form and an MCP tool's input.

## Rules

1. Sanitize, then validate, in `derives:`; never in the caller, a LiveView or a controller.
2. Nest with `sub_field` / `structs: true` / `conditional_field`; split into its own module only
   when another shape reuses it, then point at it with `struct:` / `structs:`.
3. Every input from outside (webhook, chat, MCP, model output) passes `authorized_fields: true` and
   `dynamic_field` for its free-form part.
4. Errors stay in guarded_struct's shape (`{:error, [error_map]}`); show them with their `field`.
5. A rule needed twice becomes a derive extension, not a copied `validator:`.
6. `Module.builder/1` is the only way to make the struct; never `%Module{}` with raw input.
