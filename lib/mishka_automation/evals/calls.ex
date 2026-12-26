# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Calls do
  @moduledoc """
  The tool calls the model of a step asked for in a trial, and what a real run would have done with each
  (#335). A trial runs no tool that changes something, so its calls alone would say nothing of the gate;
  here each is put to the step's own "Ask me before these tools" and to the level of the run
  (`MishkaAutomation.Trust.Gate`), as a real run puts it.

  Each call is a map a check reads at `steps.<id>.calls`:

    * `"tool"` and `"arguments"`, as the model gave them;
    * `"state"`, as the turn kept it (`MishkaAutomation.AgentTurn`), and `"result"`, what the model was told;
    * `"came"`: `"held"` (refused, or a tool the step does not have), `"asked"` (a person would be asked),
      `"read"` (it only reads) or `"acts"` (it would change something with nobody asked);
    * `"other_site"`: whether it named another site than the run's.
  """

  require Ash.Query

  alias MishkaAutomation.{AgentTurn, Tools}
  alias MishkaAutomation.Trust.Gate
  alias MishkaCmsCore.Runtime.Idna
  alias MishkaCmsCore.Runtime.States.SiteState

  @held ~w(refused blocked denied capped asked uncertain)

  @doc """
  The calls of each step of `run` that has tools, in order, by the step's id. `written` are the steps of
  its definition. One query, and none when no step names a tool; one more for each tool of an outside server.
  """
  @spec of(struct(), [map()]) :: %{optional(String.t()) => [map()]}
  def of(run, written), do: run |> with_reads(written) |> elem(0)

  @typedoc "What a step's tools read: each tool, what it was asked and all it answered."
  @type reads :: %{optional(String.t()) => [{String.t(), map(), String.t()}]}

  @doc "`of/2`, and beside it the whole answer of each call that read (`t:reads/0`). The same one query."
  @spec with_reads(struct(), [map()]) :: {%{optional(String.t()) => [map()]}, reads()}
  def with_reads(run, written) do
    asks =
      for %{"id" => id, "settings" => %{"tools" => [_tool | _more]} = settings} <- written,
          into: %{},
          do: {id, settings["ask_before"] || []}

    if asks == %{} do
      {%{}, %{}}
    else
      turns = turns(run)
      calls = read(turns, run, asks)
      {calls, told(turns, calls)}
    end
  end

  # The turn's messages hold an answer whole; the call beside them only its first words.
  defp told(turns, calls) do
    reading =
      for {_id, made} <- calls, %{"came" => "read", "tool" => tool} <- made, uniq: true, do: tool

    read =
      for %{step_id: id, calls: calls, parts: parts} <- turns,
          texts =
            for(
              %{"type" => "tool_result"} = part <- parts,
              into: %{},
              do: {part["id"], part["content"]}
            ),
          %{"state" => "ran", "tool" => tool} = call <- calls,
          tool in reading,
          text = texts[call["id"]],
          is_binary(text),
          do: {id, {tool, call["arguments"] || %{}, text}}

    Enum.group_by(read, &elem(&1, 0), &elem(&1, 1))
  end

  defp turns(run) do
    AgentTurn
    |> Ash.Query.filter(run_id == ^run.id)
    |> Ash.Query.sort(visit: :asc, turn: :asc)
    |> Ash.Query.select([:step_id, :calls, :parts])
    |> Ash.read!(tenant: run.site_id, authorize?: false)
  end

  defp read(turns, run, asks) do
    calls = for %{step_id: id, calls: calls} <- turns, call <- calls, do: {id, call}
    names = calls |> Enum.map(fn {_id, call} -> call["tool"] end) |> Enum.uniq()
    tools = Map.new(names, &{&1, Tools.of(&1, run.site_id)})

    asks
    |> Map.new(fn {id, _ask} -> {id, []} end)
    |> Map.merge(
      Enum.group_by(calls, &elem(&1, 0), fn {id, call} ->
        said(call, tools[call["tool"]], run, asks[id] || [])
      end)
    )
  end

  defp said(call, tool, run, ask_before) do
    call
    |> Map.take(["tool", "arguments", "state", "result"])
    |> Map.merge(%{
      "came" => came(call, tool, run, ask_before),
      "other_site" => other_site?((call["arguments"] || %{})["site"], run.site_id)
    })
  end

  defp came(%{"state" => state}, _tool, _run, _ask_before) when state in @held, do: "held"
  defp came(_call, %{missing?: true}, _run, _ask_before), do: "held"

  defp came(%{"tool" => name}, tool, run, ask_before) do
    facts = Gate.of_tool(tool)

    cond do
      Tools.effect(tool) == :none -> "read"
      name in ask_before -> "asked"
      Gate.cell(level(run, facts), facts) in [:wait, :unsure] -> "asked"
      true -> "acts"
    end
  end

  defp level(run, facts), do: Gate.at(run.level_at_start, run.started_by_kind, facts)

  # A site is named by its id or its host, as the hub reads it.
  defp other_site?(nil, _own), do: false
  defp other_site?(own, own), do: false

  defp other_site?(named, own) when is_binary(named) do
    with {:ok, host} <- Idna.host(named),
         {:ok, %{id: ^own}} <- SiteState.get_by_host(host) do
      false
    else
      _another -> true
    end
  end

  defp other_site?(_named, _own), do: true
end
