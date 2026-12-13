# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Settings do
  @moduledoc """
  Who may sign in to a site's MCP hub besides its staff (#175, #176; owner, 2026-12-12). Each is
  one value of the core's settings, the site's own or, unset, every site's
  (`MishkaCmsCore.Settings.get/3`, lookups in the settings cache, no query). They are rows of the
  Limits part of Automation's Settings page, under "MCP hub" (`MishkaAutomation.Hooks.HubLimits`
  on `"automation:settings:limits"`), so they are saved, checked and gated as every limit is:

  | Row | Key | Default |
  |---|---|---|
  | Agents may register themselves (`POST /oauth/register`) | `automation.hub.registration` | off |
  | Site users may connect agents | `automation.hub.site_users` | off |
  | Site users may use the group `<key>` | `automation.hub.site_user_group.<key>` | on for `account`, off for the rest |
  | Agent keys for one site user | `automation.hub.site_user_keys` | 3 |
  | Longest life of a site user's key | `automation.hub.site_user_days` | 90 days |

  A site user is anyone who is not a master and holds nothing under `admin:dashboard`
  (`MishkaAutomation.Hub.Caller.staff?/1`). With "site users" off, every key and sign-in of such
  a person stops on its next call, and a group switch counts only for a group open to site users
  (`MishkaAutomation.Hub.Group`, `open_to: :site_user`), one row each.
  """

  alias MishkaAutomation.Hub.{Catalog, Group}
  alias MishkaCmsCore.Settings

  @registration "automation.hub.registration"
  @site_users "automation.hub.site_users"
  @group "automation.hub.site_user_group."
  @keys "automation.hub.site_user_keys"
  @days "automation.hub.site_user_days"
  @shipped %{site_user_keys: 3, site_user_days: 90}
  @longest_days 180

  @typedoc "A site's hub settings, as `get/1` reads them."
  @type t :: %{
          registration: boolean(),
          site_users: boolean(),
          site_user_groups: [String.t()],
          site_user_keys: pos_integer(),
          site_user_days: pos_integer()
        }

  @doc "The settings key of each value; `group_key/1` names a group's own."
  @spec keys() :: %{atom() => String.t()}
  def keys,
    do: %{
      registration: @registration,
      site_users: @site_users,
      site_user_keys: @keys,
      site_user_days: @days
    }

  @doc "The settings key of whether site users may use the group `key`."
  @spec group_key(String.t()) :: String.t()
  def group_key(key) when is_binary(key), do: @group <> key

  @doc "What each number ships with: 3 keys, 90 days."
  @spec shipped() :: %{site_user_keys: pos_integer(), site_user_days: pos_integer()}
  def shipped, do: @shipped

  @doc "Every hub setting of `site_id`, each its default unless set."
  @spec get(String.t() | nil) :: t()
  def get(site_id) do
    %{
      registration: registration?(site_id),
      site_users: site_users?(site_id),
      site_user_groups: site_user_groups(site_id),
      site_user_keys: site_user_keys(site_id),
      site_user_days: site_user_days(site_id)
    }
  end

  @doc "Whether agents may register themselves on `site_id` (`POST /oauth/register`); off unless set."
  @spec registration?(String.t() | nil) :: boolean()
  def registration?(site_id), do: Settings.get(@registration, false, site_id) == true

  @doc "Whether the site users of `site_id` may make keys and sign agents in; off unless set."
  @spec site_users?(String.t() | nil) :: boolean()
  def site_users?(site_id), do: Settings.get(@site_users, false, site_id) == true

  @doc """
  The keys of the groups `site_id` opens to its users: of the groups open to site users, those
  whose switch is on (`account` unless set).
  """
  @spec site_user_groups(String.t() | nil) :: [String.t()]
  def site_user_groups(site_id) do
    for key <- open_keys(),
        Settings.get(group_key(key), key == "account", site_id) == true,
        do: key
  end

  @doc "How many live keys one site user of `site_id` may have (3 unless set)."
  @spec site_user_keys(String.t() | nil) :: pos_integer()
  def site_user_keys(site_id),
    do: positive(Settings.get(@keys, nil, site_id), @shipped.site_user_keys)

  @doc """
  The longest life, in days, of a site user's key on `site_id`: 90 unless set, and never more than
  180, the longest any key lives (`MishkaAutomation.HubClient`).
  """
  @spec site_user_days(String.t() | nil) :: pos_integer()
  def site_user_days(site_id),
    do: min(positive(Settings.get(@days, nil, site_id), @shipped.site_user_days), @longest_days)

  @doc "Whether a site user of `site_id` may use the group `group`: the switch and the group's own."
  @spec open_to_site_users?(String.t() | nil, Group.t() | String.t()) :: boolean()
  def open_to_site_users?(site_id, %Group{key: key}), do: open_to_site_users?(site_id, key)

  def open_to_site_users?(site_id, key) when is_binary(key),
    do: site_users?(site_id) and key in site_user_groups(site_id)

  @doc "The keys of every group a site may open to its users (`open_to: :site_user`)."
  @spec open_keys() :: [String.t()]
  def open_keys, do: for(%Group{open_to: :site_user, key: key} <- Catalog.groups(), do: key)

  @doc "The groups `site_id` opens to its users, in the hub's order; none while site users are off."
  @spec site_user_group_list(String.t() | nil) :: [Group.t()]
  def site_user_group_list(site_id) do
    case site_users?(site_id) do
      true ->
        opened = site_user_groups(site_id)
        for %Group{key: key} = group <- Catalog.groups(), key in opened, do: group

      false ->
        []
    end
  end

  defp positive(value, _default) when is_integer(value) and value > 0, do: value
  defp positive(_value, default), do: default
end
