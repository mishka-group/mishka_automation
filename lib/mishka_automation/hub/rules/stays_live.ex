# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Rules.StaysLive do
  @moduledoc """
  Whether a record that is live stays live after a call, as far as the call and the action tell: what a
  key trusted with what is live may change alone (ADR 0098, `MishkaAutomation.Hub.Rules.called/6`).

  "Live" is what the tool's own rule says it is about its record (`MishkaAutomation.Hub.Rule.about/1`):
  `on: [status: ["published", "scheduled"]]` makes those two the live ones. The record stays live when
  nothing gives one of those fields another value:

    * not the call: a value that is not a live one, an emptied field too;
    * not the action by itself: a default, or a change that names the field (`set_attribute`,
      `atomic_update`), with another value or one nobody knows before it runs;
    * and the action is a change of the record, not its removal.

  When it can't be told, the answer is false, so the call asks. An action whose own code changes such a
  field without naming it can't be seen here: its extension gives it a plain `:ask`, which is never left
  out. No query: read from the call and the compiled resource.
  """

  alias Ash.Resource.Change.SetAttribute
  alias Ash.Resource.Info
  alias MishkaAutomation.Hub.Rule

  @doc """
  Whether the record stays live: `given` is the call's input as the action takes it, with the defaults of
  what it leaves out, and `unknown` names the inputs whose value nobody knows before the action runs.
  """
  @spec stays?(
          Rule.t(),
          %{
            required(:resource) => module(),
            required(:action) => atom(),
            optional(atom()) => term()
          },
          %{String.t() => term()},
          [String.t()]
        ) :: boolean()
  def stays?(%Rule{} = rule, tool, given, unknown) do
    live = Rule.about(rule)
    fields = Map.keys(live)
    given = given |> Map.take(fields) |> Enum.to_list()

    case set_by(tool, fields) do
      {:ok, set} ->
        Enum.all?(given ++ set, &live?(&1, rule, live)) and fields -- unknown == fields

      :error ->
        false
    end
  end

  defp live?({field, value}, rule, live),
    do: Rule.holds_for?(%{rule | when: Map.take(live, [field])}, %{field => value})

  # What the action, and its twin for a master, sets of `fields` by itself: `:error` for an action that
  # is no update, and for a value that is known only when it runs.
  defp set_by(%{resource: resource, action: action} = tool, fields) do
    actions =
      for name <- Enum.uniq([action, Map.get(tool, :master_action) || action]),
          do: Info.action(resource, name)

    case Enum.all?(actions, &match?(%{type: :update}, &1)) do
      true ->
        actions
        |> Enum.flat_map(& &1.changes)
        |> Enum.concat(Info.changes(resource, :update))
        |> Enum.flat_map(&sets(&1, fields))
        |> known()

      false ->
        :error
    end
  end

  defp sets(%{change: {module, opts}}, fields) when is_list(opts) do
    with true <- Keyword.keyword?(opts),
         field = to_string(opts[:attribute]),
         true <- field in fields do
      [{field, set(module, opts[:value])}]
    else
      _names_none_of_them -> []
    end
  end

  defp sets(_validation, _fields), do: []

  defp set(SetAttribute, value) when is_atom(value) or is_binary(value) or is_number(value),
    do: value

  defp set(_module, _value), do: :unknown

  defp known(sets),
    do: if(Enum.any?(sets, &match?({_field, :unknown}, &1)), do: :error, else: {:ok, sets})
end
