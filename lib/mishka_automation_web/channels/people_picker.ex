# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Channels.PeoplePicker do
  @moduledoc """
  The picker of the people a link code can be made for
  (`MishkaAutomation.Resources.Fragments.ChannelLinkCodeAdmin`): those of the account's site, and the
  person who makes it, by address. Whether they may is asked when it is made.
  """

  require Ash.Query

  @doc "The people of the site in the form's `defaults`, and who is signed in."
  @spec of_site(Ash.Query.t(), map()) :: Ash.Query.t()
  def of_site(query, %{current_user: %{id: id}} = state) do
    site_id = (Map.get(state, :defaults) || %{})[:site_id]

    query
    |> Ash.Query.filter(site_id == ^site_id or id == ^id)
    |> Ash.Query.sort(email: :asc, id: :asc)
  end
end
