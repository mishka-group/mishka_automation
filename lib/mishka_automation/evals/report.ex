# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Report do
  @moduledoc """
  What is said of a run as a whole (#328): numbers made from its results once it ended, and the
  sentence a page shows of them. The core's are `range`
  (`MishkaAutomation.Evals.Report.Range`: "27 of 30 passed. On similar work expect between 74 and 97 in
  100.") and `comparison` (`MishkaAutomation.Evals.Report.Comparison`); Knowledge adds how high its
  notes came. An extension adds its own on `"automation:eval:reports"`
  (`MishkaAutomation.Plugins`, the `:eval_reports` kind):

      defmodule MyShop.Evals.Stock do
        use MishkaAutomation.Evals.Report,
          key: "my_shop.stock",
          label: "Stock",
          summary: "How many first hits can be bought.",
          subjects: ["my_shop.search"]

        @impl true
        def measure(results, _context),
          do: %{first_in_stock: Enum.count(results, &(&1.state == :pass))}

        @impl true
        def say(%{"first_in_stock" => count}, _context), do: ["\#{count} first hits are in stock."]
      end

  `measure/2` is handed the run's results, each a `MishkaAutomation.EvalResult` with its state,
  its change and its verdicts, and what it answers is kept on the run under the report's key.
  `say/2` reads that map with text keys when a page opens, so the words follow the reader's
  language; the numbers are never worked out twice.
  """

  use GuardedStruct, fragments: [MishkaAutomation.Fragments.Plugin]

  guardedstruct do
    field :subjects, list(String.t()),
      default: [],
      derives: "validate(list)",
      doc: "The keys of the subjects it reports on; every subject when empty."

    callback :measure, [results :: [struct()], context :: map()], map(),
      doc:
        "The numbers of a run's results, `%{}` when it has none to keep; `context` has the `run`, with its counts, and its `suite`."

    callback :say, [kept :: map(), context :: map()], [String.t()],
      doc:
        "The sentences a page shows of the numbers it kept; `context` has the `run` and its `suite`.",
      optional: true
  end
end
