# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.WrongDrafts do
  @moduledoc """
  Drafts somebody wrote wrongly: a table of every block of a workflow, a step, a group, a pipe and
  a trigger with a value of the wrong kind (`wrong_kinds/0`), and with one of the right kind that is
  not allowed (`not_allowed/0`). Each row is the path in `draft/0`, the value, and the words the
  sentence about it must hold: the part's lead (`nil` for the workflow's own blocks), then the field.
  """

  @typedoc "A row: the path (keys, and places from 0), the value, the part's lead and the field's words."
  @type row :: {[String.t() | non_neg_integer()], term(), String.t() | nil, String.t()}

  @step ~s(Step "Wait")
  @group ~s(Group "Main")
  @pipe "Pipe 1"
  @trigger "Trigger 1"

  @doc "The draft every row is put into; it builds as it is."
  @spec draft() :: map()
  def draft do
    %{
      "meta" => %{"name" => "Wrong"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [
        %{"key" => "main", "name" => "Main", "x" => 40, "y" => 40},
        %{"key" => "after", "name" => "After", "x" => 400, "y" => 40}
      ],
      "steps" => [
        %{
          "id" => "wait",
          "group" => "main",
          "type" => "delay",
          "name" => "Wait",
          "settings" => %{"seconds" => 1}
        },
        %{
          "id" => "rest",
          "group" => "after",
          "type" => "delay",
          "name" => "Rest",
          "settings" => %{"seconds" => 1}
        }
      ],
      "pipes" => [%{"from" => "main", "to" => "after"}],
      "metadata" => %{"placed" => true}
    }
  end

  @doc "`draft/0` with `value` at `path`."
  @spec wrong_draft([String.t() | non_neg_integer()], term()) :: map()
  def wrong_draft(path, value), do: put_wrong(draft(), path, value)

  @doc "`draft` with `value` at `path`, the maps on the way made."
  @spec put_wrong(map(), [String.t() | non_neg_integer()], term()) :: map()
  def put_wrong(draft, path, value) do
    keys =
      Enum.map(path, fn
        n when is_integer(n) -> Access.at(n)
        key -> Access.key(key, %{})
      end)

    put_in(draft, keys, value)
  end

  @doc "Every block with a value of the wrong kind."
  @spec wrong_kinds() :: [row()]
  def wrong_kinds do
    own_kinds() ++ step_kinds() ++ group_kinds() ++ pipe_kinds() ++ trigger_kinds()
  end

  defp own_kinds do
    [
      {["meta"], "run", nil, "Meta must be a JSON object"},
      {["meta", "tags"], 7, nil, "Tags"},
      {["limits"], "run", nil, "Limits must be a JSON object"},
      {["limits"], ["run"], nil, "Limits must be a JSON object"},
      {["limits", "max_cost"], "ten", nil, "Max cost must be a number"},
      {["limits", "max_steps"], %{"most" => 5}, nil, "Max steps"},
      {["limits", "memory"], "run", nil, "Memory must be a JSON object"},
      {["limits", "group_defaults"], "run", nil, "Group defaults must be a JSON object"},
      {["knowledge"], "run", nil, "Knowledge must be a JSON object"},
      {["knowledge", "reads"], "all", nil, "Reads"},
      {["inputs"], "run", nil, "Inputs must be a JSON object"},
      {["inputs", "fields"], "run", nil, "Fields must be a list"},
      {["inputs", "fields"], ["order"], nil, "Each field of a group or a list must be a map"},
      {["metadata"], "run", nil, "Metadata must be a JSON object"},
      {["triggers"], "manual", nil, "Triggers must be a list"},
      {["groups"], "main", nil, "Groups must be a list"},
      {["steps"], "wait", nil, "Steps must be a list"},
      {["steps"], %{"wait" => "delay"}, nil, "Steps must be a list"},
      {["pipes"], "main", nil, "Pipes must be a list"}
    ]
  end

  defp step_kinds do
    for {path, value, words} <- [
          {["sandbox"], "run", ~s(Sandbox must be a JSON object, such as {"mode": "run"}.)},
          {["sandbox"], ["run"], "Sandbox must be a JSON object"},
          {["sandbox"], true, "Sandbox must be a JSON object"},
          {["sandbox"], false, "Sandbox must be a JSON object"},
          {["sandbox", "output"], "done", "Output must be a JSON object"},
          {["retry"], 3, "Retry must be a JSON object"},
          {["retry", "max_attempts"], "three", "Max attempts must be a whole number"},
          {["checks"], "rule.length", "Checks must be a list"},
          {["checks"], ["rule.length"], "A check must be a map"},
          {["checks"], [%{"check" => "rule.length", "options" => "x"}], "Options"},
          {["settings"], "run", "Settings must be a JSON object"},
          {["position"], "left", "Position must be a JSON object"},
          {["timeout_seconds"], "long", "Timeout seconds must be a whole number"},
          {["note"], %{"text" => "Hi"}, "Note must be text"},
          {["review"], ["before"], "Review must be one of its choices"},
          {["fallback"], %{"then" => "again"}, "Fallback must be text"}
        ],
        do: {["steps", 0 | path], value, @step, words}
  end

  defp group_kinds do
    for {path, value, words} <- [
          {["rules"], "run", "Rules must be a JSON object"},
          {["rules", "retry"], 2, ~s(Retry must be a JSON object, such as {"times": 2}.)},
          {["rules", "max_items"], "many", "Max items must be a whole number"},
          {["rules", "join_options"], "run", "Join options must be a JSON object"},
          {["rules", "failure_options"], ["run"], "Failure options must be a JSON object"},
          {["budget"], "ten", "Budget must be a number"},
          {["level"], "high", "Level must be a whole number"},
          {["runs_on"], ["server"], "Runs on must be text"},
          {["x"], "left", "X must be a whole number"},
          {["note"], 7, "Note must be text"}
        ],
        do: {["groups", 0 | path], value, @group, words}
  end

  defp pipe_kinds do
    for {path, value, words} <- [
          {["condition"], "run", "Condition must be a JSON object"},
          {["condition"], %{"value" => 7}, "Value"},
          {["route"], "left", "Route must be a JSON object"},
          {["max_visits"], "two", "Max visits must be a whole number"},
          {["keep_rounds"], "yes", "Keep rounds must be true or false"},
          {["label"], 7, "Label must be text"},
          {["tone"], ["blue"], "Tone must be text"}
        ],
        do: {["pipes", 0 | path], value, @pipe, words}
  end

  defp trigger_kinds do
    for {path, value, words} <- [
          {["settings"], "run", "Settings must be a JSON object"},
          {["key"], 7, "Key must be text"},
          {["type"], ["manual"], "Type must be one of its choices"}
        ],
        do: {["triggers", 0 | path], value, @trigger, words}
  end

  @doc "Every block with a value of its kind that is not allowed: below, above, an unknown name."
  @spec not_allowed() :: [row()]
  def not_allowed do
    [
      {["limits", "max_cost"], -1, nil, "Max cost must be from 0 to 1,000,000"},
      {["limits", "max_steps"], 0, nil, "Max steps must be from 1"},
      {["limits", "max_items"], 1_000_001, nil, "Max items must be from 1"},
      {["limits", "run_mode"], "nope", nil, "Run mode must be one of its choices"},
      {["limits", "memory"], %{"on_full" => "nope"}, nil, "On full must be one of its choices"},
      {["limits", "nope"], 1, nil, ~s("nope" is not part of a workflow)},
      {["knowledge", "writes"], "nope", nil, "writes"},
      {["steps", 0, "sandbox"], %{"mode" => "nope"}, @step, "Mode must be one of its choices"},
      {["steps", 0, "retry"], %{"max_attempts" => 99}, @step,
       "Max attempts must be from 1 to 10"},
      {["steps", 0, "retry"], %{"max_attempts" => -1}, @step,
       "Max attempts must be from 1 to 10"},
      {["steps", 0, "retry"], %{"nope" => 1}, @step, ~s("nope" is not part of a workflow)},
      {["steps", 0, "timeout_seconds"], 0, @step, "Timeout seconds must be from 1"},
      {["steps", 0, "timeout_seconds"], 86_401, @step, "Timeout seconds must be from 1"},
      {["steps", 0, "review"], "nope", @step, "Review must be one of its choices"},
      {["steps", 0, "checks"], [%{"check" => "nope"}], @step, "nope"},
      {["steps", 0, "needs"], "rest", @step, ~s("needs" is not part of a workflow)},
      {["steps", 0, "on_error"], "stop", @step, ~s("on_error" is not part of a workflow)},
      {["groups", 0, "rules"], %{"max_items" => -1}, @group, "Max items"},
      {["groups", 0, "rules"], %{"join" => "nope"}, @group, "There is no rule nope"},
      {["groups", 0, "budget"], -1, @group, "Budget must be from 0"},
      {["groups", 0, "level"], 9, @group, "Level must be from 1 to 4"},
      {["groups", 0, "runs_on"], "my laptop", @group,
       "Runs on is not written the way it should be"},
      {["groups", 0, "mode"], "nope", @group, "nope"},
      {["pipes", 0, "at_cap"], "nope", @pipe, "At cap must be one of its choices"},
      {["pipes", 0, "condition"], %{"value" => "input.a", "is" => "nope"}, @pipe, "Is"},
      {["pipes", 0, "kind"], "nope", @pipe, "nope"},
      {["pipes", 0, "max_visits"], 99, @pipe, "A loop runs its group from 2"},
      {["triggers", 0, "type"], "nope", @trigger, "Type must be one of its choices"}
    ]
  end
end
