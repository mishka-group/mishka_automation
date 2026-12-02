# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.SiteOfMaster do
  @moduledoc """
  A master's create names the site it writes for (`site_id`), and the rest of the action reads
  that site as its tenant, as `MishkaCmsCore.Runtime.Resources.Changes.TenantFromSite` does for a
  `:master_create`. A master on All sites picks the site in the form itself (a restricted Site
  field), so one form, and one action, serves a master and a site's admin.

  Only a master (an actor with no site, acting under no tenant) may name a site; anyone else is
  refused, so a site user cannot write into another site. With no site named, the action keeps
  the tenant it was given. Put it first, so every change after it reads the site.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset

  @impl true
  def change(changeset, _opts, context) do
    case {Changeset.get_argument(changeset, :site_id), changeset.tenant, context.actor} do
      {nil, _tenant, _actor} ->
        changeset

      {site_id, nil, %{site_id: nil}} ->
        Changeset.set_tenant(changeset, site_id)

      {site_id, site_id, _actor} ->
        changeset

      _other ->
        Changeset.add_error(changeset,
          field: :site_id,
          message: gettext("Only a master may pick the site.")
        )
    end
  end
end
