# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.StepType.CallFields do
  @moduledoc """
  The settings every one-call AI step shares (`ai.generate`, `ai.extract`, `ai.classify`, #259),
  as a guarded_struct fragment each step's `Settings` takes:

    * `job`: the job whose model answers (`MishkaAutomation.AI.Job`, `"default"` unless set), or
      `model_id`: one model of the site, named by its row's id, which wins over the job;
    * `effort`: `low`, `medium`, `high` or `max`, over the job's own (nil: the job's);
    * `instructions`: the step's standing words to the model, sent first and as written, so two
      runs of the step send the same prefix and the provider's prompt cache reads it;
    * `prompt`: what the step asks, its `{{path}}` placeholders filled from the run
      (`MishkaAutomation.StepType.Helpers.written/2`), sent last;
    * `max_tokens`: the most tokens the answer may hold;
    * `skills`: the keys of the skills the step uses (#262);
    * `cheaper`: whether the budget gate may answer it with the job's cheaper fallback model at
      a budget's warning line (#258).
  """

  use Spark.Dsl.Fragment, of: GuardedStruct
  import GuardedStruct, only: [guardedstruct: 2]

  guardedstruct authorized_fields: true do
    field :job, String.t(),
      default: "default",
      derives: "sanitize(trim) validate(optional=[string, not_empty, max_len=80])",
      doc: "The job whose model answers."

    field :model_id, String.t(),
      derives: "validate(optional=[uuid])",
      doc: "One model of the site, which wins over the job."

    field :effort, String.t(),
      derives:
        "sanitize(trim, downcase) validate(optional=[enum=String[low::medium::high::max]])",
      doc: "How hard a model that thinks thinks, over the job's own."

    field :instructions, String.t(),
      default: "",
      derives: "sanitize(trim) validate(string, max_len=20000)",
      doc: "The step's standing words to the model, sent first and as written."

    field :prompt, String.t(),
      enforce: true,
      derives: "sanitize(trim) validate(string, not_empty, max_len=100000)",
      doc: "What the step asks, its `{{path}}` placeholders filled from the run."

    field :max_tokens, integer(),
      default: 1024,
      derives: "validate(integer, min_len=1, max_len=64000)",
      doc: "The most tokens the answer may hold."

    field :skills, list(String.t()),
      default: [],
      derives: "sanitize(uniq) validate(list, max_len=20, each=[string, max_len=120])",
      doc: "The keys of the skills the step uses."

    field :cheaper, boolean(),
      default: true,
      derives: "validate(boolean)",
      doc: "Whether the cheaper model may answer it at a budget's warning line."
  end
end
