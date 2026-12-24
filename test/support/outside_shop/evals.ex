# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule OutsideShop.Evals do
  @moduledoc """
  The shop's eval suite, one module a slot (`MishkaAutomation.Evals`): the subject
  `OutsideShop.Evals.Search`, its shipped examples `OutsideShop.Evals.Shipped`, the check
  `OutsideShop.Evals.InStock`, the report `OutsideShop.Evals.Stock` and the gate
  `OutsideShop.Evals.Ranking`. `OutsideShop.Evals.Hooks` adds each to its event.
  """
end

defmodule OutsideShop.Evals.Search do
  @moduledoc "What the shop's suite tests: the words a customer types in, the products found out."

  use MishkaAutomation.Evals.Subject,
    key: "outside_shop.search",
    label: "Shop search",
    summary: "What a customer finds for the words they type.",
    part: :tools,
    work: "searches",
    repeatable: true

  @impl true
  def suite,
    do: %{name: "Shop search", proves: "Search finds a product a customer can buy."}

  @impl true
  def prepare(_suite, asked) do
    ranking = asked["ranking"] || OutsideShop.ranking()
    {:ok, %{state: ranking, version: ranking, about: %{ranking: ranking}}}
  end

  @impl true
  def outcome(example, ranking),
    do: {:ok, %{data: %{products: OutsideShop.search(example.input["words"], ranking)}}}

  @impl true
  def input(%{"words" => words}, _context) when is_binary(words) and words != "",
    do: {:ok, %{"words" => words}}

  def input(_input, _context), do: {:error, "Write what the customer types."}

  @impl true
  def asks(input), do: input["words"]
end

defmodule OutsideShop.Evals.InStock do
  @moduledoc "The check: the first product found can be bought today."

  use MishkaAutomation.Evals.Grader,
    key: "outside_shop.in_stock",
    label: "It is in stock",
    summary: "The first product found can be bought today.",
    settings: OutsideShop.Evals.InStock.Options

  alias MishkaAutomation.Evals.Verdict

  @impl true
  def grade(%{data: %{"products" => []}}, _options, _context),
    do: Verdict.fail("Nothing was found.", evidence: %{found: 0})

  def grade(%{data: %{"products" => [first | _rest]}}, options, _context) do
    opts = [measure: first["stock"], evidence: %{name: first["name"], stock: first["stock"]}]
    sentence = "#{first["name"]} came first, with #{first["stock"]} in stock."

    case first["stock"] >= options.least do
      true -> Verdict.pass(sentence, opts)
      false -> Verdict.fail(sentence, opts)
    end
  end

  def grade(_outcome, _options, _context), do: Verdict.no_result("No list of products came back.")
end

defmodule OutsideShop.Evals.InStock.Options do
  @moduledoc "The options of `OutsideShop.Evals.InStock`: the `least` that must be in stock."

  use GuardedStruct

  guardedstruct do
    field :least, integer(), default: 1, derives: "validate(integer, min_len=1)"
  end
end

defmodule OutsideShop.Evals.Shipped do
  @moduledoc "The examples the shop brings, kept in step at the start of each run."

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

defmodule OutsideShop.Evals.Stock do
  @moduledoc "The report: how many first products can be bought, in all."

  use MishkaAutomation.Evals.Report,
    key: "outside_shop.stock",
    label: "Stock",
    summary: "How much of what comes first can be bought.",
    subjects: ["outside_shop.search"]

  alias MishkaAutomation.Evals.Verdict

  @impl true
  def measure(results, _context) do
    %{stock: Enum.sum_by(results, &((Verdict.deciding(&1.verdicts).measure || 0) |> trunc()))}
  end

  @impl true
  def say(%{"stock" => stock}, _context), do: ["#{stock} of what came first can be bought."]
end

defmodule OutsideShop.Evals.Ranking do
  @moduledoc "The gate: a new ranking goes live only when its run reaches the bar."

  use MishkaAutomation.Evals.Gate,
    key: "outside_shop.ranking",
    label: "A new ranking",
    summary: "A new ranking goes live only when its run reaches the bar.",
    subjects: ["outside_shop.search"]

  alias MishkaAutomation.Evals.Gate

  @impl true
  def decide(%{asked_for: %{"ranking" => ranking}} = run) do
    case Gate.at_bar(run) do
      :open -> {:open, "The ranking by #{ranking} reached the bar."}
      :stop -> {:stop, "The ranking by #{ranking} is under the bar."}
      :not_checked -> {:not_checked, "Too many searches gave no result."}
    end
  end

  def decide(_run), do: :not_mine

  @impl true
  def settle(run, {:open, _why}), do: OutsideShop.go_live(run.asked_for["ranking"])
  def settle(_run, _said), do: :ok
end

defmodule OutsideShop.Evals.Hooks do
  @moduledoc "The hooks that add the shop's parts, one for each event."

  defmodule Subjects do
    @moduledoc "Adds what the shop's suite tests."
    use MishkaInstaller.Event.Hook, event: "automation:eval:subjects", initial: %{priority: 50}

    @impl true
    def call(%{modules: modules} = data),
      do: {:reply, %{data | modules: modules ++ [OutsideShop.Evals.Search]}}
  end

  defmodule Checks do
    @moduledoc "Adds the shop's checks."
    use MishkaInstaller.Event.Hook, event: "automation:checks", initial: %{priority: 50}

    @impl true
    def call(%{modules: modules} = data),
      do:
        {:reply,
         %{data | modules: modules ++ [OutsideShop.Evals.InStock, OutsideShop.Offers.Priced]}}
  end

  defmodule Packs do
    @moduledoc "Adds the shop's pack of checks."
    use MishkaInstaller.Event.Hook, event: "automation:checks:packs", initial: %{priority: 50}

    @impl true
    def call(%{modules: modules} = data),
      do: {:reply, %{data | modules: modules ++ [OutsideShop.Offers]}}
  end

  defmodule Sources do
    @moduledoc "Adds the shop's own examples."
    use MishkaInstaller.Event.Hook, event: "automation:eval:sources", initial: %{priority: 50}

    @impl true
    def call(%{modules: modules} = data),
      do: {:reply, %{data | modules: modules ++ [OutsideShop.Evals.Shipped]}}
  end

  defmodule Reports do
    @moduledoc "Adds the shop's numbers."
    use MishkaInstaller.Event.Hook, event: "automation:eval:reports", initial: %{priority: 50}

    @impl true
    def call(%{modules: modules} = data),
      do: {:reply, %{data | modules: modules ++ [OutsideShop.Evals.Stock]}}
  end

  defmodule Gates do
    @moduledoc "Adds what waits for the shop's runs."
    use MishkaInstaller.Event.Hook, event: "automation:eval:gates", initial: %{priority: 50}

    @impl true
    def call(%{modules: modules} = data),
      do: {:reply, %{data | modules: modules ++ [OutsideShop.Evals.Ranking]}}
  end
end
