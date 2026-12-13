# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.HubMcpPersonOnSite do
  @moduledoc """
  Holds a `MishkaAutomation.HubMcpPerson` to its own site: its MCP is one the row's site made, and
  its person belongs to that site (a master needs no list: a master always may). Two reads, by
  id: the MCP in the site's tenant and the person.
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.HubMcp
  alias MishkaCmsCore.Accounts.User

  @impl true
  def validate(changeset, _opts, _context) do
    site_id = changeset.tenant || Ash.Changeset.get_attribute(changeset, :site_id)
    mcp_id = Ash.Changeset.get_attribute(changeset, :mcp_id)
    user_id = Ash.Changeset.get_attribute(changeset, :user_id)

    cond do
      not (is_binary(site_id) and mcp_of?(mcp_id, site_id)) ->
        {:error, field: :mcp_id, message: gettext("This site has no such MCP.")}

      not person_of?(user_id, site_id) ->
        {:error, field: :user_id, message: gettext("Pick a person of this site.")}

      true ->
        :ok
    end
  end

  defp mcp_of?(mcp_id, site_id) when is_binary(mcp_id) do
    HubMcp
    |> Ash.Query.filter(id == ^mcp_id)
    |> Ash.exists?(authorize?: false, tenant: site_id)
  end

  defp mcp_of?(_mcp_id, _site_id), do: false

  defp person_of?(user_id, site_id) when is_binary(user_id) do
    match?({:ok, %{site_id: ^site_id}}, Ash.get(User, user_id, authorize?: false, tenant: nil))
  end

  defp person_of?(_user_id, _site_id), do: false
end
