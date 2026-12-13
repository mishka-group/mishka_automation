# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Settings.Installed do
  @moduledoc """
  The plugins Automation is built from, as the Settings page's Plugins part (#31) and a plugin's
  page (#74) list them: the engine (`mishka_automation`, always on), then every package that
  registers a hook on one of Automation's mishka_installer events (`automation:…`), read from the
  installer's own registry (`MishkaInstaller.Event.Event.get/0`), grouped by the package
  (`extension`) that holds each hook. Nothing is copied or cached: a package installed or removed
  shows at once.

  The plugins still to come (AI steps, the MCP hub, chat channels and the rest,
  `MishkaAutomation.Settings.Sample.plugins/0`) follow, marked `sample?`, until each ships.

  ## Who uses a plugin

  A plugin's step types and trigger types are its modules of those kinds and the ones keyed with
  its package's name and a dot. `used_by/3` reads the workflows that hold any of them, a page at a
  time (`MishkaAutomation.Workflow`'s `:holding_plugin`); the engine and a plugin whose hooks run
  on every run are used by every workflow. A package that is gone while workflows still name its
  step types is `missing/2`'s, shown as not installed.

  ## Its own settings

  An installed plugin's `settings` are the fields it declares on `"automation:plugin:settings"`
  (`MishkaAutomation.Settings.PluginSettings`), read once for the whole list; its page shows and
  saves them per site.

  ## On and off for a site

  A site switches an installed plugin off under `automation.plugins.off` (`%{package => true}`,
  a master on All sites every site's default, through `MishkaAutomation.Settings.Store`). Its
  hooks are then skipped on that site's runs, before a run starts and around every step
  (`MishkaAutomation.Settings.Pipeline.chain/2`); the installer keeps running them for the other
  sites. A plugin the installer itself stopped or holds (`:stopped`, `:held`) is off everywhere,
  and only the installer turns it on again (`installer_off?`).

  ## Telemetry

  A switch is saved through `MishkaAutomation.Settings.Store` (`Store.saved_event/0`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Helpers.Value
  alias MishkaAutomation.Settings.{PluginSettings, Sample, Store}

  @off "automation.plugins.off"
  @core "mishka_automation"
  @runs_on [
    "automation:step:before_run",
    "automation:step:after_run",
    "automation:step:on_error",
    "automation:run:before_start"
  ]

  @typedoc "One plugin, as the pages draw it (the keys of `MishkaAutomation.Settings.Sample.plugins/0`, and more)."
  @type plugin :: map()

  @doc "The settings key the switches of a site are kept under."
  @spec off_key() :: String.t()
  def off_key, do: @off

  @doc "The package of the engine: `\"mishka_automation\"`."
  @spec core() :: String.t()
  def core, do: @core

  @doc """
  Every plugin: the engine, the installed ones (by package name), then the ones still to come.
  One read of the installer's registry; a plugin that adds step types counts the workflows that
  use them (one count each).
  """
  @spec list(String.t() | nil) :: [plugin()]
  def list(site_id) do
    installed = installed(site_id, nil)
    ids = MapSet.new(installed, & &1.id)

    [engine(site_id) | installed] ++ samples(ids)
  end

  @doc """
  The plugin `id` (its package name), or nil: the engine, an installed package or a plugin still
  to come. It reads only that plugin (one count when it adds step or trigger types).
  """
  @spec fetch(String.t(), String.t() | nil) :: plugin() | nil
  def fetch(@core, site_id), do: engine(site_id)

  def fetch(id, site_id) do
    case installed(site_id, id) do
      [plugin] -> plugin
      [] -> Enum.find(samples(MapSet.new()), &(&1.id == id))
    end
  end

  defp samples(installed) do
    for plugin <- Sample.plugins(),
        not plugin.core?,
        not MapSet.member?(installed, plugin.id),
        do:
          Map.merge(plugin, %{
            sample?: true,
            installer_off?: false,
            hooks: [],
            step_types: [],
            trigger_types: [],
            version: plugin[:version]
          })
  end

  @doc """
  A package that is not installed, while the workflows of `site_id` (every site's for nil) still
  name step types of it (their key starts with `id` and a dot): `missing?: true`, used by the
  workflows that name it, and what it would bring, the step types they name. Nil when nothing
  names it or `id` cannot be a package name. One query.
  """
  @spec missing(String.t(), String.t() | nil) :: plugin() | nil
  def missing(id, site_id) when is_binary(id) do
    case Regex.match?(~r/^[a-z][a-z0-9_]{0,63}$/, id) do
      true -> named(id, site_id)
      false -> nil
    end
  end

  defp named(id, site_id) do
    prefix = id <> "."

    held =
      MishkaAutomation.Workflow
      |> Ash.Query.for_read(:read_any, %{}, authorize?: false)
      |> on_site(site_id)
      |> Ash.Query.filter(
        state != :archived and template_try == false and
          fragment(
            "EXISTS (SELECT 1 FROM unnest(?) AS k(v) WHERE starts_with(k.v, ?))",
            step_types,
            ^prefix
          )
      )
      |> Ash.Query.select([:step_types])
      |> Ash.Query.unset([:load])
      |> Ash.read!(authorize?: false, page: false)

    keys =
      held
      |> Enum.flat_map(& &1.step_types)
      |> Enum.filter(&String.starts_with?(&1, prefix))
      |> Enum.uniq()
      |> Enum.sort()

    case keys do
      [] -> nil
      keys -> not_installed(id, keys, length(held))
    end
  end

  defp on_site(query, nil), do: query
  defp on_site(query, site_id), do: Ash.Query.filter(query, site_id == ^site_id)

  defp not_installed(id, keys, count) do
    %{
      id: id,
      title: id |> String.replace("_", " ") |> String.capitalize(),
      adds:
        gettext(
          ".input {$count :number}\n.match $count\none {{1 step type its workflows name}}\n* {{{$count} step types its workflows name}}",
          count: length(keys)
        ),
      events: [],
      icon: "plug",
      tone: :n,
      used: count,
      core?: false,
      off?: false,
      page: :settings,
      gives: [{gettext("Step types"), Enum.join(keys, ", ")}],
      settings: [],
      sample?: false,
      missing?: true,
      installer_off?: false,
      version: nil,
      hooks: [],
      step_types: keys,
      trigger_types: []
    }
  end

  @doc """
  The workflows that use `plugin` on `site_id` (every site's for nil, each with its `site`), a
  page at a time, newest change first: those that hold one of its step or trigger types, or every
  one when its hooks run on every run. Each comes with `plugin_step_count` and
  `plugin_trigger_count`, its `step_count`, `shown_state` and `project_name` (and `site_name`
  for every site). `q` keeps the ones
  whose name holds every word of it; `page` is the page (from 1), `per` its size. A plugin still to
  come is used by none. Two queries: the page and its count.
  """
  @spec used_by(plugin(), String.t() | nil, keyword()) ::
          {:ok, %{workflows: [struct()], count: non_neg_integer()}} | {:error, term()}
  def used_by(plugin, site_id, opts \\ [])

  def used_by(%{sample?: true}, _site_id, _opts), do: {:ok, %{workflows: [], count: 0}}

  def used_by(plugin, site_id, opts) do
    per = Keyword.get(opts, :per, 20)
    page = max(Keyword.get(opts, :page, 1), 1)

    plugin.step_types
    |> holding(plugin.trigger_types, plugin.used == :all, site_id)
    |> search(Keyword.get(opts, :q))
    |> Ash.Query.load(
      plugin_step_count: %{types: plugin.step_types},
      plugin_trigger_count: %{types: plugin.trigger_types}
    )
    |> Ash.Query.load([:step_count, :shown_state, :project_name])
    |> with_site(site_id)
    |> Ash.read(
      tenant: site_id,
      authorize?: false,
      page: [limit: per, offset: (page - 1) * per, count: true]
    )
    |> case do
      {:ok, found} -> {:ok, %{workflows: found.results, count: found.count || 0}}
      {:error, error} -> {:error, error}
    end
  end

  @doc "How many workflows `site_id` keeps (every site's for nil), archived ones left out: the ones a plugin used by every workflow counts."
  @spec workflow_count(String.t() | nil) :: non_neg_integer()
  def workflow_count(site_id),
    do: [] |> holding([], true, site_id) |> Ash.count!(tenant: site_id, authorize?: false)

  defp holding(step_types, trigger_types, every?, site_id) do
    Ash.Query.for_read(
      MishkaAutomation.Workflow,
      :holding_plugin,
      %{step_types: step_types, trigger_types: trigger_types, every: every?},
      tenant: site_id,
      authorize?: false
    )
  end

  defp search(query, text) when is_binary(text) do
    text
    |> String.split()
    |> Enum.take(8)
    |> Enum.reduce(query, fn word, query ->
      like = "%" <> Value.escape_like(word) <> "%"
      Ash.Query.filter(query, ilike(name, ^like))
    end)
  end

  defp search(query, _text), do: query

  defp with_site(query, nil), do: Ash.Query.load(query, :site_name)
  defp with_site(query, _site_id), do: query

  @doc "Whether `plugin` is on for `site_id`: the engine always; the installer's stop wins; one not installed never."
  @spec on?(plugin(), String.t() | nil) :: boolean()
  def on?(%{core?: true}, _site_id), do: true
  def on?(%{missing?: true}, _site_id), do: false
  def on?(%{installer_off?: true}, _site_id), do: false

  def on?(plugin, site_id) do
    case Map.get(Store.map(@off, site_id), plugin.id) do
      off when is_boolean(off) -> not off
      _unset -> not plugin.off?
    end
  end

  @doc """
  The packages switched off on `site_id`, as atoms of their applications: what
  `MishkaAutomation.Settings.Pipeline.chain/2` skips. Read from memory, no query.
  """
  @spec off(String.t() | nil) :: MapSet.t()
  def off(site_id) do
    for {id, true} <- Store.map(@off, site_id), into: MapSet.new(), do: id
  end

  @doc "Switches the plugin `id` on or off for `site_id`, as `actor`; the engine is always on."
  @spec set(map(), String.t() | nil, String.t(), boolean()) :: {:ok, map()} | {:error, term()}
  def set(actor, site_id, id, on?) do
    case fetch(id, site_id) do
      %{core?: false, installer_off?: false} ->
        Store.put(actor, site_id, @off, Map.put(Store.map(@off, site_id), id, not on?))

      _engine_stopped_or_unknown ->
        {:error, :refused}
    end
  end

  ## The engine

  defp engine(_site_id) do
    @core
    |> Sample.plugin()
    |> Map.merge(%{
      sample?: false,
      installer_off?: false,
      version: version(:mishka_automation),
      hooks: [],
      step_types: [],
      trigger_types: []
    })
  end

  ## What the installer holds

  defp installed(site_id, only) do
    declared = PluginSettings.declared()

    MishkaInstaller.Event.Event.get()
    |> Enum.filter(&(automation_event?(&1.event) and only?(&1.extension, only)))
    |> Enum.reject(&(&1.extension == :mishka_automation))
    |> Enum.group_by(& &1.extension)
    |> Enum.sort_by(fn {app, _hooks} -> app end)
    |> Enum.map(fn {app, hooks} -> plugin(app, hooks, site_id, declared) end)
  end

  defp automation_event?("automation:" <> _rest), do: true
  defp automation_event?(_event), do: false

  defp only?(_app, nil), do: true
  defp only?(app, id), do: to_string(app) == id

  defp plugin(app, hooks, site_id, declared) do
    hooks = Enum.sort_by(hooks, &{&1.event, &1.priority})
    events = hooks |> Enum.map(& &1.event) |> Enum.uniq()
    step_types = keys(:step_types, app)
    trigger_types = keys(:trigger_types, app)

    %{
      id: to_string(app),
      title: title(app),
      adds: adds(hooks, step_types, trigger_types),
      events: events,
      icon: "plug",
      tone: :b,
      used: used(events, step_types, trigger_types, site_id),
      core?: false,
      off?: false,
      page: :settings,
      gives: gives(hooks, step_types, trigger_types),
      settings: Map.get(declared, to_string(app), []),
      sample?: false,
      installer_off?: Enum.all?(hooks, &(&1.status in [:stopped, :held])),
      version: version(app),
      step_types: step_types,
      trigger_types: trigger_types,
      hooks:
        Enum.map(hooks, fn hook ->
          %{
            module: hook.name,
            event: hook.event,
            priority: hook.priority,
            status: hook.status,
            name: hook_name(hook.name)
          }
        end)
    }
  end

  defp title(app) do
    case Application.spec(app, :description) do
      [_ | _] = description -> description |> to_string() |> String.split(~r/[.\n]/) |> hd()
      _none -> app |> to_string() |> String.replace("_", " ") |> String.capitalize()
    end
  end

  defp version(app) do
    case Application.spec(app, :vsn) do
      nil -> nil
      vsn -> to_string(vsn)
    end
  end

  @doc "A hook module's name as a page shows it: its last part in words (`QuietHours` is \"Quiet hours\")."
  @spec hook_name(module()) :: String.t()
  def hook_name(module) do
    module
    |> Module.split()
    |> List.last()
    |> Macro.underscore()
    |> String.replace("_", " ")
    |> String.capitalize()
  end

  # The keys of `kind` a package adds: its modules (their application is the package) and the
  # ones keyed with its name and a dot, as `MishkaAutomation.Plugins` asks an extension to key them.
  defp keys(kind, app) do
    prefix = to_string(app) <> "."

    for module <- MishkaAutomation.Plugins.all(kind),
        key = MishkaAutomation.Plugins.key(module),
        Application.get_application(module) == app or String.starts_with?(key, prefix),
        uniq: true,
        do: key
  end

  # A hook around runs or steps touches every workflow; step and trigger types, the workflows
  # that hold one (`:holding_plugin`, as its Used by lists them).
  defp used(events, step_types, trigger_types, site_id) do
    cond do
      Enum.any?(events, &(&1 in @runs_on)) ->
        :all

      step_types == [] and trigger_types == [] ->
        0

      true ->
        step_types
        |> holding(trigger_types, false, site_id)
        |> Ash.count!(tenant: site_id, authorize?: false)
    end
  end

  defp adds(hooks, step_types, trigger_types) do
    [
      step_types != [] &&
        gettext(
          ".input {$count :number}\n.match $count\none {{1 step type}}\n* {{{$count} step types}}",
          count: length(step_types)
        ),
      trigger_types != [] &&
        gettext(
          ".input {$count :number}\n.match $count\none {{1 trigger}}\n* {{{$count} triggers}}",
          count: length(trigger_types)
        ),
      hooks != [] &&
        gettext(".input {$count :number}\n.match $count\none {{1 hook}}\n* {{{$count} hooks}}",
          count: length(hooks)
        )
    ]
    |> Enum.filter(&is_binary/1)
    |> Enum.join(", ")
  end

  defp gives(hooks, step_types, trigger_types) do
    [
      step_types != [] && {gettext("Step types"), Enum.join(step_types, ", ")},
      trigger_types != [] && {gettext("Triggers"), Enum.join(trigger_types, ", ")},
      hooks != [] &&
        {gettext("Hooks"), Enum.map_join(hooks, ", ", &"#{hook_name(&1.name)} (#{&1.event})")}
    ]
    |> Enum.filter(&is_tuple/1)
  end
end
