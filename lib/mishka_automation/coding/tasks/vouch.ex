# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Tasks.Vouch do
  @moduledoc """
  Keeps a person's yes for one coding task with work from outside: they gave it to one machine by name, so that
  machine may take it without a strict sandbox (`MishkaAutomation.Coding.Tasks`). It says who and
  when, and it is for that machine alone. The task stays from outside in every other way.

  A machine with a strict sandbox needs no yes, and a task given to an agent without naming its machine has
  none. Giving the task away again drops the last one. One query, none for work of the site's own.
  """

  use Ash.Resource.Change

  alias Ash.Changeset
  alias MishkaAutomation.Coding.Tasks
  alias MishkaAutomation.CodingMachine

  @impl true
  def change(changeset, _opts, %{actor: actor}) do
    Changeset.before_action(changeset, fn changeset ->
      Changeset.force_change_attributes(changeset, vouch(machine(changeset), actor))
    end)
  end

  defp machine(%{data: %{outside: false}}), do: nil

  defp machine(changeset) do
    with id when is_binary(id) <- Changeset.get_attribute(changeset, :machine_id),
         %CodingMachine{} = machine <-
           Ash.get!(CodingMachine, id,
             tenant: changeset.data.site_id,
             authorize?: false,
             not_found_error?: false
           ),
         false <- Tasks.strict?(machine) do
      machine
    else
      _no_yes_needed -> nil
    end
  end

  defp vouch(nil, _actor), do: %{vouched_machine_id: nil, vouched_by_id: nil, vouched_at: nil}

  defp vouch(machine, actor),
    do: %{
      vouched_machine_id: machine.id,
      vouched_by_id: actor && actor.id,
      vouched_at: DateTime.utc_now()
    }
end
