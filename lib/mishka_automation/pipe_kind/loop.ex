# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.PipeKind.Loop do
  @moduledoc """
  The core pipe kind `loop`: a pipe back to a group a run already passed, whose group runs at
  most `max_visits` times, the first run counted (`params["max_visits"]`, else the pipe's, else
  `MishkaAutomation.Settings.Defaults.loop_runs/0`): a cap of 4 runs the group 4 times, so the
  run goes back 3 times. When its rounds are used up the run takes the next pipe or fails
  (`at_cap`, `pipe` or `fail`). With no
  next pipe, `pipe` ends the run's path there, as a condition that does not hold would.

  With `keep_rounds` ("Keep every round") the steps it runs again keep each round, so a later step
  reads `steps.<id>.rounds`, one entry per round (`MishkaAutomation.Workflow.Draft`).

  It goes round again only while its `condition` holds, when it has one (`params["condition"]`,
  a condition map or `nil` for none, else the pipe's own); with none it always goes back.
  """
  use MishkaAutomation.PipeKind,
    key: "loop",
    label: "Loop",
    summary: "A run goes back, at most a few rounds.",
    tone: "loop",
    icon: "loop",
    make_words: "Make it a loop",
    made_words: "Made it a loop",
    back?: true

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Helpers.Value
  alias MishkaAutomation.Settings.Defaults

  @impl true
  def offered?(_pipe, ctx), do: ctx[:back?] == true

  @impl true
  def apply(pipe, params, _ctx) do
    cap =
      Value.first_non_nil([
        rounds(params["max_visits"]),
        pipe["max_visits"],
        Defaults.loop_runs()
      ])

    at_cap = Value.first_non_nil([params["at_cap"], pipe["at_cap"], "pipe"])

    with :ok <- capped(cap), :ok <- after_cap(at_cap) do
      {:ok,
       %{
         max_visits: cap,
         at_cap: at_cap,
         condition: condition(params, pipe),
         keep_rounds: keep_rounds(params, pipe)
       }}
    end
  end

  defp condition(%{"condition" => condition}, _pipe) when is_map(condition) or is_nil(condition),
    do: condition

  defp condition(_params, pipe), do: pipe["condition"]

  defp keep_rounds(%{"keep_rounds" => keep}, _pipe) when keep in [true, "true"], do: true
  defp keep_rounds(%{"keep_rounds" => keep}, _pipe) when keep in [false, "false"], do: nil
  defp keep_rounds(_params, pipe), do: if(pipe["keep_rounds"] == true, do: true)

  @doc """
  Whether a loop may run its group `cap` times, the first run counted: from 2 to
  `MishkaAutomation.Settings.Defaults.loop_ceiling/0`, else the sentence that says so. The Pipe
  tab, a loop card's − and + and "Add a loop" all ask here.
  """
  @spec capped(term()) :: :ok | {:error, String.t()}
  def capped(cap) do
    ceiling = Defaults.loop_ceiling()

    case is_integer(cap) and cap in 2..ceiling//1 do
      true -> :ok
      false -> {:error, MishkaAutomation.Workflow.Draft.loop_words(ceiling)}
    end
  end

  defp after_cap(at_cap) when at_cap in ["pipe", "fail"], do: :ok

  defp after_cap(_at_cap),
    do: {:error, gettext("When the rounds are used up, take the next pipe or fail the run.")}

  @impl true
  def badge(%{"max_visits" => cap}, _ctx) when is_integer(cap),
    do: gettext("At most {$cap} runs", cap: cap)

  def badge(_pipe, _ctx), do: gettext("Go back")

  defp rounds(cap) when is_integer(cap), do: cap

  defp rounds(cap) when is_binary(cap) do
    case Integer.parse(String.trim(cap)) do
      {number, ""} -> number
      _not_a_number -> if String.trim(cap) == "", do: nil, else: :wrong
    end
  end

  defp rounds(_none), do: nil
end
