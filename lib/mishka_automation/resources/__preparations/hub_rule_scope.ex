# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Preparations.HubRuleScope do
  @moduledoc """
  Keeps a read of `MishkaAutomation.HubRule` to the rules of the request's site and All sites'
  (no site): the hub page of one site lists both, All sites' locked. A read with no tenant keeps
  All sites' alone.
  """

  use Ash.Resource.Preparation

  require Ash.Query

  @impl true
  def prepare(%{tenant: nil} = query, _opts, _context),
    do: Ash.Query.filter(query, is_nil(site_id))

  def prepare(%{tenant: tenant} = query, _opts, _context) do
    site_id = Ash.ToTenant.to_tenant(tenant, query.resource)
    Ash.Query.filter(query, is_nil(site_id) or site_id == ^site_id)
  end
end
