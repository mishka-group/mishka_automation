# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Checks.OwnRow do
  @moduledoc """
  The row is the actor's own: one of its columns `by:` holds their id, or one
  of a relation's (`relation: :column`). It is what opens a record
  that belongs to one person alone, such as their captures, the files they asked for or their
  agent keys, to that person.

      authorize_if {OwnRow, by: [:user_id]}
      authorize_if {OwnRow, by: [:user_id, :made_by_id]}
      authorize_if {OwnRow, by: [work: :user_id]}

  It holds for the person themselves: on a page, in their API and over their own agent key. A run
  acts for them, and other people read what it hands on, so a row is nobody's own in a run
  (`MishkaAutomation.Engine.Origin.in_run?/2`, ADR 0037): there only what else the policy names, a
  permission, opens it.
  """

  use Ash.Policy.FilterCheck

  alias MishkaAutomation.Engine.Origin

  @impl true
  def describe(opts), do: "the row is the actor's own (#{inspect(opts[:by])})"

  @impl true
  def filter(nil, _authorizer, _opts), do: expr(false)

  def filter(actor, authorizer, opts) do
    case Origin.in_run?(actor, authorizer) do
      true -> expr(false)
      false -> Enum.reduce(opts[:by], expr(false), &expr(^&2 or ^column(&1) == ^actor(:id)))
    end
  end

  defp column({relation, name}), do: ref([relation], name)
  defp column(name), do: ref(name)
end
