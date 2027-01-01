# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Source do
  @moduledoc """
  Where a suite's examples come from besides the people who write them (#328). The core's is
  `knowledge.shipped`, the questions extensions ship for Knowledge's suite; an extension adds its
  own on `"automation:eval:sources"` (`MishkaAutomation.Plugins`, the `:eval_sources` kind):

      defmodule MyShop.Evals.Shipped do
        use MishkaAutomation.Evals.Source,
          key: "my_shop.shipped",
          label: "The shop's own examples",
          summary: "Searches the shop must answer.",
          subjects: ["my_shop.search"]

        @impl true
        def offer(_suite) do
          {:ok,
           [%{name: "red shoes", input: %{"words" => "red shoes"},
              expect: [%{check: "my_shop.in_stock", options: %{least: 1}}]}]}
        end
      end

  A source may also offer runs a person has to read first (`candidates/1`, #331): the core's
  `workflow.runs`, `workflow.answers` and `workflow.repairs`. Each names a run and copies nothing; it waits as a
  `MishkaAutomation.EvalCandidate` until a person says what it is
  (`MishkaAutomation.Evals.Candidates`):

        @impl true
        def candidates(suite), do: {:ok, [%{run_id: "0198...", why: :run}]}

  At the start of each run the suite's examples are kept in step with what each of its sources
  offers (`MishkaAutomation.Evals.Shipped`): a new one is added, a changed one changed, one no
  longer offered removed. A person may hold one back, never change it, and an example a person
  wrote keeps its name.
  """

  use GuardedStruct, fragments: [MishkaAutomation.Fragments.Plugin]

  guardedstruct do
    field :subjects, list(String.t()),
      default: [],
      derives: "validate(list)",
      doc: "The keys of the subjects it has examples for; every subject when empty."

    callback :offer, [suite :: struct()], {:ok, [map()]} | :keep,
      doc:
        "The examples of `suite`, each the fields of `MishkaAutomation.Evals.Example`, or `:keep` when it cannot say now and those kept stay.",
      optional: true

    callback :candidates, [suite :: struct()], {:ok, [map()]},
      doc:
        "The runs a person may read for `suite`: `%{run_id:, why:}` each, with `card_id:` and `lesson:` for one a card's answer made.",
      optional: true
  end
end
