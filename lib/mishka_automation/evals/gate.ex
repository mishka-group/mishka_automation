# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Gate do
  @moduledoc """
  What a run means for the change that waits for it (#328): open, warn, stop, or not checked. The
  core's is `knowledge.space` (a new embedding space goes live only when its run reaches the bar);
  an extension adds its own on `"automation:eval:gates"` (`MishkaAutomation.Plugins`, the
  `:eval_gates` kind):

      defmodule MyShop.Evals.NewCatalogue do
        use MishkaAutomation.Evals.Gate,
          key: "my_shop.catalogue",
          label: "A new catalogue",
          summary: "A new catalogue is used only when its run passes.",
          subjects: ["my_shop.search"]

        @impl true
        def decide(%{asked_for: %{"catalogue_id" => _id}} = run) do
          case MishkaAutomation.Evals.Gate.at_bar(run) do
            :open -> {:open, "It passed."}
            :stop -> {:stop, "It is under its bar."}
            :not_checked -> {:not_checked, "\#{run.no_result} examples gave no result."}
          end
        end

        def decide(_run), do: :not_mine

        @impl true
        def settle(run, {:open, _why}), do: MyShop.use_catalogue(run.asked_for["catalogue_id"])
        def settle(_run, _said), do: :ok
      end

  `decide/1` says of every run that ended whether a change of this gate waits for it, and what the
  run means for it. Only a run that finished may open one: what a gate says of a run that was
  stopped, that ended because what it tests changed, or that could not run is kept as
  `:not_checked`, with how far it came. A gate that fails is `:not_checked` too. `at_bar/1` reads a
  finished run against its suite's bar and counts what gave no result against it.
  `settle/2` acts on the answer once the run is kept. A node that dies between the two leaves it
  uncalled, so a change that must not wait for ever looks for its run's `gates` itself now and then,
  as the hourly sweep of the embedding spaces does.
  """

  use GuardedStruct, fragments: [MishkaAutomation.Fragments.Plugin]

  @typedoc "What a gate says of a run, with one sentence."
  @type said :: {:open | :warn | :stop | :not_checked, String.t()}

  guardedstruct do
    field :subjects, list(String.t()),
      default: [],
      derives: "validate(list)",
      doc: "The keys of the subjects whose runs it reads; every subject when empty."

    callback :decide, [run :: struct()], said() | :not_mine,
      doc:
        "What `run`, which ended, means for its change; `:not_mine` when no change of this gate waits."

    callback :settle, [run :: struct(), said :: said()], term(),
      doc: "Lets the change go on or holds it, once the run is kept.",
      optional: true
  end

  @doc """
  How `run`, which finished, stands at its bar, sure of it: `:open` when it reaches the bar even if
  every example with no result had failed, `:stop` when it is under it even if they had all
  passed, and `:not_checked` when they could decide it. The examples a cap left out count as ones
  with no result.
  """
  @spec at_bar(struct()) :: :open | :stop | :not_checked
  def at_bar(%{left_out: left} = run) when left > 0,
    do: at_bar(%{run | cases: run.cases + left, no_result: run.no_result + left, left_out: 0})

  def at_bar(%{cases: cases, passing: passing, no_result: no_result, bar: bar}) do
    cond do
      cases == 0 or no_result == cases -> :not_checked
      passing * 100 >= bar * cases -> :open
      (passing + no_result) * 100 < bar * cases -> :stop
      true -> :not_checked
    end
  end
end
