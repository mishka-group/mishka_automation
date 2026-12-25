# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Workflow.RunsOn do
  @moduledoc """
  "Runs on" of a group (#33): who does the work of its steps, and of the groups inside it, where a step does not
  say so itself. The step's own choice comes first, then the nearest group's on its way up; with none a model
  of the site does it.

  A group's `runs_on` is `"server"`, the site's server runner ("Server agent"), the id of one machine
  (`MishkaAutomation.Coding.Machines.Named` says which may be named), or `"api"`, a model of the site as with no
  choice at all ("The server"), for a group inside one that says something else: its steps take nothing from the
  groups around it. The first two count for:

    * a step whose settings have `work` (`MishkaAutomation.AI.StepType.OwnAgentFields`), while that is empty;
    * a Coding agent step that names neither an agent nor a machine, for one machine. "Server agent" does not count
      for it, since it holds a repository's work for any machine of its project.

  It is written into the settings of those steps as the definition is built (`put/1`), so a version keeps what
  it was published with and a run asks nobody, and taken out again where a definition gives its draft back
  (`out/2`), so the draft still says "as its group". A task that a machine has already is not moved by a change of
  the group: it belongs to a run, which keeps its version.
  """

  alias MishkaAutomation.{Plugins, Shapes}

  @filled "runs_on_from_group"
  @server "server"
  @model "api"
  # `MishkaAutomation.Coding.Step.Session`
  @session "agent.session"

  @typedoc "What a group says: the server runner, a model of the site, or the id of a machine."
  @type choice :: String.t()

  @doc "The name in a definition's `metadata` of the ids of the steps `put/1` filled."
  @spec mark() :: String.t()
  def mark, do: @filled

  @doc "The value of `runs_on` that means the site's server runner."
  @spec server() :: String.t()
  def server, do: @server

  @doc "The value of `runs_on` that means a model of the site, whatever the groups around say."
  @spec model() :: String.t()
  def model, do: @model

  @doc "`draft` with each step that says nothing set to what its group says; unchanged when no group says anything."
  @spec put(map()) :: map()
  def put(%{} = draft) when not is_struct(draft) do
    data = Shapes.to_data(draft)

    case says?(data) and whole?(data) do
      true ->
        steps = steps(data)

        ids =
          for {%{"id" => id} = step, was} <- Enum.zip(steps, data["steps"]), step != was, do: id

        metadata = Map.put(data["metadata"] || %{}, @filled, ids)
        Map.merge(data, %{"steps" => steps, "metadata" => metadata})

      false ->
        draft
    end
  end

  def put(draft), do: draft

  @doc "The steps of `draft`, as stored data, each with what its group says where it says nothing itself."
  @spec steps(map()) :: [map()]
  def steps(draft) do
    by_key = by_key(draft)
    for step <- List.wrap(draft["steps"]), do: of_group(step, by_key)
  end

  @doc "What the group `key` of `draft`, or the nearest one around it, says, with that group's name; nil for none."
  @spec of(map(), String.t() | nil) :: {choice(), String.t()} | nil
  def of(draft, key), do: draft |> by_key() |> up(key, [])

  @doc "The ids of the machines the groups of `draft` name."
  @spec machines(map()) :: [String.t()]
  def machines(draft), do: Enum.reject(choices(draft), &(&1 in [@server, @model]))

  defp choices(draft) do
    for group <- List.wrap(draft["groups"]),
        is_map(group),
        "" <> choice <- [group["runs_on"]],
        choice != "",
        do: choice
  end

  @doc "The name of the group in what `of/2` answered, when that group names a machine; nil else."
  @spec machine_of({choice(), String.t()} | nil) :: String.t() | nil
  def machine_of({who, group}) when who not in [@server, @model], do: group
  def machine_of(_none), do: nil

  @doc "The step a definition holds as its draft had it, `filled` the ids `put/1` filled."
  @spec out(map(), [String.t()]) :: map()
  def out(%{"id" => id, "settings" => %{} = settings} = step, filled) do
    case id in filled do
      true -> %{step | "settings" => Map.drop(settings, ["work", "machine"])}
      false -> step
    end
  end

  def out(step, _filled), do: step

  defp says?(draft), do: choices(draft) != []

  # A draft with a block of the wrong kind is built as it is, for its own error says which.
  defp whole?(data), do: is_list(data["steps"]) and is_map(data["metadata"] || %{})

  defp by_key(draft),
    do: for(%{"key" => key} = group <- List.wrap(draft["groups"]), into: %{}, do: {key, group})

  defp of_group(%{"group" => group, "type" => type} = step, by_key) do
    settings = step["settings"] || %{}

    with true <- is_map(settings),
         {choice, _name} <- up(by_key, group, []),
         %{} = said <- said(choice, type, settings) do
      Map.put(step, "settings", Map.merge(settings, said))
    else
      _says_so_itself -> step
    end
  end

  defp of_group(step, _by_key), do: step

  defp up(by_key, key, seen) do
    case {key in seen, by_key[key]} do
      {false, %{"runs_on" => "" <> choice} = group} when choice != "" ->
        {choice, group["name"] || key}

      {false, %{} = group} ->
        up(by_key, group["parent"], [key | seen])

      _none_or_looped ->
        nil
    end
  end

  defp said(@model, _type, _settings), do: nil
  defp said(@server, @session, _settings), do: nil

  defp said(machine, @session, settings) do
    if blank?(settings["machine"]) and blank?(settings["agent"]), do: %{"machine" => machine}
  end

  defp said(choice, type, settings) do
    if blank?(settings["work"]) and work?(type), do: work(choice)
  end

  defp work(@server), do: %{"work" => "server", "machine" => nil}
  defp work(machine), do: %{"work" => "mine", "machine" => machine}

  @doc "Whether a step of `type` says who does its work: an AI step whose settings have `work`."
  @spec work?(String.t()) :: boolean()
  def work?(type) do
    with {:ok, module} <- Plugins.fetch(:step_types, type),
         settings when is_atom(settings) and not is_nil(settings) <-
           Plugins.values(module).settings do
      settings |> struct() |> Map.has_key?(:work)
    else
      _no_such_step -> false
    end
  end

  defp blank?(value), do: value in [nil, ""]
end
