# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Guard.Ahead do
  @moduledoc """
  Which steps of a workflow will read words from outside, told before it ever ran (#390): the editor's Audit and
  the check of a memory workflow ask it. It follows the marks of `MishkaAutomation.Guard.Words` through the steps as
  the engine does, from the starts and the steps whose type says that they bring such words, or may.

  What only a run knows, such as who caused an event or wrote an issue, counts as from outside here. `trusted` names the
  sources the site trusts (`MishkaAutomation.Guard.Trusted.of/3`), none when it is left out. No query.
  """

  alias MishkaAutomation.Guard.{Floor, Trusted, Words}
  alias MishkaAutomation.Plugins
  alias MishkaAutomation.Resources.Actions.Fire
  alias MishkaAutomation.StepType
  alias MishkaAutomation.Triggers.Events
  alias MishkaAutomation.Trust.Gate
  alias MishkaAutomation.Workflow.Trigger

  @doc "The marks each step of `definition` (string keys) will read, by its id; a step that reads none is left out."
  @spec read(map(), String.t() | nil, Trusted.t()) :: %{String.t() => [Words.mark()]}
  def read(definition, site_id, trusted \\ Trusted.none()),
    do: definition |> ahead(site_id, trusted) |> elem(0)

  @doc """
  The steps of `definition` that may ask a person because of words from outside (`MishkaAutomation.Guard.Floor.held/2`), by
  their id, each with the marks that hold it.
  """
  @spec held(map(), String.t() | nil, Trusted.t()) :: %{String.t() => [Words.mark()]}
  def held(definition, site_id, trusted \\ Trusted.none()) do
    for {id, %{held: [_one | _more] = marks}} <- steps(definition, site_id, trusted),
        into: %{},
        do: {id, marks}
  end

  @typedoc "What is known of a step that will read words from outside: the marks it `read`, those that `held` it, and its `hold`."
  @type step :: %{read: [Words.mark()], held: [Words.mark()], hold: Floor.hold()}

  @doc "Each step of `definition` that will read words from outside, by its id (`t:step/0`)."
  @spec steps(map(), String.t() | nil, Trusted.t()) :: %{String.t() => step()}
  def steps(definition, site_id, trusted \\ Trusted.none()) do
    {read, given} = ahead(definition, site_id, trusted)
    steps = List.wrap(definition["steps"])

    for %{"id" => id} = step <- steps, is_map_key(read, id), into: %{} do
      hold = Floor.hold(step, Gate.of(step, site_id), site_id)
      at = %{given: given, read: read[id], steps: steps, site_id: site_id, ahead: true}
      {id, %{read: read[id], held: Floor.held(hold, at), hold: hold}}
    end
  end

  defp ahead(definition, site_id, trusted) do
    steps = List.wrap(definition["steps"])

    definition["triggers"]
    |> List.wrap()
    |> Stream.with_index(1)
    |> Enum.reduce([], fn {trigger, place}, marks ->
      source = trusted.starts[Trigger.key(trigger, place)]
      Words.union(marks, started(trigger, site_id, source))
    end)
    |> then(
      &follow(
        steps,
        %{"touched" => %{"input" => &1}, "steps" => %{}},
        length(steps),
        trusted.connections
      )
    )
  end

  defp started(%{"type" => "event", "settings" => settings}, site_id, _source) do
    case Events.may_bring?((settings || %{})["event"], site_id) do
      true -> [Words.mark("event")]
      false -> []
    end
  end

  defp started(%{"type" => type} = trigger, _site_id, source),
    do: type |> Fire.type() |> Words.of_start(type, trigger["settings"], nil, [], source)

  defp started(_no_type, _site_id, _source), do: []

  # A step may read one that comes after it in the list, so it goes round until nothing new is marked.
  defp follow(steps, given, left, connections) do
    read =
      for step <- steps, marks = Words.read_by(step, given), into: %{}, do: {step["id"], marks}

    answers =
      for step <- steps, into: %{}, do: {step["id"], answer(step, read[step["id"]], connections)}

    items =
      for %{"type" => "for_each", "id" => id} <- steps, mark <- read[id], uniq: true, do: mark

    next = %{"touched" => Map.put(given["touched"], "item", items), "steps" => answers}

    case next == given or left == 0 do
      true -> {Map.reject(read, fn {_id, marks} -> marks == [] end), next}
      false -> follow(steps, next, left - 1, connections)
    end
  end

  defp answer(%{"type" => type} = step, read, connections) do
    own =
      if Words.door?(step),
        do: [Words.mark(type, nil, step["id"], through(step, connections))],
        else: []

    Words.kept_on(%{}, %{touched: Words.union(own, read), typed: typed(step), brought: own})
  end

  defp through(_step, connections) when connections == %{}, do: nil

  defp through(step, connections) do
    with "" <> _name = name <- StepType.through(step), do: connections[String.downcase(name)]
  end

  defp typed(%{"type" => type} = step) do
    with {:ok, module} <- Plugins.fetch(:step_types, type),
         true <- function_exported?(module, :typed, 1) do
      (step["settings"] || %{}) |> module.typed() |> Map.keys()
    else
      _says_none -> []
    end
  end
end
