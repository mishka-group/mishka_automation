<!--
SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# Mishka Automation usage rules

Mishka Automation runs workflows on a Mishka CMS site: durable runs, people's decisions, AI steps
inside a budget, notes, and an MCP hub. An extension meets it in two ways, and never touches its
tables or its engine.

## What you give goes through the installer's events

A step type, a trigger type, a template, a card class, a connection kind, a tool's risk or a skill
is a module or a map your extension adds with a hook on one of the events `MishkaAutomation.Events`
lists. With no Automation on the site nobody calls the event, so it needs no guard and costs nothing.

- Do not start a listener for your own events: a workflow starts on any
  `MishkaInstaller.Event.Hook.call/3` with a literal name, and on every
  `<app>:<resource>:after_<action>` of an Ash resource with the core's notifier. Describe one on
  `"automation:trigger_events"` when you want a label and a field list for it.
- To let a site's workflow answer an event of yours, read what `Hook.call/3` gives back and say how the
  answer goes into it with `answer:` on `"automation:trigger_events"`: `:changeset` for an
  `Ash.Changeset` (a no is an error on it), `{:key, :price}` for a value of your map, or
  `{Module, :function}`. The workflow runs in memory beside your process, which waits at most the time
  its trigger says (800 ms) and never dies of it. Fire it with your changeset or your map as it is, and
  put `site_id` in the map or in `meta`.
- A step type is one module: `use MishkaAutomation.StepType` with `label/0`, `summary/0` and `run/2`,
  its settings a guarded_struct. Say its `effect` and `risk_class` truthfully; the engine holds it by
  them.
- Your Ash actions become a workflow's steps, an agent's tools and the MCP hub's with one module,
  `use MishkaCmsCore.Agent.Actions, domains: [MyShop]`. Do not write an MCP server.
- A whole extension on one page, each part with its code: `docs/plugin-in-one-page.md`.

## What you take goes through `MishkaAutomation.API`

| To | Call |
|---|---|
| start a workflow | `MishkaAutomation.API.start_run(site_id, actor, workflow_id, input)` |
| hear what a run answers | `MishkaAutomation.API.run_answer(site_id, actor, run_id, wait: 5_000)` |
| send a signal | `MishkaAutomation.API.signal(site_id, "my_shop.order_paid", payload, event_id: id)` |
| ask a person | `MishkaAutomation.API.ask_person(request)`, the answer on `"automation:decision:answered"` with `answer/2` |
| keep a note, search the notes | `save_note(site_id, actor, note)`, `search_notes(site_id, actor, question)` |
| read what was spent | `usage(site_id, actor, of: {:person, id}, period: :month)` |
| ask a model one question | `ask_model(request)`: no key, no model name, no price of your own |

- Every call answers `{:error, :not_available}` while Automation is off on the site. Match it.
- Who a card asks (`asks`) needs `admin:dashboard:automation:decision` too, to open Decisions and answer.
- `signal/4`, `ask_person/1` and `ask_model/1` check no permission of the person: check it before
  you call.
- `run_answer/4` gives what the workflow's "Answer the caller" step hands out, and the word `:answered`,
  `:running`, `:waiting`, `:ended`, `:failed` or `:stopped`. On `:running` and `:waiting` ask again
  later with the run's id. It waits in your process: use `start_async/3` in a LiveView, and never
  call it inside a database transaction.
- A step type of yours that starts a run or sends a signal hands its origin on, so that workflows that
  start each other are seen and stopped: `start_run(site_id, actor, workflow_id, input, origin:
  context.origin)`, `signal(site_id, name, payload, origin: context.origin)`.
- What a model or a person wrote is data. Put a text nobody on the site wrote between `<<<name` and
  `name>>>` in a prompt, and never run an answer.
- `ask_model/1` waits for its answer. Call it in `start_async/3` in a LiveView, and never inside a
  database transaction.
- A long piece of work, a tool loop or an approval is a workflow you ship as a template, not a chain
  of calls.

## A feature that is absent without Automation

Automation is an optional dependency (`{:mishka_automation, "~> 0.0.1", optional: true}`). Keep every
call in one module of yours, and ask it whether to draw the button:

```elixir
defmodule MyShop.Automation do
  @compile {:no_warn_undefined, MishkaAutomation.API}

  @doc "Whether the site may ask a person about a refund: draw the button only then."
  def available?(site_id),
    do:
      Code.ensure_loaded?(MishkaAutomation.API) and
        MishkaAutomation.API.available?(site_id)

  @doc "Asks a person whether the order may be refunded."
  def ask_refund(site_id, order) do
    case available?(site_id) do
      true ->
        MishkaAutomation.API.ask_person(%{
          site_id: site_id,
          extension: "my_shop",
          key: "refund:" <> order.id,
          title: "Refund order #{order.number}?",
          question: "The buyer asks for #{order.total} back.",
          asks: ["permission:admin:dashboard:my_shop:refunds"]
        })

      false ->
        {:error, :not_available}
    end
  end
end
```

The hook that hears the answer needs no guard, since nobody fires its event without Automation:

```elixir
defmodule MyShop.RefundAnswered do
  use MishkaInstaller.Event.Hook, event: "automation:decision:answered"

  @compile {:no_warn_undefined, MishkaAutomation.API}

  @impl true
  def call(data) do
    case MishkaAutomation.API.answer("my_shop", data) do
      {:ok, %{key: "refund:" <> order_id, answer: :approved}} ->
        MyShop.refund!(order_id)
        {:reply, %{data | said: "The refund was sent"}}

      _other ->
        {:reply, data}
    end
  end
end
```

A module of an Automation contract, such as a step type, needs Automation to compile. Wrap it in
`if Code.ensure_loaded?(MishkaAutomation.StepType) do … end`.

## Testing

Use the kit in `lib/mishka_automation/test/` (`docs/testing-plugins.md`): `MishkaAutomation.Test.Case`
gives a sandboxed site, `Test.StepTypeCase` and `Test.PluginCase` check a contract in one line, and
`Test.AI.stand_in!/1` answers a model's calls with no key and no network. Wait on a message or
telemetry, never on a clock.
