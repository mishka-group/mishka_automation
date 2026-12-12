# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.HubLimits do
  @moduledoc """
  Who besides staff may sign in to the MCP hub (#175, #176), as rows of the Limits part of
  Automation's Settings page, on `"automation:settings:limits"` as any extension's row
  (`MishkaAutomation.Settings.SiteLimits`): saved, checked, put back and gated with the rest. What
  each row means and what it ships with is `MishkaAutomation.Hub.Settings`.

    * agents may register themselves (off);
    * site users may connect agents (off);
    * one switch per group open to site users, "site users may use My account" (on for
      `account`, off for the rest), so a group an extension adds is a row at once;
    * agent keys for one site user (3, at most 20);
    * the longest life of a site user's key (90 days, at most 180).
  """

  use MishkaInstaller.Event.Hook, event: "automation:settings:limits", initial: %{priority: 20}
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Hub.{Catalog, Group, Settings}

  @impl true
  def call(%{rows: rows} = data) when is_list(rows), do: {:reply, %{data | rows: rows ++ rows()}}
  def call(data), do: {:reply, data}

  @doc "The hub's rows, one per setting and one per group open to site users."
  @spec rows() :: [map()]
  def rows do
    keys = Settings.keys()
    shipped = Settings.shipped()

    [
      %{
        name: "hub.registration",
        key: keys.registration,
        type: :boolean,
        label: gettext_noop("Agents may register themselves"),
        note:
          gettext_noop(
            "an agent with no metadata document of its own registers at /oauth/register"
          ),
        default: false,
        order: 300
      },
      %{
        name: "hub.site_users",
        key: keys.site_users,
        type: :boolean,
        label: gettext_noop("Site users may connect agents"),
        note: gettext_noop("anyone signed in to this site, to the groups switched on below"),
        default: false,
        order: 301
      },
      %{
        name: "hub.site_user_keys",
        key: keys.site_user_keys,
        type: :integer,
        label: gettext_noop("Agent keys for one site user"),
        unit: gettext_noop("keys"),
        min: 1,
        max: 20,
        default: shipped.site_user_keys,
        order: 320
      },
      %{
        name: "hub.site_user_days",
        key: keys.site_user_days,
        type: :integer,
        label: gettext_noop("Longest life of a site user's key"),
        unit: gettext_noop("days"),
        min: 1,
        max: 180,
        default: shipped.site_user_days,
        order: 321
      }
      | group_rows()
    ]
  end

  defp group_rows do
    for {%Group{open_to: :site_user, key: key} = group, index} <-
          Enum.with_index(Catalog.groups()) do
      %{
        name: "hub.site_user_group." <> key,
        key: Settings.group_key(key),
        type: :boolean,
        label: group.label,
        note: gettext_noop("a group of the MCP hub that site users may use"),
        default: key == "account",
        order: 302 + index
      }
    end
  end
end
