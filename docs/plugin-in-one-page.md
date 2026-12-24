# An extension for Automation, on one page

You write one module a part, and a hook that adds it to its event. Nothing of Automation changes
for it, and with no Automation on the site nobody calls the hook. Each snippet is the code of
`OutsideShop`, a small extension in this repository (`test/support/outside_shop/`, its tests in
`test/outside_shop/`).

| To add | Write | Prove it with |
|---|---|---|
| something workflows and agents can do | an Ash action, and one module that names its domain | `Test.HubToolCase` |
| a kind of step | `MishkaAutomation.StepType` | `Test.StepTypeCase` |
| a ready workflow | `MishkaAutomation.Template` | `Test.PluginCase` |
| proof that it still works | examples for an eval suite | `Test.Evals` |
| a block on the Overview | a function component | your page test |
| one answer of a model | `MishkaAutomation.API.ask_model/1` | `Test.AI.stand_in!/1` |

## An action

Every action of your domain becomes a step of a workflow, a tool of an agent and a tool of the MCP
hub, with the policies of your resource. `skip:` keeps one out with its reason.

```elixir
defmodule OutsideShop.Product.Actions do
  use MishkaCmsCore.Agent.Actions,
    domains: [OutsideShop.Catalogue],
    prefix: "shop",
    group: "content"
end
```

The action `:restock` of `OutsideShop.Product` is now the tool `shop:product:restock`. A read runs at
once; a change asks a person first until the site sets it to run without asking.

## A step type

Say its `effect` truthfully: the engine asks a person or holds the step by it.

```elixir
defmodule OutsideShop.Warehouse.Send do
  use MishkaAutomation.StepType,
    key: "outside_shop.send",
    label: "Send a parcel",
    summary: "The warehouse sends the order.",
    kind: :tool,
    effect: :outside,
    repeat: :keyed,
    memory: true,
    outcomes: ["ok"]

  @impl Jido.Action
  def run(_params, _context), do: {:ok, %{outcome: "ok", output: %{"sent" => true}}}
end
```

The hook that adds it, as every hook below:

```elixir
  defmodule Steps do
    use MishkaInstaller.Event.Hook, event: "automation:step_types", initial: %{priority: 50}

    @impl true
    def call(%{modules: modules} = data),
      do: {:reply, %{data | modules: modules ++ [OutsideShop.Warehouse.Send]}}
  end
```

## A template

A template is a draft made from a few answers. The one step of this one calls the action above, and
the person the template asked for says yes to it first.

```elixir
defmodule OutsideShop.Templates.Restock do
  use MishkaAutomation.Template,
    key: "outside_shop.restock",
    label: "Restock after one approval",
    summary: "A person says yes, then the product's stock goes up.",
  @impl true
  def draft(answers) do
          "type" => "cms.tool_call",
          "settings" => %{
            "tool" => "shop:product:restock",
            "args" => %{"id" => "{{input.product}}", "by" => answers.by},
            "answered_by" => [answers.approver]
```

Its hook is on `"automation:templates"`.

## Eval cases

Examples with known answers say, before a person finds out, whether your part still does its work.

```elixir
defmodule OutsideShop.Evals.Shipped do
  use MishkaAutomation.Evals.Source,
    key: "outside_shop.shipped",
    label: "The shop's own examples",
    summary: "Searches the shop must answer.",
    subjects: ["outside_shop.search"]

  @impl true
  def offer(_suite) do
    {:ok,
     for words <- ["red shoes", "raincoat", "leather"] do
       %{
         name: words,
         input: %{"words" => words},
         expect: [%{check: "outside_shop.in_stock"}],
         reference: %{"products" => [%{"name" => words, "stock" => 3}]}
       }
     end}
  end
end
```

`reference` is a good answer, which proves the checks (`Test.Evals.assert_baselines/2`). Its hook is on
`"automation:eval:sources"`. The subject and the check are in
[evals-plugins.md](evals-plugins.md).

## A block on the Overview

```elixir
defmodule OutsideShop.Blocks do
  @impl true
  def call(%{page: "automation.overview", kind: :panel, parts: parts} = data) do
    block = %{key: "outside_shop.stock", label: "Stock", order: 10, render: {__MODULE__, :stock}}
    {:reply, %{data | parts: parts ++ [block]}}
  end

  def call(data), do: {:reply, data}
```

`stock/1` is a function component; `@context.site_id` is the reader's site, nil for a master on All
sites. It is drawn with the page, so it does not read the database.

## One question to a model

`OutsideShop.Tags` is a guarded_struct of texts, whole numbers and yes-or-no fields, whose only rules
are the type and a text's `min_len`. A hook on `"automation:step_types"` offers it as a `shape`. You name no key, no model and no price: the site's
are used, inside its budget. Check yourself that the person may ask, and call it in `start_async/3`
in a LiveView.

```elixir
defmodule OutsideShop.Tagging do
  @compile {:no_warn_undefined, MishkaAutomation.API}

  def available?(site_id),
    do: Code.ensure_loaded?(MishkaAutomation.API) and MishkaAutomation.API.available?(site_id)

  def tag(site_id, actor, product) do
    case available?(site_id) do
      true ->
        MishkaAutomation.API.ask_model(%{
          site_id: site_id,
          actor: actor,
          job: "outside_shop.tag",
          values: %{name: product.name},
          schema: OutsideShop.Tags
        })

      false ->
        {:error, :not_available}
```

It answers `{:ok, %{answer: %{"kind" => "hat"}}}`, or `{:error, sentence}` such as a budget that is
reached. Without Automation, or where it is off, `available?/1` is false: draw no button.

## Next

Every event and what it is handed: [testing-plugins.md](testing-plugins.md). The hub:
[hub-plugins.md](hub-plugins.md). What a coding agent reads: [usage-rules.md](../usage-rules.md).
