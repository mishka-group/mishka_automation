# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.HubSignInPerson do
  @moduledoc """
  Refuses an agent's row (`MishkaAutomation.HubClient :sign_in`) whose person is not of the row's
  site, nor a master. Every site signs its OAuth tokens with one shared key, so a token's
  signature says nothing about the site: a token of one site's person named for another site
  makes no row there. One read of the person, on an agent's first call only.
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaCmsCore.Accounts.User

  @impl true
  def validate(changeset, _opts, _context) do
    site_id = changeset.tenant || Ash.Changeset.get_attribute(changeset, :site_id)
    user_id = Ash.Changeset.get_attribute(changeset, :user_id)

    with true <- is_binary(site_id) and is_binary(user_id),
         {:ok, %{site_id: person_site}} when person_site in [nil, site_id] <-
           Ash.get(User, user_id, authorize?: false) do
      :ok
    else
      _refused ->
        {:error, field: :user_id, message: gettext("This agent's person is not of this site.")}
    end
  end
end
