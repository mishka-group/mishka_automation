# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Tools.Arguments do
  @moduledoc """
  Whether the values a "Use a CMS tool" step hands its tool are ones the tool takes, asked while the
  workflow is a draft (`MishkaAutomation.Workflow.Draft.definition/3`), so a call that would always
  fail is never published nor tried:

    * a name the tool has no input for;
    * an input it refuses a call without (`MishkaAutomation.Tools.needed/2`) that is not there or is empty;
    * a value written in the step that the input's type does not take, `soon` for a number.

  A value that holds a `{{path}}` is judged by its name alone, since only a run knows it. A step's values
  go to an action of the CMS as they are, so its names are the action's own; a tool only the hub's
  plugins declare takes what its door takes (`MishkaAutomation.Hub.Tool.arranged/2`), under `input` too;
  one of an outside server what its schema says. No query.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias Ash.Resource.Info
  alias MishkaAutomation.Hub.{Catalog, Strict}
  alias MishkaAutomation.Hub.Tool, as: HubTool
  alias MishkaAutomation.Shapes
  alias MishkaAutomation.StepType.{Helpers, ToolCall}

  @doc """
  What is wrong with `args`, as the step keeps them, for the tool named `name`: one sentence, the
  first of the three, or nil. `outside` are the tools of the site's servers
  (`MishkaAutomation.Hub.Servers.site_tools/1`). nil for a tool nobody has, which is said elsewhere.
  """
  @spec wrong(String.t(), map() | nil, [HubTool.t()]) :: String.t() | nil
  def wrong(name, args, outside \\ []) do
    args = args || %{}

    case Enum.find(Catalog.tools() ++ outside, &(&1.name == name)) do
      nil -> nil
      tool -> unknown(tool, args) || missing(tool, args) || refused(tool, args)
    end
  end

  defp unknown(tool, args) do
    case names(tool, args) do
      :any ->
        nil

      {[], _taken} ->
        nil

      {unknown, []} ->
        plain(
          "default",
          gettext_noop("Its tool {$tool} takes no values, but it is handed: {$unknown}"),
          tool: tool.name,
          unknown: Strict.names(unknown)
        )

      {unknown, taken} ->
        plain(
          "default",
          gettext_noop("Its tool {$tool} has no input {$unknown}. It takes: {$taken}"),
          tool: tool.name,
          unknown: Strict.names(unknown),
          taken: Enum.join(taken, ", ")
        )
    end
  end

  # The names it does not take and those it does, or `:any` for a server that does not say.
  defp names(%{server_id: id, input_schema: schema}, args) when is_binary(id) do
    case Shapes.to_data(schema || %{}) do
      %{"additionalProperties" => false, "properties" => %{} = properties} ->
        taken = Map.keys(properties)
        {Map.keys(args) -- taken, taken}

      _takes_others ->
        :any
    end
  end

  defp names(tool, args) do
    case ToolCall.by_door?(tool.name) do
      true ->
        case HubTool.arranged(tool, args) do
          {:unknown, unknown, _sent} -> {unknown, own_names(tool)}
          _arranged_or_a_value -> :any
        end

      false ->
        said = for {input, _type} <- inputs(tool), input != site_field(tool), do: input
        {Map.keys(args) -- Enum.map(taken(tool), &to_string/1), said}
    end
  end

  # The door's own names: those of the tool's action, else the options a read is asked with.
  defp own_names(tool) do
    %{"properties" => properties} = HubTool.schema(tool)

    (get_in(properties, ["input", "properties"]) || Map.delete(properties, "input"))
    |> Map.keys()
    |> List.delete(site_field(tool))
  end

  defp taken(%{resource: resource, action: name} = tool) do
    keys = for key <- Info.action_inputs(resource, name), is_atom(key), do: key
    if record?(tool), do: [:id | keys], else: keys
  end

  # What a person may hand it, by name, each with its type and constraints; the record's id first.
  defp inputs(%{resource: resource, action: name} = tool) do
    action = Info.action(resource, name)
    accepted = for key <- Map.get(action, :accept) || [], do: Info.attribute(resource, key)
    own = for %{public?: true} = input <- accepted ++ action.arguments, do: typed(input)

    if record?(tool), do: [{"id", Info.attribute(resource, :id)} | own], else: own
  end

  defp typed(input), do: {to_string(input.name), input}

  defp site_field(%{resource: resource}),
    do: resource |> Info.multitenancy_attribute() |> to_string()

  defp record?(%{resource: resource, action: name}),
    do: match?(%{type: type} when type in [:update, :destroy], Info.action(resource, name))

  defp missing(tool, args) do
    case Enum.reject(HubTool.needed(tool), &handed?(tool, args, &1)) do
      [] ->
        nil

      missing ->
        plain(
          "default",
          gettext_noop("Its tool {$tool} is not given what it needs: {$inputs}"),
          tool: tool.name,
          inputs: Strict.names(missing)
        )
    end
  end

  defp handed?(tool, args, name),
    do:
      given?(args[name]) or
        (is_map(args["input"]) and ToolCall.by_door?(tool.name) and given?(args["input"][name]))

  defp given?(text) when is_binary(text), do: String.trim(text) != ""
  defp given?(value), do: value != nil

  defp refused(%{server_id: nil, resource: resource} = tool, args) when resource != nil do
    case not ToolCall.by_door?(tool.name) and Enum.find(inputs(tool), &misfit?(&1, args)) do
      {name, _input} ->
        plain(
          "default",
          gettext_noop("Its tool {$tool} does not take \"{$value}\" as {$input}"),
          tool: tool.name,
          value: args[name] |> written() |> String.slice(0, 80),
          input: name
        )

      _none ->
        nil
    end
  end

  defp refused(_outside_or_by_the_door, _args), do: nil

  defp misfit?({_name, nil}, _args), do: false

  defp misfit?({name, %{type: type, constraints: constraints}}, args) do
    value = args[name]

    given?(value) and not Helpers.from_run?(value) and not fits?(type, value, constraints)
  end

  defp fits?(type, value, constraints) do
    case Ash.Type.cast_input(type, value, constraints) do
      {:ok, cast} -> match?({:ok, _kept}, Ash.Type.apply_constraints(type, cast, constraints))
      _refused -> false
    end
  end

  defp written(value) when is_binary(value), do: value
  defp written(value), do: JSON.encode!(value)
end
