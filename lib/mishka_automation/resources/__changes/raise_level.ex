# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.RaiseLevel do
  @moduledoc """
  Raises a live workflow's level one step, to `:level`, until `:until`: a day after now and at
  most three months ahead (`MishkaAutomation.Workflow.Trust.latest_end/1`); a raise without
  an end cannot open. The draft's own level follows, so the next publish keeps it, and the reason
  is kept as the level's why. A draft, a paused or an archived workflow, or a jump of more than
  one level, is refused.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias MishkaAutomation.Resources.Changes.Draft
  alias MishkaAutomation.Workflow.Trust

  @impl true
  def change(changeset, _opts, _context) do
    level = Changeset.get_argument(changeset, :level)
    until = Changeset.get_argument(changeset, :until)

    case refusal(changeset.data, level, until) do
      nil -> raise_to(changeset, level, until)
      message -> Changeset.add_error(changeset, field: :level, message: message)
    end
  end

  defp refusal(%{state: state}, _level, _until) when state != :active,
    do: gettext("Only a live workflow can go up a level.")

  defp refusal(%{level: current}, level, _until) when level != current + 1,
    do:
      gettext("A level goes up one step at a time, from %{from} to %{to}.",
        from: current,
        to: current + 1
      )

  defp refusal(_workflow, _level, until) do
    now = DateTime.utc_now()
    longest = Trust.latest_end(now)

    cond do
      DateTime.compare(until, now) != :gt ->
        gettext("The raise must end on a day still to come.")

      DateTime.compare(until, longest) == :gt ->
        gettext("Three months is the longest a raise may last.")

      true ->
        nil
    end
  end

  defp raise_to(changeset, level, until) do
    draft = put_in(changeset.data.draft, [Access.key("limits", %{}), "level"], level)

    changeset
    |> Draft.put(draft)
    |> Changeset.force_change_attributes(%{
      level: level,
      level_reason: Changeset.get_argument(changeset, :reason),
      level_until: until
    })
  end
end
