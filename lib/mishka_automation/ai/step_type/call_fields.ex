# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.StepType.CallFields do
  @moduledoc """
  The settings of the call itself, which every AI step shares (#259), as a guarded_struct fragment
  each step's `Settings` takes. A step that asks in its author's own words takes
  `MishkaAutomation.AI.StepType.PromptFields` beside it; `ai.answer`, whose words are its own, does not.

    * `job`: the job whose model answers (`MishkaAutomation.AI.Job`, `"default"` unless set), or
      `model_id`: one model of the site, named by its row's id, which wins over the job, and `fallback_id`: the model asked
      when that one is down or refuses (nil: the step stops), left out when it did not pass Safety as a job's is;
    * `effort`: `low`, `medium`, `high` or `max`, over the job's own (nil: the job's);
    * `instructions`: the step's standing words to the model, sent first and as written, so two
      runs of the step send the same prefix and the provider's prompt cache reads it;
    * `max_tokens`: the most tokens the answer may hold;
    * `skills`: the keys of the skills the step uses (#262).

  Whether the cheaper model may answer at a budget's warning line is the job's
  (`cheaper_at_warning`, read by the budget gate), not the step's.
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

    field :fallback_id, String.t(),
      derives: "validate(optional=[uuid])",
      doc: "The model asked when `model_id` is down or refuses; none: the step stops."

    field :effort, String.t(),
      derives:
        "sanitize(trim, downcase) validate(optional=[enum=String[low::medium::high::max]])",
      doc: "How hard a model that thinks thinks, over the job's own."

    field :instructions, String.t(),
      default: "",
      derives: "sanitize(trim) validate(string, max_len=20000)",
      doc: "The step's standing words to the model, sent first and as written."

    field :max_tokens, integer(),
      default: 1024,
      derives: "validate(integer, min_len=1, max_len=64000)",
      doc: "The most tokens the answer may hold."

    field :skills, list(String.t()),
      default: [],
      derives: "sanitize(uniq) validate(list, max_len=20, each=[string, max_len=120])",
      doc: "The keys of the skills the step uses."
  end
end
