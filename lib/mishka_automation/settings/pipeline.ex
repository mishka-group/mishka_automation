# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Settings.Pipeline do
  @moduledoc """
  The step pipeline of a site: the hooks every step passes through, by place (`:before`,
  `:after`, `:error`), as the Settings page's Step pipeline part (#31) draws them and as the engine
  calls them (`MishkaAutomation.Engine.Hooks`).

  Each place lists, in the site's order, else by each hook's `priority` (a tie keeps this order):

    * the engine's own acts (`MishkaAutomation.Engine.Hooks`, each with the priority it declares),
      `lock?` and always on; the first one before a step ("Permission and site") is `pin?` and
      always runs first;
    * every hook the installer holds on the place's event (`automation:step:before_run`,
      `automation:step:after_run`, `automation:step:on_error`), read from the installer's own
      registry, at its installer priority.

  A site saves its order and the hooks it switched off under `automation.pipeline`
  (`%{"before" => [%{"key", "on"}], …}`; a master on All sites every site's default), through
  `MishkaAutomation.Settings.Store`.

  ## What the engine calls

  `chain/2` is what the engine runs for one event on one site: the plugins of the event's compiled
  chain (`MishkaInstaller.Event.ModuleStateCompiler.event_module/1`, the installer's own, so a
  plugin the installer stopped is not in it), without those the site switched off (one by one, or
  its whole package, `MishkaAutomation.Settings.Installed`), in the site's saved order. While the
  site keeps the installer's own order and every hook on, it answers `:installer` and the engine
  calls the installer's compiled chain as it is. It reads the core's settings from memory and the
  compiled chain from `:persistent_term`: no query.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Engine.Hooks
  alias MishkaAutomation.Settings.{Installed, Store}
  alias MishkaCmsCore.Install.Extensions
  alias MishkaInstaller.Event.ModuleStateCompiler

  @key "automation.pipeline"
  @places [:before, :after, :error]
  @events %{
    "automation:step:before_run" => :before,
    "automation:step:after_run" => :after,
    "automation:step:on_error" => :error
  }

  @doc "The settings key a site's order is kept under."
  @spec key() :: String.t()
  def key, do: @key

  @doc "The place of a step event: `:before`, `:after` or `:error`; nil for another event."
  @spec place(String.t()) :: atom() | nil
  def place(event), do: Map.get(@events, event)

  @doc "The key a page and the saved order name an installed hook by: its module's name."
  @spec hook_key(module()) :: String.t()
  def hook_key(module), do: inspect(module)

  @doc "The hooks around a step for `site_id`, by place, in the site's order (see the moduledoc)."
  @spec hooks(String.t() | nil) :: %{atom() => [map()]}
  def hooks(site_id) do
    saved = Store.map(@key, site_id)
    off = Installed.off(site_id)
    shipped = shipped()

    Map.new(@places, fn place ->
      {place, shipped[place] |> ordered(Map.get(saved, to_string(place))) |> plugin_off(off)}
    end)
  end

  @doc "The hooks as they ship, before any site moved or switched one: see `hooks/1`."
  @spec shipped() :: %{atom() => [map()]}
  def shipped do
    engine = engine_hooks()
    installed = installed_hooks()

    Map.new(@places, fn place ->
      hooks =
        (Map.get(engine, place, []) ++ Map.get(installed, place, []))
        |> Enum.sort_by(& &1.priority)

      {place, hooks}
    end)
  end

  defp engine_hooks do
    for act <- Hooks.all(), act.own?, reduce: %{} do
      acc ->
        hook = %{
          key: act.key,
          name: engine_name(act.key, act.label),
          by: gettext("the engine"),
          plugin: Installed.core(),
          priority: act.priority,
          on?: true,
          lock?: true,
          pin?: act.key == "automation.act_as"
        }

        Map.update(acc, place(act.event), [hook], &(&1 ++ [hook]))
    end
  end

  defp engine_name("automation.act_as", _label), do: gettext("Permission and site")
  defp engine_name("automation.sandbox", _label), do: gettext("Sandbox: note it, do not send")
  defp engine_name("automation.level_gate", _label), do: gettext("Level gate: may it run alone?")
  defp engine_name("automation.save_output", _label), do: gettext("Save the output")
  defp engine_name("automation.retry", _label), do: gettext("Retry with backoff")
  defp engine_name(_key, label), do: label

  defp installed_hooks do
    for {event, place} <- @events, reduce: %{} do
      acc ->
        hooks =
          :event
          |> MishkaInstaller.Event.Event.get(event)
          |> Enum.sort_by(&{&1.priority, inspect(&1.name)})
          |> Enum.map(fn plugin ->
            %{
              key: hook_key(plugin.name),
              name: Installed.hook_name(plugin.name),
              by: Extensions.humanise(plugin.extension),
              plugin: to_string(plugin.extension),
              priority: plugin.priority,
              on?: true,
              lock?: false,
              pin?: false,
              installer_off?: plugin.status in [:stopped, :held]
            }
          end)

        Map.put(acc, place, hooks)
    end
  end

  defp ordered(hooks, saved) when is_list(saved) do
    by_key = Map.new(hooks, &{&1.key, &1})

    kept =
      for %{"key" => key} = entry <- saved, hook = by_key[key], hook != nil do
        %{hook | on?: hook.lock? or entry["on"] != false}
      end

    keys = MapSet.new(kept, & &1.key)
    pinned(kept ++ Enum.reject(hooks, &MapSet.member?(keys, &1.key)))
  end

  defp ordered(hooks, _saved), do: pinned(hooks)

  defp pinned(hooks) do
    {pin, rest} = Enum.split_with(hooks, & &1.pin?)
    pin ++ rest
  end

  @doc """
  A `draft` a person has not saved, over the `hooks/1` read now: their order and switches, without
  the hooks that are gone and with the new ones at the end of their place.
  """
  @spec redrafted(%{atom() => [map()]}, %{atom() => [map()]}) :: %{atom() => [map()]}
  def redrafted(hooks, draft) do
    Map.new(hooks, fn {place, now} ->
      off = for %{plugin_off?: true, plugin: plugin} <- now, into: MapSet.new(), do: plugin
      wanted = for hook <- Map.get(draft, place, []), do: entry(hook)
      {place, now |> ordered(wanted) |> plugin_off(off)}
    end)
  end

  # A hook of a package the site switched off, or the installer stopped, shows as off whatever its
  # own switch says; `own_on?` keeps that switch, so a save does not lose it.
  defp plugin_off(hooks, off) do
    Enum.map(hooks, fn hook ->
      blocked? = MapSet.member?(off, hook.plugin) or Map.get(hook, :installer_off?, false)

      Map.merge(hook, %{
        on?: hook.on? and not blocked?,
        own_on?: hook.on?,
        plugin_off?: MapSet.member?(off, hook.plugin),
        installer_off?: Map.get(hook, :installer_off?, false)
      })
    end)
  end

  @doc """
  Saves the order and the switches `hooks` (`%{place => [%{key:, on?:}]}`) for `site_id` as
  `actor`. The engine's acts stay on and the pinned one first, whatever is saved.
  """
  @spec save(map(), String.t() | nil, map()) :: {:ok, map()} | {:error, term()}
  def save(actor, site_id, hooks) do
    stored =
      Map.new(@places, fn place ->
        {to_string(place), for(hook <- Map.get(hooks, place, []), do: entry(hook))}
      end)

    Store.put(actor, site_id, @key, stored)
  end

  defp entry(hook), do: %{"key" => hook.key, "on" => own_on?(hook)}

  defp own_on?(%{plugin_off?: true} = hook), do: hook.own_on?
  defp own_on?(%{installer_off?: true} = hook), do: hook.own_on?
  defp own_on?(hook), do: hook.on?

  @doc """
  Whether the engine calls any plugin around a step of `site_id`, on any of the three step
  events (`chain/2`), as a memory run would not (the Audit's `memory_pipeline`). A plugin whose
  module exports `missed_in_memory?/0` answering `false` is not counted: it acts only on steps that
  never run in memory, as Automation's own two do.
  """
  @spec plugged?(String.t() | nil) :: boolean()
  def plugged?(site_id),
    do: @events |> Map.keys() |> Enum.flat_map(&called(&1, site_id)) |> Enum.any?(&missed?/1)

  @doc "Whether the engine calls the plugin `module` on `event` for `site_id` (`chain/2`)."
  @spec on?(String.t(), module(), String.t() | nil) :: boolean()
  def on?(event, module, site_id), do: module in called(event, site_id)

  defp missed?(module),
    do: not function_exported?(module, :missed_in_memory?, 0) or module.missed_in_memory?()

  defp called(event, site_id) do
    case chain(event, site_id) do
      :none ->
        []

      :installer ->
        Enum.map(ModuleStateCompiler.event_module(event).initialize().plugins, & &1.name)

      modules ->
        modules
    end
  end

  @doc """
  The plugins the engine calls on `event` for `site_id`: `:none` when no plugin is on the event,
  `:installer` when the site keeps the installer's compiled chain as it is (or it cannot run), else the plugin
  modules to call, in order (see the moduledoc). A step event follows the site's order and
  switches; any other event (`automation:run:before_start`, `automation:ai:tool:before_call`)
  only drops the packages the site switched off.
  """
  @spec chain(String.t(), String.t() | nil) :: :none | :installer | [module()]
  def chain(event, site_id) do
    case ModuleStateCompiler.event_module(event) do
      nil -> :none
      module -> chain(module.mode(), module.initialize().plugins, event, site_id)
    end
  end

  defp chain(:ok, plugins, event, site_id) do
    off = Installed.off(site_id)
    kept = Enum.reject(plugins, &MapSet.member?(off, to_string(&1.extension)))
    ordered = site_order(kept, place(event), site_id)

    case ordered == plugins do
      true -> :installer
      false -> Enum.map(ordered, & &1.name)
    end
  end

  defp chain(_cannot_run, _plugins, _event, _site_id), do: :installer

  defp site_order(plugins, nil, _site_id), do: plugins

  defp site_order(plugins, place, site_id) do
    case Map.get(Store.map(@key, site_id), to_string(place)) do
      [_ | _] = saved ->
        at =
          saved |> Enum.with_index() |> Map.new(fn {entry, at} -> {entry["key"], {at, entry}} end)

        plugins
        |> Enum.reject(&match?({_at, %{"on" => false}}, at[hook_key(&1.name)]))
        |> Enum.with_index()
        |> Enum.sort_by(fn {plugin, own} -> saved_place(at[hook_key(plugin.name)], own) end)
        |> Enum.map(fn {plugin, _own} -> plugin end)

      _unset ->
        plugins
    end
  end

  defp saved_place({saved_at, _entry}, own), do: {0, saved_at, own}
  defp saved_place(nil, own), do: {1, own, own}
end
