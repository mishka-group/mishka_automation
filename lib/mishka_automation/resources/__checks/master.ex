# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Checks.Master do
  @moduledoc """
  The actor is a master: a user of no site, or a master a page hands as the admin of the site they
  picked (`MishkaCmsCore.Accounts.AdminSite.master?/1`), who keeps every master's power there.

      authorize_if MishkaAutomation.Resources.Checks.Master

  `actor_attribute_equals(:site_id, nil)` asks only the first; a master who picked a site has
  that site's `site_id` and fails it.
  """

  use Ash.Policy.SimpleCheck

  @impl true
  def describe(_opts), do: "actor is a master"

  @impl true
  def match?(actor, _context, _opts), do: MishkaCmsCore.Accounts.AdminSite.master?(actor)
end
