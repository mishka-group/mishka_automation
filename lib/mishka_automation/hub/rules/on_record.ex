# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Rules.OnRecord do
  @moduledoc """
  Whether a tool's own rule holds for the record a call changes, as that record is now: a published
  post's update asks first though the call says nothing of `status`
  (`MishkaAutomation.Hub.Rules.called/6`). Its `rule_on` says which values those are; the rule of an
  extension that names none yet is about the record by its `rule_when`, as before.

  One read of the attributes the rule names and no others, through the read the call itself finds its
  record with (`MishkaAutomation.Hub.Tool.read_action/1`), with the call's person and site. What the
  read answers decides:

    * the record: the rule holds when one of those attributes has one of its values;
    * no record, an id that is no id, or one the person may not read: it does not hold. The action
      answers such a call as it always did, so nothing is told of a record they may not see;
    * any other failure, or an attribute hidden from the person: it holds, since nobody knows.

  Asked of nothing else: an action that makes a record or changes none, and an input that is no
  attribute of the record, cost no query and do not hold.
  """

  require Logger

  alias Ash.Resource.Info
  alias MishkaAutomation.Hub.Error.Raised
  alias MishkaAutomation.Hub.{Rule, Tool}

  @typedoc "The record a call names: its `id` and the Ash options the call runs with."
  @type named :: {term(), keyword()}

  @doc "Whether `rule` holds for the record `tool` would change; see the moduledoc."
  @spec holds?(Rule.t(), map(), named()) :: boolean()
  def holds?(%Rule{} = rule, tool, {id, opts}) do
    with [_one | _more] = names <- names(rule, tool),
         {:ok, key, id} <- key(tool.resource, id) do
      tool.resource
      |> Ash.Query.for_read(read_action(tool), %{}, opts)
      |> Ash.Query.do_filter([{key, id}])
      |> Ash.Query.select(names)
      |> Ash.read_one()
      |> held(rule, names, tool)
    else
      _nothing_to_read -> false
    end
  end

  @doc """
  The attributes of the record `tool` changes that `rule` is about: none for an action that changes
  no record. No query.
  """
  @spec names(Rule.t(), map()) :: [atom()]
  def names(%Rule{} = rule, %{resource: resource, action: action})
      when is_atom(resource) and not is_nil(resource) and is_atom(action) and not is_nil(action) do
    with %{} = values <- Rule.about(rule),
         %{type: type} when type in [:update, :destroy] <- Info.action(resource, action) do
      for %{name: name} <- Info.attributes(resource),
          is_map_key(values, Atom.to_string(name)),
          do: name
    else
      _changes_no_record -> []
    end
  end

  def names(_rule, _tool), do: []

  defp key(resource, id) do
    with [key] <- Info.primary_key(resource),
         %{type: type, constraints: constraints} <- Info.attribute(resource, key),
         {:ok, cast} when not is_nil(cast) <- Ash.Type.cast_input(type, id, constraints) do
      {:ok, key, cast}
    else
      _no_id -> :error
    end
  end

  defp read_action(%Tool{} = tool), do: Tool.read_action(tool) || primary(tool)
  defp read_action(tool), do: primary(tool)

  defp primary(%{resource: resource}), do: Info.primary_action!(resource, :read).name

  defp held({:ok, nil}, _rule, _names, _tool), do: false

  defp held({:ok, record}, rule, names, _tool) do
    now = Map.new(names, &{&1, Map.fetch!(record, &1)})
    Enum.any?(now, &hidden?/1) or Rule.holds_on?(rule, now)
  end

  defp held({:error, %Ash.Error.Forbidden{}}, _rule, _names, _tool), do: false

  defp held({:error, error}, _rule, _names, tool) do
    Logger.warning(
      "[MishkaAutomation.Hub] the record a call of #{tool.name} changes could not be read, so its rule holds: #{Raised.kinds(error)}"
    )

    true
  end

  defp hidden?({_name, %Ash.ForbiddenField{}}), do: true
  defp hidden?(_shown), do: false
end
