# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.PipeKind.ScriptLoop do
  @moduledoc """
  The core pipe kind `script_loop` (#94, #127): a loop (`MishkaAutomation.PipeKind.Loop`, its
  rounds and what a run does at its cap) that a run takes again only while a short expression says
  true. The expression is kept on the pipe as `script`, with the key of its script language as
  `language` (`MishkaAutomation.ScriptLanguages`; none is Lua), and compiles to the pipe's made
  `condition` step (`MishkaAutomation.Workflow.Draft`), which runs it in that language: the join
  rule's sandbox and limits, nothing to call. It reads `round` (the rounds already gone, 0 the
  first time), and the run's `input`, `steps`, `trigger` and `run`:

      round < 3 and steps.check.output.score < 8
      steps.fetch.output.status ~= 200

  When it says false the run takes the group's next pipe; once the rounds are used up the loop's
  cap holds as for any loop. An expression that calls what its language refuses fails the run
  with one short sentence (`MishkaAutomation.StepType.Condition`).

  Writing or changing the expression needs its language's permission, Lua's
  `admin:dashboard:automation:script` (`MishkaAutomation.Resources.Validations.ScriptWriter`).
  """
  use MishkaAutomation.PipeKind,
    key: "script_loop",
    label: "Loop while an expression",
    summary: "A run goes back while a short expression says true, at most a few rounds.",
    tone: "loop",
    icon: "loop",
    make_words: "Make it a loop while an expression",
    made_words: "Made it a loop while an expression",
    back?: true

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.PipeKind.Loop
  alias MishkaAutomation.ScriptLanguages

  @impl true
  def offered?(_pipe, ctx), do: ctx[:back?] == true

  @impl true
  def apply(pipe, params, ctx) do
    with {:ok, fields} <- Loop.apply(pipe, params, ctx) do
      {:ok,
       Map.merge(fields, %{
         condition: nil,
         script: script(params, pipe),
         language: language(params, pipe)
       })}
    end
  end

  @impl true
  def badge(pipe, ctx), do: Loop.badge(pipe, ctx)

  defp script(%{"script" => script}, _pipe) when is_binary(script), do: script
  defp script(_params, %{"script" => script}) when is_binary(script), do: script
  defp script(_params, _pipe), do: ""

  # Lua is kept as no language, so a Lua loop's pipe is as it always was.
  defp language(%{"language" => language}, _pipe) when is_binary(language) and language != "",
    do: not_lua(language)

  defp language(_params, %{"language" => language}) when is_binary(language),
    do: not_lua(language)

  defp language(_params, _pipe), do: nil

  defp not_lua(language) do
    case ScriptLanguages.key(language) == ScriptLanguages.default() do
      true -> nil
      false -> language
    end
  end
end
