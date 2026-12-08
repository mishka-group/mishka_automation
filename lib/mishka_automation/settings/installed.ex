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

  alias MishkaAutomation.Settings.{Sample, Store}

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
    installed = installed(site_id)
    ids = MapSet.new(installed, & &1.id)

    samples =
      for plugin <- Sample.plugins(),
          not plugin.core?,
          not MapSet.member?(ids, plugin.id),
          do:
            Map.merge(plugin, %{
              sample?: true,
              installer_off?: false,
              hooks: [],
              version: plugin[:version]
            })

    [engine(site_id) | installed] ++ samples
  end

  @doc "The plugin `id` (its package name), or nil."
  @spec fetch(String.t(), String.t() | nil) :: plugin() | nil
  def fetch(id, site_id), do: Enum.find(list(site_id), &(&1.id == id))

  @doc "Whether `plugin` is on for `site_id`: the engine always; the installer's stop wins."
  @spec on?(plugin(), String.t() | nil) :: boolean()
  def on?(%{core?: true}, _site_id), do: true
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
      hooks: []
    })
  end

  ## What the installer holds

  defp installed(site_id) do
    MishkaInstaller.Event.Event.get()
    |> Enum.filter(&automation_event?(&1.event))
    |> Enum.reject(&(&1.extension == :mishka_automation))
    |> Enum.group_by(& &1.extension)
    |> Enum.sort_by(fn {app, _hooks} -> app end)
    |> Enum.map(fn {app, hooks} -> plugin(app, hooks, site_id) end)
  end

  defp automation_event?("automation:" <> _rest), do: true
  defp automation_event?(_event), do: false

  defp plugin(app, hooks, site_id) do
    hooks = Enum.sort_by(hooks, &{&1.event, &1.priority})
    events = hooks |> Enum.map(& &1.event) |> Enum.uniq()
    step_types = step_types(app)

    %{
      id: to_string(app),
      title: title(app),
      adds: adds(hooks, step_types),
      events: events,
      icon: "plug",
      tone: :b,
      used: used(events, step_types, site_id),
      core?: false,
      off?: false,
      page: :settings,
      gives: gives(hooks, step_types),
      settings: [],
      sample?: false,
      installer_off?: Enum.all?(hooks, &(&1.status in [:stopped, :held])),
      version: version(app),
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

  # The step types a package adds: the modules of the kind whose application is the package.
  defp step_types(app) do
    for module <- MishkaAutomation.Plugins.all(:step_types),
        Application.get_application(module) == app,
        do: MishkaAutomation.Plugins.key(module)
  end

  # A hook around runs or steps touches every workflow; step types, the workflows that hold one.
  defp used(events, step_types, site_id) do
    cond do
      Enum.any?(events, &(&1 in @runs_on)) -> :all
      step_types == [] -> 0
      true -> count(step_types, site_id)
    end
  end

  defp count(keys, site_id) do
    MishkaAutomation.Workflow
    |> Ash.Query.filter(fragment("? && ?", step_types, ^keys))
    |> count_in(site_id)
  end

  defp count_in(query, nil), do: Ash.count!(query, action: :master_read, authorize?: false)
  defp count_in(query, site_id), do: Ash.count!(query, tenant: site_id, authorize?: false)

  defp adds(hooks, step_types) do
    [
      step_types != [] &&
        ngettext("1 step type", "%{count} step types", length(step_types)),
      hooks != [] && ngettext("1 hook", "%{count} hooks", length(hooks))
    ]
    |> Enum.filter(&is_binary/1)
    |> Enum.join(", ")
  end

  defp gives(hooks, step_types) do
    [
      step_types != [] && {gettext("Step types"), Enum.join(step_types, ", ")},
      hooks != [] &&
        {gettext("Hooks"), Enum.map_join(hooks, ", ", &"#{hook_name(&1.name)} (#{&1.event})")}
    ]
    |> Enum.filter(&is_tuple/1)
  end
end
