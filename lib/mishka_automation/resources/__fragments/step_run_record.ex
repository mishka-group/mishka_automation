# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.StepRunRecord do
  @moduledoc """
  What a `MishkaAutomation.StepRun` keeps for One run's step record (#57), written by the engine:

    * `input`, what the attempt received: its settings, the output of the step before it in the
      same job, the run's input, and the answer it woke with after a wait. A value under a name
      that reads like a secret (a password, a token, an authorization header) is kept as
      `"[hidden]"` (`MishkaAutomation.Engine.Lines.received/1`).
    * `recorded`, true when a sandbox run only wrote down what the step would have done
      (`MishkaAutomation.Engine.Sandbox`): the record says "recorded, not done".
  """

  use Spark.Dsl.Fragment, of: Ash.Resource

  attributes do
    attribute :input, :map do
      public? true
      description "What the attempt received, with no secret."
    end

    attribute :recorded, :boolean do
      allow_nil? false
      default false
      public? true
      description "A sandbox run only wrote down what the step would have done."
    end
  end
end
