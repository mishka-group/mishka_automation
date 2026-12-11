# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.ConnectionWarn do
  @moduledoc """
  "Warn me N days before it ends" on a connection's Settings tab (`warn_days` of
  `MishkaAutomation.Connection`): when the days or the end date change and both are set, the
  connection's reminder (`remind_at`, `remind_to`) is kept for that many days before it ends, for
  the person who saves it, or now when that day has passed. The `:remind` trigger sends it as it
  sends a "Remind me" (`MishkaAutomation.Resources.Changes.ConnectionRemind`). Clearing the days
  leaves a reminder that was asked for as it is.
  """

  use Ash.Resource.Change

  alias Ash.Changeset

  @impl true
  def change(changeset, _opts, context) do
    changed? =
      Changeset.changing_attribute?(changeset, :warn_days) or
        Changeset.changing_attribute?(changeset, :ends_at)

    days = Changeset.get_attribute(changeset, :warn_days)
    ends_at = Changeset.get_attribute(changeset, :ends_at)

    case {changed?, days, ends_at} do
      {true, days, %DateTime{} = ends_at} when is_integer(days) ->
        now = changeset.context[:now] || DateTime.utc_now()
        at = Enum.max([DateTime.add(ends_at, -days, :day), now], DateTime)
        to = (context.actor && context.actor.id) || Changeset.get_attribute(changeset, :owner_id)
        Changeset.force_change_attributes(changeset, remind_at: at, remind_to_id: to)

      _unchanged ->
        changeset
    end
  end
end
