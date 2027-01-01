# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.HubRemind do
  @moduledoc """
  Tells the maker of an access key (else the person it acts as) in the bell that it ends within
  14 days (`MishkaAutomation.HubClient :remind`), through the core's `MishkaCmsCore.Notify`, as
  the notice `automation:hub:key_ending` (a switch of `MishkaAutomation.Hooks.NoticeSettings`).
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext
  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.SiteClock
  alias MishkaCmsCore.Notify

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.after_action(changeset, fn _changeset, client ->
      Notify.deliver(
        %{
          type: "automation:hub:key_ending",
          title: gettext_noop("An MCP key ends soon"),
          body:
            plain("default", gettext_noop("The MCP key {$name} ({$prefix}…) ends on {$date}."),
              name: client.name,
              prefix: client.prefix,
              date: SiteClock.text(client.ends_at, "%Y-%m-%d", client)
            ),
          icon: "hero-key",
          severity: :warn,
          link: "/admin/dashboard/automation/hub",
          source: "mishka_automation",
          metadata: %{"hub_client_id" => client.id}
        },
        user: client.made_by_id || client.user_id,
        site_id: client.site_id
      )

      {:ok, client}
    end)
  end
end
