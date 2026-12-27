# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.StepRunSpend do
  @moduledoc """
  What one try of a step spent (#266), for `MishkaAutomation.StepRun`: the sum of the usage rows
  it wrote (`MishkaAutomation.Usage`, by `step_run_id`), as aggregates the page of a run loads in
  the query that reads its step runs. The relationship names the run too, so the rows are found
  on the usage's `run_id` index.
  """

  use Spark.Dsl.Fragment, of: Ash.Resource

  relationships do
    has_many :usages, MishkaAutomation.Usage do
      filter expr(run_id == parent(run_id))
      description "The calls this try made."
    end
  end

  calculations do
    calculate :agent_told_no_cost?,
              :boolean,
              expr(
                exists(
                  MishkaAutomation.CodingTask,
                  run_id == parent(run_id) and step_id == parent(step_id) and
                    not is_nil(claimed_at) and cost == 0
                )
              ) do
      description "A coding agent worked for it and told no cost, which is not the same as none."
    end
  end

  aggregates do
    sum :cost, :usages, :cost do
      default Decimal.new(0)
      multitenancy :bypass
      authorize? false

      description "What its calls cost, in US dollars; a call whose model has no known price adds nothing."
    end

    count :model_calls, :usages do
      filter expr(kind == :model)
      multitenancy :bypass
      authorize? false
      description "Its model calls."
    end

    count :unpriced_calls, :usages do
      filter expr(cost_from in [:none, :partial])
      multitenancy :bypass
      authorize? false

      description "Its calls the price list prices only in part, or not at all: `cost` is then the least it cost."
    end

    count :cut_calls, :usages do
      filter expr(contains(key, ^MishkaAutomation.Spend.Cut.suffix()))
      multitenancy :bypass
      authorize? false

      description "Its calls that were ended before they answered: what they cost is not all known."
    end

    sum :tokens, :usages, :tokens do
      default 0
      multitenancy :bypass
      authorize? false
      description "The tokens of its calls, in, out and read from or written to a cache."
    end
  end
end
