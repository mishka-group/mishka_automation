# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Call.Answer do
  @moduledoc """
  What a model call answered (`MishkaAutomation.AI.Call`):

    * `text`: the answer's text (its thinking left out); `object`: the typed output, built by the
      request's schema module, for `object/2`;
    * `tool_calls`: the tools the model asked for, each `%{id:, name:, arguments:}`; they are not
      run here;
    * `stop`: why the model stopped, ReqLLM's finish reason (`:stop`, `:length`, `:tool_calls`…);
    * `usage`: `%{tokens_in:, tokens_out:, cache_read:, cache_write:, reasoning:, cost:,
      cost_from:}`, the numbers its usage row keeps, the cost in US dollars;
    * `model`: the model id that answered, `provider`: its provider row's slug;
    * `fell_back`: nil, or `%{from:, why:}` when another model answered (the job's fallback, or
      for a refusal one the provider asked itself): the model id that
      did not, and why (`:refusal`, `:failed` once its tries were spent, a reason of `MishkaAutomation.AI.Models.for_job/3`, or a
      plugin's such as the budget gate's `:budget`, with `said:`, the sentence the step's log
      shows);
    * `cache`: `%{read:, write:}`, the prompt tokens read from and written to the provider's cache;
    * `replay`: for a turn (`MishkaAutomation.AI.Call.turn/2`), what the provider streamed,
      `%{chunks:, metadata:, message:}`, so a tool loop reads the chunks and keeps the
      assistant's `message` as the answering model's wire builds it; nil otherwise;
    * `at`: when the model answered, the time of its line in the step's log;
    * `ms`: how long the call took, in milliseconds;
    * `files_read`: the files of its skills the model asked for (`MishkaAutomation.AI.Skills.ask/2`),
      each `"skill/path"`.
  """

  use GuardedStruct

  guardedstruct do
    field :text, String.t(), default: ""
    field :object, struct()
    field :tool_calls, list(map()), default: []
    field :stop, atom()
    field :usage, map(), default: %{}
    field :model, String.t()
    field :provider, String.t()
    field :fell_back, map()
    field :cache, map(), default: %{read: 0, write: 0}
    field :replay, map()
    field :at, struct()
    field :ms, integer()
    field :files_read, list(String.t()), default: []
  end
end
