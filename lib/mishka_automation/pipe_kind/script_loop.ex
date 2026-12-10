# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.PipeKind.ScriptLoop do
  @moduledoc """
  The core pipe kind `script_loop` (#94): a loop (`MishkaAutomation.PipeKind.Loop`, its rounds
  and what a run does at its cap) that a run takes again only while a short Lua expression says
  true. The expression is kept on the pipe as `script` and compiles to the pipe's made
  `condition` step (`MishkaAutomation.Workflow.Draft`), which runs it as a
  `MishkaAutomation.Script.Expression`: the join rule's sandbox and limits, nothing to call. It
  reads `round` (the rounds already gone, 0 the first time), and the run's `input`, `steps` and
  `trigger`:

      round < 3 and steps.check.output.score < 8
      steps.fetch.output.status ~= 200

  When it says false the run takes the group's next pipe; once the rounds are used up the loop's
  cap holds as for any loop. An expression that calls what the sandbox refuses fails the run
  with one short sentence (`MishkaAutomation.StepType.Condition`).

  Writing or changing the expression needs `admin:dashboard:automation:script`
  (`MishkaAutomation.Resources.Validations.ScriptWriter`).
  """
  use MishkaAutomation.PipeKind,
    key: "script_loop",
    label: "Loop while Lua",
    summary: "A run goes back while a short Lua expression says true, at most a few rounds.",
    tone: "loop",
    icon: "loop",
    make_words: "Make it a Lua loop",
    made_words: "Made it a Lua loop",
    back?: true

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.PipeKind.Loop

  @impl true
  def offered?(_pipe, ctx), do: ctx[:back?] == true

  @impl true
  def apply(pipe, params, ctx) do
    with {:ok, fields} <- Loop.apply(pipe, params, ctx) do
      {:ok, Map.merge(fields, %{condition: nil, script: script(params, pipe)})}
    end
  end

  @impl true
  def badge(pipe, ctx), do: Loop.badge(pipe, ctx)

  defp script(%{"script" => script}, _pipe) when is_binary(script), do: script
  defp script(_params, %{"script" => script}) when is_binary(script), do: script
  defp script(_params, _pipe), do: ""
end
