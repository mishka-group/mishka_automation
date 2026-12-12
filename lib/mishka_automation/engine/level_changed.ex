# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.LevelChanged do
  @moduledoc """
  The values of the `:level_changed` signal (`MishkaAutomation.Engine.Signals`) a person's level
  action emits, so an action and its master twin say them in one place:

      emit MishkaAutomation.Engine.Signals, :level_changed,
        fields: [workflow_id: :id, workflow_name: :name],
        values: LevelChanged.by_person(:raised, [:reason, :evidence, :until]),
        where: [changing(:level)]
  """

  import Ash.Expr, only: [arg: 1, actor: 1]
  import Ash.Resource.Change.Builtins, only: [previous: 1]

  @doc """
  The values for a workflow's level changed by a person (the actor) as `kind`: the level before,
  who changed it, and each of the action's `arguments` under its own name.
  """
  @spec by_person(atom(), [atom()]) :: keyword()
  def by_person(kind, arguments),
    do: [from: previous(:level), by_id: actor(:id), kind: kind] ++ by_name(arguments)

  defp by_name(arguments), do: Enum.map(arguments, &{&1, arg(&1)})
end
