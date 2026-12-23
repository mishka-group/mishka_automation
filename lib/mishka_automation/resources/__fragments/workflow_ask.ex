# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.WorkflowAsk do
  @moduledoc """
  The hidden draft a question asked in one call runs as (`MishkaAutomation.ask/1`, #45, #269). A
  run needs its workflow, so the call makes a draft of its one step and runs it in the sandbox.
  Only the system makes one (`authorize?: false`): no person and no tool does.
  A message to the assistant makes one too, in the project of the workflow it is about
  (`MishkaAutomation.AI.Assistant`, #323).
  So does a run of an eval suite: its trials run a copy of the workflow it tests, so none of them is a
  run of that workflow (`MishkaAutomation.Evals.Trial`, #330).
  `MishkaAutomation.Resources.Changes.AskDraft` says where it goes; the sweep of template tries
  (`:sweep_template_try`) removes it with its run a day later.
  """

  use Spark.Dsl.Fragment, of: Ash.Resource, authorizers: [Ash.Policy.Authorizer]

  alias MishkaAutomation.Resources.Changes
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  actions do
    create :create_ask do
      description "Makes the hidden one-step draft of a question asked in one call."
      accept [:name, :step_retries]
      argument :draft, :map, allow_nil?: false

      argument :project_id, :uuid do
        description "The project its cost counts in; the site's oldest when empty."
      end

      validate {TenantContext, require_master: false}
      change Changes.AskDraft
      change Changes.StartDraft
    end
  end

  policies do
    policy action(:create_ask) do
      forbid_if always()
    end
  end
end
