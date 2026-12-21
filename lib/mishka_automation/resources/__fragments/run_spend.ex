# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.RunSpend do
  @moduledoc """
  What a run spent (#266), for `MishkaAutomation.Run`: the sum of its usage rows
  (`MishkaAutomation.Usage`), as aggregates a page of runs loads in the query that reads the runs,
  so a list costs no query more. They read `mishka_automation_usages` on its partial `run_id`
  index.

  They are not public: a page draws them (`MishkaAutomationWeb.Run.Costs`), and only for a person
  who reads the run, who by the same permissions reads usage
  (`MishkaAutomation.Usage.readers/0`).
  """

  use Spark.Dsl.Fragment, of: Ash.Resource

  relationships do
    has_many :usages, MishkaAutomation.Usage do
      description "The calls its steps made."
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

    sum :tokens, :usages, :tokens do
      default 0
      multitenancy :bypass
      authorize? false
      description "The tokens of its calls, in, out and read from or written to a cache."
    end

    count :fell_back_calls, :usages do
      filter expr(fell_back)
      multitenancy :bypass
      authorize? false
      description "Its calls the job's fallback model answered."
    end
  end
end
