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
  | `automation.tools.alone` | the mark of each outside tool the site let run alone, as it was then | `MishkaAutomation.Hub.Servers` |

  Each is kept through `MishkaAutomation.Settings.Store`, as the person, so a person without the
  settings area is refused, and announced on the site's own topic (`topics/1`), which the Library
  and a tool's page follow.

  The first two tool keys are read key by key: a site's own value for a tool wins, and All sites'
  value holds for every tool the site did not set (`tool_policies/1`, `tools_off/1`). The others are
  only ever a site's own, as an outside server is (`tool_reads/1`, `tools_alone/1`). What a tool may do
  now is `policy_of/2`'s to say: an outside tool its server changed since the site let it run alone asks
  first (ADR 0046).

  A save emits `MishkaAutomation.Settings.Store.saved_event/0`.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Hub.Rules.Names
  alias MishkaAutomation.{LevelChange, ToolChange}
  alias MishkaAutomation.Settings.{PluginSettings, Store}
  alias MishkaCmsCore.Activity.Behaviours.UnionSource
  alias MishkaCmsCore.Runtime.Setting

  # The most characters of a line's why (`MishkaAutomation.ToolChange`'s `reason`).
  @line 500

  # The plugin whose settings are the rule of a site's levels (`MishkaAutomation.Workflow.Trust.plugin/0`).
  @levels "mishka_automation_trust"

  @tool_policy "automation.tools.policy"
  @tools_off "automation.tools.off"
  @tool_reads "automation.tools.reads"
  @tools_alone "automation.tools.alone"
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
  choice among its options, a whole number in its range, and values that fit together
  (`MishkaAutomation.Settings.PluginSettings.together/2`), or `{:error, refused}` with a sentence for each
  refused key by its name and nothing saved. When it changes something, one line of the activity log keeps
  who did and what changed, kept with the values or not at all (`MishkaAutomation.ToolChange`'s
  `:plugin_settings`), and for the rule of one site's levels so does an entry of its level history
  (`MishkaAutomation.LevelChange`'s `:site_rule`).
  """
  @spec save_plugin_settings(map(), String.t() | nil, String.t(), map()) ::
          {:ok, map()} | {:error, term()}
  def save_plugin_settings(actor, site_id, id, values) do
    case PluginSettings.fields(id) do
      [_ | _] = keys ->
        with {:ok, kept} <- checked_values(keys, values),
             {:ok, kept} <- PluginSettings.together(id, kept) do
          before = plugin_settings(%{id: id, settings: keys}, site_id)
          save = %{actor: actor, site_id: site_id, id: id, before: before, kept: kept}
          keep_plugin(save, changes(keys, before, kept))
        end

      [] ->
        {:error, :refused}
    end
  end

  defp keep_plugin(%{actor: actor, site_id: site_id, id: id, kept: kept}, []),
    do: put(actor, site_id, plugin_key(id), kept)

  defp keep_plugin(%{actor: actor, site_id: site_id, id: id} = save, changes) do
    reason = changes |> Enum.join(" ") |> String.slice(0, @line)
    line = %{tool: "plugin:" <> id, reason: reason}

    outcome =
      Ash.transact([ToolChange, LevelChange, Setting], fn ->
        with {:ok, kept} <- Store.write(actor, site_id, plugin_key(id), save.kept),
             {:ok, _line} <-
               Ash.create(ToolChange, line,
                 action: :plugin_settings,
                 actor: actor,
                 tenant: site_id,
                 authorize?: false
               ),
             {:ok, _entry} <- level_history(save, reason),
             do: {:ok, kept}
      end)

    :ok = Store.written(actor, site_id, plugin_key(id), outcome)
    if match?({:ok, _kept}, outcome), do: UnionSource.changed(site_id)
    outcome
  end

  # The rule of a site's levels is told in its level history too.
  defp level_history(%{id: @levels, site_id: site_id} = save, reason) when is_binary(site_id) do
    Ash.create(
      LevelChange,
      %{reason: reason, evidence: %{"site_rule" => %{"from" => save.before, "to" => save.kept}}},
      action: :site_rule,
      actor: save.actor,
      tenant: site_id,
      authorize?: false
    )
  end

  defp level_history(_save, _reason), do: {:ok, nil}

  # What a save changes, a sentence each: "Runs at its level: 30 to 40."
  defp changes(keys, before, kept) do
    for key <- keys,
        name = key[:name],
        before[name] != kept[name],
        do: changed(Map.new(key), before[name], kept[name])
  end

  defp changed(%{label: label, type: :number}, from, to),
    do: gettext("{$setting}: {$from} to {$to}.", setting: label, from: from, to: to)

  defp changed(%{label: label, type: type}, _from, to) when type in [:toggle, :checkbox] do
    case to do
      true -> gettext("{$setting}: turned on.", setting: label)
      _off -> gettext("{$setting}: turned off.", setting: label)
    end
  end

  defp changed(%{label: label, type: :select, options: options}, from, to),
    do:
      gettext("{$setting}: {$from} to {$to}.",
        setting: label,
        from: option(options, from),
        to: option(options, to)
      )

  defp changed(%{label: label}, _from, _to), do: gettext("{$setting}: changed.", setting: label)

  defp option(options, value),
    do: Enum.find_value(options, to_string(value), fn {label, key} -> key == value && label end)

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
  What `tool` may do alone on a site whose choices are `policies` (`tool_policies/1`): a locked tool's
  own, the choice for it, else its default. An outside tool its server changed since the site let it run
  alone asks first until a person chooses again (`MishkaAutomation.Hub.Servers.ReadClaim`,
  `alone_changed`). No query.
  """
  @spec policy_of(map(), %{String.t() => atom()}) :: atom()
  def policy_of(%{locked?: true, default: default}, _policies), do: default

  def policy_of(%{name: name, default: default} = tool, policies) do
    case Map.fetch(policies, name) do
      {:ok, policy} -> held(policy, tool)
      :error -> default
    end
  end

  defp held(:alone, %{claim: %{alone_changed: [_one | _more]}}), do: :ask
  defp held(policy, _tool), do: policy

  @doc """
  What `site_id` itself set for the tool `tool` (its name, or the tool itself), or nil when it follows
  All sites (or, for All sites, the tool's default): the value an Undo puts back. Asked with the tool,
  a choice that no longer holds (`policy_of/2`) is `:ask`, so an Undo never lets a changed tool run
  alone.
  """
  @spec own_tool_policy(String.t() | nil, String.t() | map()) :: atom() | nil
  def own_tool_policy(site_id, %{name: name} = tool),
    do: site_id |> own_tool_policy(name) |> held(tool)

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
  The marks of the outside tools `site_id` let run alone, by name, each of the tool as it was then
  (`MishkaAutomation.Hub.Servers.ReadClaim.mark/2`). The site's own only; none for All sites.
  """
  @spec tools_alone(String.t() | nil) :: %{String.t() => map()}
  def tools_alone(site_id) when is_binary(site_id), do: own(@tools_alone, site_id)
  def tools_alone(_all_sites), do: %{}

  @doc """
  Keeps `marks` for tools of `site_id` that already run alone and have none, as the system
  (`MishkaAutomation.Resources.Changes.ToolsRunAlone`). A mark that is kept stays.
  """
  @spec mark_alone(String.t(), %{String.t() => map()}) :: :ok
  def mark_alone(_site_id, marks) when marks == %{}, do: :ok

  def mark_alone(site_id, marks) do
    {:ok, _kept} = Store.keep(@tools_alone, Map.merge(marks, tools_alone(site_id)), site_id)
    :ok
  end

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

  defp put_tool(actor, site_id, {:ok, settings}) do
    Enum.reduce_while(settings, {:ok, %{}}, fn {key, own}, _before ->
      case put(actor, site_id, key, own) do
        {:ok, _own} = kept -> {:cont, kept}
        {:error, _why} = error -> {:halt, error}
      end
    end)
  end

  defp put_tool(_actor, _site_id, {:error, _why} = error), do: error

  @doc """
  The settings a change of the tool `tool` on `site_id` writes, without writing them:
  `{:ok, [{key, own}]}`, each key and the site's own map after the change, for
  `MishkaAutomation.Settings.Store.write/4`, the mark of an outside tool before the choice that
  stands on it. `change` is `{:policy, policy}` (as
  `set_tool_policy/4`), `{:switch, on?}` (as `set_tool/4`) or `{:reads, kept}`, a confirmation that
  a site's outside tool only reads (`tool_reads/1`), nil to take it back. A locked tool's policy
  answers `{:error, :locked}`; a tool not installed, a value it cannot take, or an outside tool let run
  alone with no `mark` of what the person saw, `{:error, :refused}`.
  """
  @spec tool_setting(
          String.t() | nil,
          map(),
          {:policy, atom() | nil} | {:switch, boolean() | nil} | {:reads, map() | nil}
        ) ::
          {:ok, [{String.t(), map()}]} | {:error, :locked | :refused}
  def tool_setting(_site_id, %{locked?: true}, {:policy, _policy}), do: {:error, :locked}

  def tool_setting(site_id, %{name: name, missing?: false} = tool, {:policy, policy})
      when policy in [:alone, :ask, :never, nil] do
    chosen =
      {@tool_policy, own_after(@tool_policy, site_id, name, policy && Atom.to_string(policy))}

    case alone_mark(tool, policy) do
      :none -> {:ok, [chosen]}
      {:ok, mark} -> {:ok, [{@tools_alone, own_after(@tools_alone, site_id, name, mark)}, chosen]}
      :unseen -> {:error, :refused}
    end
  end

  def tool_setting(site_id, %{name: name, missing?: false}, {:switch, on?})
      when is_boolean(on?),
      do: {:ok, [{@tools_off, own_after(@tools_off, site_id, name, not on?)}]}

  def tool_setting(site_id, %{name: name, missing?: false}, {:switch, nil}),
    do: {:ok, [{@tools_off, own_after(@tools_off, site_id, name, nil)}]}

  def tool_setting(site_id, %{name: name, server_id: server_id, claim: claim}, {:reads, kept})
      when is_binary(site_id) and is_binary(server_id) and
             (is_nil(kept) or (claim.says == :reads and is_map(:erlang.map_get("mark", kept)))),
      do: {:ok, [{@tool_reads, own_after(@tool_reads, site_id, name, kept)}]}

  def tool_setting(_site_id, _tool, _change), do: {:error, :refused}

  # What an outside tool keeps with its choice: the mark of what the person saw while it runs alone,
  # and none otherwise.
  defp alone_mark(%{claim: %{}, mark: %{} = mark}, :alone), do: {:ok, mark}
  defp alone_mark(%{claim: %{}}, :alone), do: :unseen
  defp alone_mark(%{claim: %{}}, _stricter), do: {:ok, nil}
  defp alone_mark(_the_sites_own, _policy), do: :none

  defp own_after(key, site_id, name, nil), do: Map.drop(own(key, site_id), Names.of(name))

  defp own_after(key, site_id, name, value),
    do: name |> Names.of() |> Enum.reduce(own(key, site_id), &Map.put(&2, &1, value))

  # All sites' map with the site's own on top, key by key.
  defp merged(key, nil), do: own(key, nil)
  defp merged(key, site_id), do: Map.merge(own(key, nil), own(key, site_id))

  @doc "The settings keys that say which tools run: what each may do alone, the ones turned off, and what a person kept of the outside ones."
  @spec tool_keys() :: [String.t()]
  def tool_keys, do: [@tool_policy, @tools_off, @tool_reads, @tools_alone]

  @doc "The topics a page of `site_id` follows to hear what is saved here (`MishkaAutomation.Settings.Store.topics/1`)."
  @spec topics(String.t() | nil) :: [String.t()]
  defdelegate topics(site_id), to: Store

  defp map(key, site_id), do: Store.map(key, site_id)
  defp own(key, site_id), do: Store.own(key, site_id)
  defp put(actor, site_id, key, value), do: Store.put(actor, site_id, key, value)
end
