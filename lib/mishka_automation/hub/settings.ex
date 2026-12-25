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
  | A new key ends after, in days (1 to 180) | `automation.hub.key_days` | 90 |
  | A new key's calls a minute, at most (1 to 600) | `automation.hub.key_calls_a_minute` | 60 |
  | A new key's tool group | `automation.hub.key_group` | `read` |
  | A rotated key's old key keeps working for, in minutes (0 to 10080) | `automation.hub.rotate_overlap_minutes` | 0 |
  | An answer is shortened over, in tokens (500 to 50000) | `automation.hub.answer_tokens` | the host's `:hub_answer` `bytes`, 10000 |
  | A long text keeps its end too | `automation.hub.answer_ends` | off (its start alone) |
  | The built-in MCP `<key>` is turned off | `automation.hub.group_off.<key>` | off (it is on) |

  A rotate that names no overlap keeps the old key working for the site's minutes
  (`rotate_overlap_minutes/1`); 0, the default, stops it at once.

  The key's three are what the new-key form starts with (`key_defaults/1`); a person may change
  each before saving, and a key made without `ends_in_days` ends after the site's days. The
  calls a minute of a key sit under the site's own hub limit, "Hub calls each minute, per caller"
  (`MishkaAutomation.Settings.SiteLimits.hub_calls/1`, 120 unless set): the lower one counts. The
  default group is no row of the Limits page, whose rows are numbers and switches: a developer
  sets it (`MishkaCmsCore.Settings.put/3`), and a key that names no group on the site keeps
  `read`.

  A site user is anyone who is not a master and holds nothing under `admin:dashboard`
  (`MishkaAutomation.Hub.Caller.staff?/1`). With "site users" off, every key and sign-in of such
  a person stops on its next call, and a group switch counts only for a group open to site users
  (`MishkaAutomation.Hub.Group`, `open_to: :site_user`), one row each.

  ## A built-in MCP turned off

  A group in code (`MishkaAutomation.Hooks.HubGroups`, or an extension's on `"hub:groups"`) is
  turned off for one site, or for every site by a master on All sites, from the hub page or its
  own page (ADR 0028, `MishkaAutomation.ToolChange`'s `:hub_group`). A site's own value wins over
  All sites' both ways: All sites off and the site on is on there. Off, the catalogue leaves it
  out on that site (`MishkaAutomation.Hub.Catalog.groups/1`), so its address answers 404, its keys
  and sign-ins wait and its scope leaves the metadata; its keys work again once it is on. It is
  not a row of the Limits page: the manage area of the hub writes it.
  """

  alias MishkaAutomation.Hub.{Catalog, Group}
  alias MishkaCmsCore.Settings

  @registration "automation.hub.registration"
  @site_users "automation.hub.site_users"
  @group "automation.hub.site_user_group."
  @key_days "automation.hub.key_days"
  @key_calls "automation.hub.key_calls_a_minute"
  @key_group "automation.hub.key_group"
  @rotate_overlap "automation.hub.rotate_overlap_minutes"
  @longest_overlap 10_080
  @group_off "automation.hub.group_off."
  @answer_tokens "automation.hub.answer_tokens"
  @answer_ends "automation.hub.answer_ends"
  @shipped_key %{ends_in_days: 90, calls_a_minute: 60, group: "read"}

  @typedoc "A site's hub settings, as `get/1` reads them."
  @type t :: %{
          registration: boolean(),
          site_users: boolean(),
          site_user_groups: [String.t()]
        }

  @doc "The settings key of each value; `group_key/1` names a group's own."
  @spec keys() :: %{atom() => String.t()}
  def keys,
    do: %{
      registration: @registration,
      site_users: @site_users,
      key_days: @key_days,
      key_calls: @key_calls,
      key_group: @key_group,
      rotate_overlap: @rotate_overlap,
      answer_tokens: @answer_tokens,
      answer_ends: @answer_ends
    }

  @doc "The settings key of whether site users may use the group `key`."
  @spec group_key(String.t()) :: String.t()
  def group_key(key) when is_binary(key), do: @group <> key

  @doc "The settings key of whether the built-in MCP `key` is turned off (see the moduledoc)."
  @spec group_off_key(String.t()) :: String.t()
  def group_off_key(key) when is_binary(key), do: @group_off <> key

  @doc "The start of every `group_off_key/1`: what writing one takes is gated on it."
  @spec group_off_prefix() :: String.t()
  def group_off_prefix, do: @group_off

  @doc """
  Whether the built-in MCP `key` is turned off on `site_id` (nil: All sites' own value): the
  site's own value, else All sites', else on. No query (the settings memory).

      Hub.Settings.group_off?("content", site_id)
      #=> true
  """
  @spec group_off?(String.t(), String.t() | nil) :: boolean()
  def group_off?(key, site_id) when is_binary(key),
    do: Settings.get(@group_off <> key, false, site_id) == true

  @doc "What a new key starts with when nobody set a site's own: 90 days, 60 calls a minute, `read`."
  @spec shipped_key() :: %{ends_in_days: 90, calls_a_minute: 60, group: String.t()}
  def shipped_key, do: @shipped_key

  @doc """
  What a new key of `site_id` starts with (see the moduledoc): the days it ends after, its calls a
  minute and its tool group, each the site's own (or every site's) when set and in range, else
  `shipped_key/0`. No query but, when a default group is set, the check that the site has it
  (`MishkaAutomation.Hub.Catalog.group/2`).
  """
  @spec key_defaults(String.t() | nil) :: %{
          ends_in_days: pos_integer(),
          calls_a_minute: pos_integer(),
          group: String.t()
        }
  def key_defaults(site_id) do
    %{
      ends_in_days: in_range(Settings.get(@key_days, nil, site_id), 180, :ends_in_days),
      calls_a_minute: in_range(Settings.get(@key_calls, nil, site_id), 600, :calls_a_minute),
      group: key_group(Settings.get(@key_group, nil, site_id), site_id)
    }
  end

  defp in_range(value, most, _name) when is_integer(value) and value >= 1 and value <= most,
    do: value

  defp in_range(_unset, _most, name), do: Map.fetch!(@shipped_key, name)

  defp key_group(key, site_id) when is_binary(key) and key != "" do
    case Catalog.group(site_id, key) do
      %Group{} -> key
      nil -> @shipped_key.group
    end
  end

  defp key_group(_unset, _site_id), do: @shipped_key.group

  @doc """
  The minutes a rotated key's old key keeps working on `site_id` when the rotate names none (see
  the moduledoc): the site's own (or every site's) when set and from 0 to #{@longest_overlap}
  (7 days), else 0. No query (the settings memory).
  """
  @spec rotate_overlap_minutes(String.t() | nil) :: non_neg_integer()
  def rotate_overlap_minutes(site_id) do
    case Settings.get(@rotate_overlap, nil, site_id) do
      minutes when is_integer(minutes) and minutes >= 0 and minutes <= @longest_overlap -> minutes
      _unset -> 0
    end
  end

  @doc "The most minutes a rotated key's old key may keep working: #{@longest_overlap} (7 days)."
  @spec longest_overlap() :: pos_integer()
  def longest_overlap, do: @longest_overlap

  @doc """
  How `site_id` has a long answer shortened (`MishkaAutomation.Hub.AnswerSize.of/1`): the `tokens` an
  answer may hold, the site's own (or every site's) when set and in `answer_range/0`, else nil for
  what the host set; and whether a long text keeps its end too (`ends?`). No query.
  """
  @spec answer(String.t() | nil) :: %{tokens: pos_integer() | nil, ends?: boolean()}
  def answer(site_id) do
    tokens = Settings.get(@answer_tokens, nil, site_id)
    held? = is_integer(tokens) and tokens in answer_range()

    %{
      tokens: if(held?, do: tokens),
      ends?: Settings.get(@answer_ends, false, site_id) == true
    }
  end

  @doc "The tokens a site may let one answer hold: 500 to 50000."
  @spec answer_range() :: Range.t()
  def answer_range, do: 500..50_000

  @doc "Every hub setting of `site_id`, each its default unless set."
  @spec get(String.t() | nil) :: t()
  def get(site_id) do
    %{
      registration: registration?(site_id),
      site_users: site_users?(site_id),
      site_user_groups: site_user_groups(site_id)
    }
  end

  @doc "Whether agents may register themselves on `site_id` (`POST /oauth/register`); off unless set."
  @spec registration?(String.t() | nil) :: boolean()
  def registration?(site_id), do: Settings.get(@registration, false, site_id) == true

  @doc "Whether keys and agents that act as a site user of `site_id` work; off unless set."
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

  @doc """
  Whether a site user of `site_id` may use the group `group`: the switch and the group's own; for
  an MCP the site made (`MishkaAutomation.HubMcp`) the switch alone, its `access` being its own
  choice.
  """
  @spec open_to_site_users?(String.t() | nil, Group.t() | String.t()) :: boolean()
  def open_to_site_users?(site_id, %Group{mcp_id: mcp_id}) when is_binary(mcp_id),
    do: site_users?(site_id)

  def open_to_site_users?(site_id, %Group{key: key}), do: open_to_site_users?(site_id, key)

  def open_to_site_users?(site_id, key) when is_binary(key),
    do: site_users?(site_id) and key in site_user_groups(site_id)

  @doc "The keys of every group a site may open to its users (`open_to: :site_user`)."
  @spec open_keys() :: [String.t()]
  def open_keys, do: for(%Group{open_to: :site_user, key: key} <- Catalog.groups(), do: key)
end
