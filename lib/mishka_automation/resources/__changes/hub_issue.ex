# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.HubIssue do
  @moduledoc """
  What a new `MishkaAutomation.HubClient` takes from whoever makes it: its maker (`made_by_id`),
  whom it acts as (`user_id`, the maker unless the `user_id` argument names another, which
  `MishkaAutomation.Resources.Validations.HubActsAs` then checks) and its end, `ends_in_days`
  from now: the site's days for a new key when not given (`MishkaAutomation.Hub.Settings`, 90
  unless set).
  """

  use Ash.Resource.Change

  alias MishkaAutomation.Hub.Settings, as: HubSettings

  @impl true
  def change(changeset, _opts, %{actor: %{id: actor_id}}) do
    days =
      Ash.Changeset.get_argument(changeset, :ends_in_days) ||
        HubSettings.key_defaults(changeset.tenant).ends_in_days

    user_id = Ash.Changeset.get_argument(changeset, :user_id) || actor_id

    changeset
    |> Ash.Changeset.force_change_attribute(:made_by_id, actor_id)
    |> Ash.Changeset.force_change_attribute(:user_id, user_id)
    |> Ash.Changeset.force_change_attribute(
      :ends_at,
      DateTime.add(DateTime.utc_now(), days, :day)
    )
  end

  def change(changeset, _opts, _context),
    do: Ash.Changeset.add_error(changeset, Ash.Error.Forbidden.exception([]))
end
