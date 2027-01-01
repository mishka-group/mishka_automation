# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Call.Request do
  @moduledoc """
  What one model call asks (`MishkaAutomation.AI.Call`), built only through `builder/1`:

    * `site_id`: the site whose provider, key and budget the call uses;
    * `job` (a job key such as `"writing"`, `MishkaAutomation.AI.Job`) or `model_id` (the id of a
      `MishkaAutomation.Model` row of the site): which model answers. A job also names its effort
      and its fallback; a model named by itself has neither unless `effort` and `fallback_id` (another model of the site)
      are given;
    * `asked_for`: the job the question was asked for, which its usage row names, where another one or a
      model named by itself answers it (`MishkaAutomation.AI.Ask`);
    * `system`: the stable part of the prompt, sent first and marked for the provider's prompt
      cache, so a second call with the same `system` reads it from the cache; `messages`: the
      changing part, last, each a `role` (`user` or `assistant`), its `content` and the `pictures` a
      `user` one shows before it (`MishkaAutomation.AI.Picture`); or
      `context`: a conversation that keeps its own ReqLLM messages (an agent's turns, with their
      tool calls, tool results and reasoning), sent as they are after `system`
      (`MishkaAutomation.AI.Call.turn/2`);
    * `schema`: a guarded_struct module for typed output (`MishkaAutomation.AI.Call.object/2`),
      sent as the provider's output format, never as a forced tool choice; or a JSON schema map,
      whose answer is handed back as the model wrote it, for the caller to check;
    * `tools`: `ReqLLM.Tool`s the model may call (the answer names the calls, it never runs
      them); `tool_search_after`: with more tools than this, a provider that searches its tools
      (an Anthropic model with tool search) gets them deferred behind its search tool;
    * `max_tokens`: the most tokens the answer may hold;
    * `run_id`, `step_id`, `step_run_id`, `workflow_id`, `project_id`, `visit` and `turn`: the
      run, step and turn it belongs to, named on its usage row and, for a provider with a
      session header, in its stable session id (`run_id:step_id`); `scope` (the run's id, or a
      branch's scope) and `attempt` (the step's try) make its usage key
      (`MishkaAutomation.Spend.key/6`) with them;
    * `bot_id`, `team_id` and `person_id`: the bot that makes it, its team and who answers for it, whose
      budgets it counts against (`MishkaAutomation.Spend.Subject`);
    * `conversation`: for a call with no run, the caller's own stable name of its conversation
      (a test, a conformance check): its session id is a hash of it and the site;
    * `seconds`: for a recording that is written out (`MishkaAutomation.AI.OnProvider`), the most
      it may hold;
    * `group_budgets`: the budgets of the groups of the workflow its step sits in, which it counts
      against (`MishkaAutomation.Spend.GroupCap`);
    * `actor_id` and `started_by_kind`: who the call counts against, and how its run started
      (`:person` unless the run started by itself); `attended?` false picks the keys for runs
      nobody watches (`MishkaAutomation.AI.Models.for_job/3`);
    * `final_errors?`: whether an error the same call would meet again is answered as a step
      answers it (`t:MishkaAutomation.AI.Call.final/0`), so its step is not tried again.
      `MishkaAutomation.AI.Step.request/5` sets it.
  """

  use GuardedStruct

  @roles "enum=String[user::assistant]"

  guardedstruct authorized_fields: true, main_validator: {__MODULE__, :check} do
    field :site_id, String.t(), enforce: true, derives: "validate(uuid)"

    field :job, String.t(),
      derives: "sanitize(trim) validate(optional=[string, not_empty, max_len=80])"

    field :model_id, String.t(), derives: "validate(optional=[uuid])"
    field :fallback_id, String.t(), derives: "validate(optional=[uuid])"

    field :asked_for, String.t(),
      derives: "sanitize(trim) validate(optional=[string, not_empty, max_len=80])"

    field :effort, atom(), derives: "validate(optional=[enum=Atom[low::medium::high::max]])"

    field :system, String.t(),
      default: "",
      derives: "validate(string, max_len=200000)"

    sub_field :messages, list(struct()), structs: true, authorized_fields: true do
      field :role, String.t(), enforce: true, derives: "sanitize(trim) validate(#{@roles})"
      field :content, String.t(), enforce: true, derives: "validate(string, max_len=1000000)"

      sub_field :pictures, list(struct()), structs: true, authorized_fields: true do
        field :data, binary(), enforce: true

        field :media_type, String.t(),
          enforce: true,
          derives: "validate(string, regex=^image/(jpeg|png|gif|webp)$)"
      end
    end

    field :context, list(), default: [], derives: "validate(list, max_len=5000)"

    field :schema, module() | map()
    field :tools, list(), default: [], derives: "validate(list, max_len=500)"

    field :tool_search_after, integer(),
      default: 20,
      derives: "validate(integer, min_len=1, max_len=500)"

    field :max_tokens, integer(),
      derives: "validate(optional=[integer, min_len=1, max_len=200000])"

    field :run_id, String.t(), derives: "validate(optional=[uuid])"
    field :step_id, String.t(), derives: "validate(optional=[string, not_empty, max_len=120])"
    field :step_run_id, String.t(), derives: "validate(optional=[uuid])"
    field :workflow_id, String.t(), derives: "validate(optional=[uuid])"
    field :project_id, String.t(), derives: "validate(optional=[uuid])"
    field :bot_id, String.t(), derives: "validate(optional=[uuid])"
    field :team_id, String.t(), derives: "validate(optional=[uuid])"
    field :person_id, String.t(), derives: "validate(optional=[uuid])"
    field :scope, String.t(), derives: "validate(optional=[string, not_empty, max_len=200])"
    field :visit, integer(), default: 1, derives: "validate(integer, min_len=1)"
    field :attempt, integer(), default: 1, derives: "validate(integer, min_len=1)"
    field :turn, integer(), default: 0, derives: "validate(integer, min_len=0)"
    field :seconds, integer(), derives: "validate(optional=[integer, min_len=1])"

    field :conversation, String.t(),
      derives: "validate(optional=[string, not_empty, max_len=200])"

    field :actor_id, String.t(), derives: "validate(optional=[uuid])"

    field :started_by_kind, atom(),
      default: :person,
      derives:
        "validate(enum=Atom[person::bot::schedule::event::webhook::chat::signal::source::workflow])"

    sub_field :group_budgets, list(struct()), structs: true do
      field :group, String.t(), enforce: true, derives: "validate(string, not_empty, max_len=200)"
      field :name, String.t(), enforce: true, derives: "validate(string, max_len=200)"
      field :cap, number(), enforce: true, derives: "validate(number, min_len=0, max_len=1000000)"
    end

    field :attended?, boolean(), default: true, derives: "validate(boolean)"

    field :trial?, boolean(),
      default: false,
      derives: "validate(boolean)",
      doc:
        "Whether it is asked for a trial of an eval suite: its usage row is the site's, under Evals."

    field :final_errors?, boolean(), default: false, derives: "validate(boolean)"
  end

  @doc false
  @spec check(map()) :: {:ok, map()} | {:error, map()}
  def check(attrs) do
    said? = present(attrs, :messages) or present(attrs, :context)

    case {present(attrs, :job), present(attrs, :model_id), said?} do
      {false, false, _messages} ->
        {:error, %{field: :job, action: :job, message: "Name a job or a model."}}

      {_job, _model, false} ->
        {:error, %{field: :messages, action: :messages, message: "Give the model a message."}}

      _named ->
        {:ok, attrs}
    end
  end

  defp present(attrs, key) do
    case Map.get(attrs, key, Map.get(attrs, Atom.to_string(key))) do
      value when value in [nil, "", []] -> false
      _given -> true
    end
  end
end
