# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Settings.StandIns do
  @moduledoc """
  What a person sets on the Settings page (#31) that is kept as a setting rather than a row of its
  own (a site's model providers, models and jobs are rows since #255,
  `MishkaAutomation.Settings.Providers`): each kept for one site, or for every site by a master on
  All sites, in the core's settings (`MishkaCmsCore.Settings`), under keys the Automation settings
  area gates (`MishkaAutomation.Hooks.AutomationSettings`).

  | Key | Holds | Read by |
  |---|---|---|
  | `automation.plugin.<id>` | one plugin's own settings | that plugin; the Autonomy levels' (`mishka_automation_trust`) by `MishkaAutomation.Workflow.Trust.rule/1` |
  | `automation.tools.policy` | what each tool may do alone (`alone`, `ask`, `never`) | the AI steps, bots and the MCP hub |
  | `automation.tools.off` | the tools turned off (`true`) | the AI steps, bots and the MCP hub |
  | `automation.tools.reads` | the outside tools a person confirmed as only reading, each with who, when and a mark of the tool they saw | `MishkaAutomation.Hub.Servers` |

  Each is kept through `MishkaAutomation.Settings.Store`, as the person, so a person without the
  settings area is refused, and announced on the site's own topic (`topics/1`), which the Library
  and a tool's page follow.

  The first two tool keys are read key by key: a site's own value for a tool wins, and All sites'
  value holds for every tool the site did not set (`tool_policies/1`, `tools_off/1`). The third is
  only ever a site's own, as an outside server is (`tool_reads/1`).

  A save emits `MishkaAutomation.Settings.Store.saved_event/0`.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Hub.Rules.Names
  alias MishkaAutomation.Settings.Store

  @tool_policy "automation.tools.policy"
  @tools_off "automation.tools.off"
  @tool_reads "automation.tools.reads"
  @policies ~w(alone ask never)

  @doc """
  `values` checked against the gervaz `:key_map` keys `keys`: a switch on or off, a choice among
  its options (else its default), a whole number in its range, or `{:error, refused}` with a sentence for
  each one that is not, by its name.
  """
  @spec checked_values([map() | keyword()], map()) ::
          {:ok, map()} | {:error, %{String.t() => String.t()}}
  def checked_values(keys, values) do
    {kept, refused} =
      keys
      |> Enum.map(fn key ->
        key = Map.new(key)
        {key.name, checked_value(key, Map.get(values, key.name))}
      end)
      |> Enum.split_with(&match?({_name, {:ok, _value}}, &1))

    case refused do
      [] -> {:ok, by_name(kept)}
      _some -> {:error, by_name(refused)}
    end
  end

  defp by_name(answers), do: Map.new(answers, fn {name, {_how, answer}} -> {name, answer} end)

  defp checked_value(%{type: type}, value) when type in [:toggle, :checkbox],
    do: {:ok, value in [true, "true", "on"]}

  defp checked_value(%{type: :select, options: options, default: default}, value) do
    case Enum.find(options, fn {_label, key} -> to_string(key) == to_string(value) end) do
      nil -> {:ok, default}
      {_label, key} -> {:ok, key}
    end
  end

  defp checked_value(%{type: :number, min: low, max: high}, value) do
    case Integer.parse(to_string(value)) do
      {number, ""} when number >= low and number <= high ->
        {:ok, number}

      _other ->
        {:error, gettext("Use a whole number between {$low} and {$high}.", low: low, high: high)}
    end
  end

  defp checked_value(_key, value), do: {:ok, value}

  ## Plugins

  @doc "The settings of the plugin `plugin` for `site_id`: each of its keys, the saved value or its default."
  @spec plugin_settings(map(), String.t() | nil) :: map()
  def plugin_settings(plugin, site_id) do
    set = map(plugin_key(plugin.id), site_id)
    Map.new(plugin.settings, fn key -> {key[:name], Map.get(set, key[:name], key[:default])} end)
  end

  @doc """
  What `site_id` (nil: All sites) saved for the plugin `id`, the site's own else All sites', with
  no defaults: `%{}` when nothing was saved. The Autonomy levels plugin's are read this way by
  `MishkaAutomation.Workflow.Trust.rule/1`.
  """
  @spec plugin_saved(String.t(), String.t() | nil) :: map()
  def plugin_saved(id, site_id), do: map(plugin_key(id), site_id)

  @doc "The settings key the plugin `id`'s own settings are kept under."
  @spec plugin_key(String.t()) :: String.t()
  def plugin_key(id), do: "automation.plugin." <> id

  @doc """
  Saves the plugin `id`'s own settings `values` for `site_id` as `actor`: a switch on or off, a
  choice among its options, a whole number in its range, or `{:error, refused}` with a sentence for each
  refused key by its name and nothing saved.
  """
  @spec save_plugin_settings(map(), String.t() | nil, String.t(), map()) ::
          {:ok, map()} | {:error, term()}
  def save_plugin_settings(actor, site_id, id, values) do
    case MishkaAutomation.Settings.PluginSettings.fields(id) do
      [_ | _] = keys ->
        with {:ok, kept} <- checked_values(keys, values),
             do: put(actor, site_id, plugin_key(id), kept)

      [] ->
        {:error, :refused}
    end
  end

  ## Tools

  @doc """
  What each tool may do alone on `site_id`, as set: `%{name => :alone | :ask | :never}`. The
  default of every site (set by a master on All sites) comes first, and a site's own value wins for
  its tool, so a site that set one tool still follows All sites for the others. A tool set
  nowhere keeps its default (`MishkaAutomation.Tools`). A "Use a CMS tool" step reads it each
  time it runs (the base of `MishkaAutomation.Hub.Rules.verdict/4`), as any later caller of a tool
  should.
  """
  @spec tool_policies(String.t() | nil) :: %{String.t() => atom()}
  def tool_policies(site_id) do
    for {name, policy} <- merged(@tool_policy, site_id), policy in @policies, into: %{} do
      {name, String.to_existing_atom(policy)}
    end
  end

  @doc """
  What `site_id` itself set for the tool `name`, or nil when it follows All sites (or, for All
  sites, the tool's default): the value an Undo puts back.
  """
  @spec own_tool_policy(String.t() | nil, String.t()) :: atom() | nil
  def own_tool_policy(site_id, name) do
    case Map.get(own(@tool_policy, site_id), name) do
      policy when policy in @policies -> String.to_existing_atom(policy)
      _unset -> nil
    end
  end

  @doc """
  What `tool` may do alone on `site_id` once it has no choice of its own there: All sites' choice,
  else the tool's default. What taking a choice back leads to.
  """
  @spec followed_policy(String.t() | nil, map()) :: atom()
  def followed_policy(nil, tool), do: tool.default

  def followed_policy(_site_id, tool),
    do: nil |> tool_policies() |> Map.get(tool.name, tool.default)

  @doc "The tools turned off on `site_id`, by name: All sites' switches, then the site's own."
  @spec tools_off(String.t() | nil) :: MapSet.t()
  def tools_off(site_id) do
    for {name, true} <- merged(@tools_off, site_id), into: MapSet.new(), do: name
  end

  @doc """
  Whether `site_id` itself turned the tool `name` off (`true`) or on (`false`), or nil when it
  follows All sites: the value an Undo puts back.
  """
  @spec own_tool_off(String.t() | nil, String.t()) :: boolean() | nil
  def own_tool_off(site_id, name) do
    case Map.get(own(@tools_off, site_id), name) do
      off when is_boolean(off) -> off
      _unset -> nil
    end
  end

  @doc """
  What `site_id` kept about its outside tools a person confirmed as only reading, by name:
  `%{"by" => person's id, "at" => ISO 8601, "mark" => %{part => hash}}`. Whether one still holds is
  `MishkaAutomation.Hub.Servers.ReadClaim`'s to say. The site's own only; none for All sites.
  """
  @spec tool_reads(String.t() | nil) :: %{String.t() => map()}
  def tool_reads(site_id) when is_binary(site_id), do: own(@tool_reads, site_id)
  def tool_reads(_all_sites), do: %{}

  @doc """
  Sets what the tool `tool` (a `MishkaAutomation.Tools` entry) may do alone on `site_id`, as
  `actor`; nil takes the site's own value away, so it follows All sites again. A locked tool
  stays as it is. The choice is the act's, so it is kept for every name of it
  (`MishkaAutomation.Hub.Rules.Names`): one for `runs.start` holds for `automation:run:start` too.
  """
  @spec set_tool_policy(map(), String.t() | nil, map(), atom() | nil) ::
          {:ok, map()} | {:error, term()}
  def set_tool_policy(actor, site_id, tool, policy),
    do: put_tool(actor, site_id, tool_setting(site_id, tool, {:policy, policy}))

  @doc """
  Turns the tool `tool` off (`false`) or on (`true`) for `site_id`, as `actor`; nil takes the
  site's own switch away, so it follows All sites again. As a choice, it is kept for every name of
  the act.
  """
  @spec set_tool(map(), String.t() | nil, map(), boolean() | nil) ::
          {:ok, map()} | {:error, term()}
  def set_tool(actor, site_id, tool, on?),
    do: put_tool(actor, site_id, tool_setting(site_id, tool, {:switch, on?}))

  defp put_tool(actor, site_id, {:ok, key, own}), do: put(actor, site_id, key, own)
  defp put_tool(_actor, _site_id, {:error, _why} = error), do: error

  @doc """
  The setting a change of the tool `tool` on `site_id` writes, without writing it:
  `{:ok, key, own}`, the key and the site's own map after the change, for
  `MishkaAutomation.Settings.Store.write/4`. `change` is `{:policy, policy}` (as
  `set_tool_policy/4`), `{:switch, on?}` (as `set_tool/4`) or `{:reads, kept}`, a confirmation that
  a site's outside tool only reads (`tool_reads/1`), nil to take it back. A locked tool's policy
  answers `{:error, :locked}`; a tool not installed, or a value it cannot take, `{:error, :refused}`.
  """
  @spec tool_setting(
          String.t() | nil,
          map(),
          {:policy, atom() | nil} | {:switch, boolean() | nil} | {:reads, map() | nil}
        ) ::
          {:ok, String.t(), map()} | {:error, :locked | :refused}
  def tool_setting(_site_id, %{locked?: true}, {:policy, _policy}), do: {:error, :locked}

  def tool_setting(site_id, %{name: name, missing?: false}, {:policy, policy})
      when policy in [:alone, :ask, :never, nil],
      do:
        {:ok, @tool_policy,
         own_after(@tool_policy, site_id, name, policy && Atom.to_string(policy))}

  def tool_setting(site_id, %{name: name, missing?: false}, {:switch, on?})
      when is_boolean(on?),
      do: {:ok, @tools_off, own_after(@tools_off, site_id, name, not on?)}

  def tool_setting(site_id, %{name: name, missing?: false}, {:switch, nil}),
    do: {:ok, @tools_off, own_after(@tools_off, site_id, name, nil)}

  def tool_setting(site_id, %{name: name, server_id: server_id, claim: claim}, {:reads, kept})
      when is_binary(site_id) and is_binary(server_id) and
             (is_nil(kept) or (claim.says == :reads and is_map(:erlang.map_get("mark", kept)))),
      do: {:ok, @tool_reads, own_after(@tool_reads, site_id, name, kept)}

  def tool_setting(_site_id, _tool, _change), do: {:error, :refused}

  defp own_after(key, site_id, name, nil), do: Map.drop(own(key, site_id), Names.of(name))

  defp own_after(key, site_id, name, value),
    do: name |> Names.of() |> Enum.reduce(own(key, site_id), &Map.put(&2, &1, value))

  # All sites' map with the site's own on top, key by key.
  defp merged(key, nil), do: own(key, nil)
  defp merged(key, site_id), do: Map.merge(own(key, nil), own(key, site_id))

  @doc "The settings keys that say which tools run: what each may do alone, the ones turned off, and the outside ones a person confirmed as reads."
  @spec tool_keys() :: [String.t()]
  def tool_keys, do: [@tool_policy, @tools_off, @tool_reads]

  @doc "The topics a page of `site_id` follows to hear what is saved here (`MishkaAutomation.Settings.Store.topics/1`)."
  @spec topics(String.t() | nil) :: [String.t()]
  defdelegate topics(site_id), to: Store

  defp map(key, site_id), do: Store.map(key, site_id)
  defp own(key, site_id), do: Store.own(key, site_id)
  defp put(actor, site_id, key, value), do: Store.put(actor, site_id, key, value)
end
