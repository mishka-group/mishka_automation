# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.PipeKind.Loop do
  @moduledoc """
  The core pipe kind `loop`: a pipe back to a group a run already passed, taken at most
  `max_visits` times (`params["max_visits"]`, else the pipe's, else the app's default); when its
  rounds are used up the run takes the next pipe or fails (`at_cap`, `pipe` or `fail`). With no
  next pipe, `pipe` ends the run's path there, as a condition that does not hold would.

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
        Defaults.get().loops.default
      ])

    at_cap = Value.first_non_nil([params["at_cap"], pipe["at_cap"], "pipe"])

    with :ok <- capped(cap, Defaults.loop_ceiling()), :ok <- after_cap(at_cap) do
      {:ok, %{max_visits: cap, at_cap: at_cap, condition: condition(params, pipe)}}
    end
  end

  defp condition(%{"condition" => condition}, _pipe) when is_map(condition) or is_nil(condition),
    do: condition

  defp condition(_params, pipe), do: pipe["condition"]

  defp capped(cap, ceiling) when is_integer(cap) and cap >= 1 and cap <= ceiling, do: :ok

  defp capped(_cap, ceiling),
    do: {:error, gettext("A loop goes round from 1 to %{max} times.", max: ceiling)}

  defp after_cap(at_cap) when at_cap in ["pipe", "fail"], do: :ok

  defp after_cap(_at_cap),
    do: {:error, gettext("When the rounds are used up, take the next pipe or fail the run.")}

  @impl true
  def badge(%{"max_visits" => cap}, _ctx) when is_integer(cap),
    do: gettext("Go back, max %{cap}", cap: cap)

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
