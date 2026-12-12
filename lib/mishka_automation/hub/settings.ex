# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Settings do
  @moduledoc """
  Who may sign in to a site's MCP hub besides its staff (#175, #176; owner, 2026-12-12). Each is
  one value of the core's settings for that site only (`MishkaCmsCore.Settings.get_own/3`, two
  lookups in the settings cache, no query), written on Automation's Settings page, part "MCP hub
  sign-in" (`MishkaAutomationWeb.Settings.Hub`), and gated like every `automation.` key
  (`MishkaAutomation.Hooks.AutomationSettings`):

  | Setting | Key | Default |
  |---|---|---|
  | Agents may register themselves (`POST /oauth/register`) | `automation.hub.registration` | off |
  | Site users may make their own keys and sign their agents in | `automation.hub.site_users` | off |
  | The groups open to site users | `automation.hub.site_user_groups` | `["account"]` |
  | Keys for one site user at most | `automation.hub.site_user_keys` | 3 |
  | The longest life of a site user's key, in days | `automation.hub.site_user_days` | 90 |

  A site user is anyone who is not a master and holds nothing under `admin:dashboard`
  (`MishkaAutomation.Hub.Caller.staff?/1`). With "site users" off, every key and sign-in of
  such a person stops on its next call, and only a group open to site users
  (`MishkaAutomation.Hub.Group`, `open_to: :site_user`) can ever be named in the list.

  ## Telemetry

    * `[:mishka_cms, :automation_hub, :settings_saved]` when a site's hub settings were saved, with
      the metadata `:site_id`, `:actor_id` and `:outcome` (`:saved` or `:refused`).
  """

  alias MishkaAutomation.Hub.{Catalog, Group}
  alias MishkaCmsCore.Settings

  @registration "automation.hub.registration"
  @site_users "automation.hub.site_users"
  @groups "automation.hub.site_user_groups"
  @keys "automation.hub.site_user_keys"
  @days "automation.hub.site_user_days"
  @saved [:mishka_cms, :automation_hub, :settings_saved]

  @typedoc "A site's hub settings, as `get/1` reads them."
  @type t :: %{
          registration: boolean(),
          site_users: boolean(),
          site_user_groups: [String.t()],
          site_user_keys: pos_integer(),
          site_user_days: pos_integer()
        }

  @doc "The telemetry event of saved hub settings, see the moduledoc."
  @spec saved_event() :: [atom()]
  def saved_event, do: @saved

  @doc "The settings key of each value, by its name in `t:t/0`."
  @spec keys() :: %{atom() => String.t()}
  def keys,
    do: %{
      registration: @registration,
      site_users: @site_users,
      site_user_groups: @groups,
      site_user_keys: @keys,
      site_user_days: @days
    }

  @doc "Every hub setting of `site_id`, each its default unless the site set it."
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
  def registration?(site_id), do: Settings.get_own(@registration, false, site_id) == true

  @doc "Whether the site users of `site_id` may make keys and sign agents in; off unless set."
  @spec site_users?(String.t() | nil) :: boolean()
  def site_users?(site_id), do: Settings.get_own(@site_users, false, site_id) == true

  @doc """
  The keys of the groups open to the site users of `site_id`: those the site named that are still
  groups open to site users (`account` unless set).
  """
  @spec site_user_groups(String.t() | nil) :: [String.t()]
  def site_user_groups(site_id) do
    named = List.wrap(Settings.get_own(@groups, ["account"], site_id))
    Enum.filter(named, &(&1 in open_keys()))
  end

  @doc "How many live keys one site user of `site_id` may have (3 unless set)."
  @spec site_user_keys(String.t() | nil) :: pos_integer()
  def site_user_keys(site_id), do: positive(Settings.get_own(@keys, 3, site_id), 3)

  @doc "The longest life, in days, of a site user's key on `site_id` (90 unless set, at most 180)."
  @spec site_user_days(String.t() | nil) :: pos_integer()
  def site_user_days(site_id), do: min(positive(Settings.get_own(@days, 90, site_id), 90), 180)

  @doc "Whether a site user of `site_id` may use the group `group` (the switch and the list)."
  @spec open_to_site_users?(String.t() | nil, Group.t() | String.t()) :: boolean()
  def open_to_site_users?(site_id, %Group{key: key}), do: open_to_site_users?(site_id, key)

  def open_to_site_users?(site_id, key) when is_binary(key),
    do: site_users?(site_id) and key in site_user_groups(site_id)

  @doc "The keys of every group a site may open to its users (`open_to: :site_user`)."
  @spec open_keys() :: [String.t()]
  def open_keys, do: for(%Group{open_to: :site_user, key: key} <- Catalog.groups(), do: key)

  @doc """
  Saves `values` (any of `t:t/0`) for `site_id` as `actor`, through the core's settings and their
  policies: Automation's settings area, on the actor's own site unless a master. Answers `:ok`, or
  the first refusal and nothing more is written.
  """
  @spec put(map(), String.t(), map()) :: :ok | {:error, term()}
  def put(actor, site_id, values) when is_binary(site_id) and is_map(values) do
    result =
      values
      |> Map.take(Map.keys(keys()))
      |> Enum.reduce_while(:ok, fn {name, value}, :ok ->
        case Settings.put_as(actor, Map.fetch!(keys(), name), kept(name, value),
               site_id: site_id,
               category: "automation"
             ) do
          {:ok, _value} -> {:cont, :ok}
          refused -> {:halt, refused}
        end
      end)

    :telemetry.execute(@saved, %{}, %{
      site_id: site_id,
      actor_id: Map.get(actor, :id),
      outcome: (result == :ok && :saved) || :refused
    })

    result
  end

  defp kept(:site_user_groups, keys), do: keys |> List.wrap() |> Enum.filter(&(&1 in open_keys()))
  defp kept(name, value) when name in [:registration, :site_users], do: value == true
  defp kept(_name, value), do: value

  defp positive(value, _default) when is_integer(value) and value > 0, do: value
  defp positive(_value, default), do: default
end
