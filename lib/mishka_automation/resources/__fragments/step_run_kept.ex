# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.StepRunKept do
  @moduledoc """
  A step of a run made by "Run again from this step" (#57) that is not run again: its step run is
  written in state `kept`, with the output the failed run's step handed on
  (`MishkaAutomation.Resources.Changes.StartFrom`). The One run page reads it as "Kept from
  before". Only that change writes one, in AshOban's private context, as the engine's writes are.
  """

  use Spark.Dsl.Fragment, of: Ash.Resource, authorizers: [Ash.Policy.Authorizer]

  actions do
    create :keep do
      description "A step of a run started again from a later step: kept from the run before, not run again."

      accept [
        :run_id,
        :step_id,
        :type,
        :visit,
        :key,
        :execution_id,
        :outcome,
        :output,
        :input,
        :run_ms,
        :finished_at
      ]

      change set_attribute(:state, :kept)
    end
  end

  policies do
    bypass [action(:keep), AshOban.Checks.AshObanInteraction] do
      authorize_if always()
    end

    policy action(:keep) do
      forbid_if always()
    end
  end
end
