# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.StepType.PromptFields do
  @moduledoc """
  What an AI step that asks in its author's own words takes beside
  `MishkaAutomation.AI.StepType.CallFields`, as a guarded_struct fragment of its `Settings`:

    * `prompt`: what the step asks, its `{{path}}` placeholders filled from the run
      (`MishkaAutomation.StepType.Helpers.written/2`), sent last.
  """

  use Spark.Dsl.Fragment, of: GuardedStruct
  import GuardedStruct, only: [guardedstruct: 2]

  guardedstruct authorized_fields: true do
    field :prompt, String.t(),
      enforce: true,
      derives: "sanitize(trim) validate(string, not_empty, max_len=100000)",
      doc: "What the step asks, its `{{path}}` placeholders filled from the run."
  end
end
