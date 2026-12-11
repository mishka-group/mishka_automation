# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.ResourceEvents do
  @moduledoc """
  Automation's plugin on the installer's `"mishka_installer:event:discovery"` event: it gives
  `MishkaInstaller.Event.Discovery` the event names an Ash resource fires through the core, which
  are built at run time and so are not in the bytecode Discovery reads:

    * `"<app>:<resource>:after_<action>"` for each create, update and destroy action of a resource
      that has the core's notifier (`MishkaCmsCore.Runtime.Resources.Notifiers.PluginHook`), and
      `"<app>:<resource>:after_save"` when it has a create or an update;
    * `"<app>:<resource>:before_<action>"` for each action that runs the core's
      `MishkaCmsCore.Runtime.Resources.Changes.PluginBeforeHook`.

  Each entry carries the resource as its `:module`, so `MishkaAutomation.Triggers.Events` knows
  its fields. The resources are those of every Ash domain a loaded app lists in its
  `:ash_domains` config. Names are made with `PluginHook.event_name/2`, so they are the names
  fired.

  Discovery runs it in its own process on every scan, never on a request.
  """

  use MishkaInstaller.Event.Hook,
    event: "mishka_installer:event:discovery",
    initial: %{priority: 50}

  alias MishkaCmsCore.Runtime.Resources.Changes.PluginBeforeHook
  alias MishkaCmsCore.Runtime.Resources.Notifiers.PluginHook

  @written [:create, :update, :destroy]

  @impl true
  def call(entries) when is_list(entries) do
    found = MapSet.new(entries, &Map.get(&1, :event))

    added =
      for entry <- entries(),
          not MapSet.member?(found, entry.event),
          uniq: true,
          do: entry

    {:reply, entries ++ added}
  end

  def call(entries), do: {:reply, entries}

  @doc "Every event name the Ash resources of the loaded apps fire through the core, see the moduledoc."
  @spec entries() :: [%{event: String.t(), app: atom(), module: module()}]
  def entries do
    for resource <- resources(),
        app = Application.get_application(resource),
        not is_nil(app),
        event <- events(resource),
        do: %{event: event, app: app, module: resource}
  end

  defp resources do
    domains =
      for {app, _description, _version} <- Application.loaded_applications(),
          domain <- List.wrap(Application.get_env(app, :ash_domains)),
          uniq: true,
          do: domain

    for domain <- domains,
        Code.ensure_loaded?(domain),
        resource <- Ash.Domain.Info.resources(domain),
        uniq: true,
        do: resource
  end

  defp events(resource) do
    actions = Ash.Resource.Info.actions(resource)
    after_events(resource, actions) ++ before_events(resource, actions)
  end

  defp after_events(resource, actions) do
    case PluginHook in Ash.Resource.Info.notifiers(resource) do
      true ->
        written = Enum.filter(actions, &(&1.type in @written))
        saved? = Enum.any?(written, &(&1.type in [:create, :update]))
        names = Enum.map(written, &PluginHook.event_name(resource, &1.name))

        case saved? do
          true -> names ++ [PluginHook.save_event_name(resource)]
          false -> names
        end

      false ->
        []
    end
  end

  defp before_events(resource, actions) do
    for action <- actions,
        action.type in @written,
        Enum.any?(Map.get(action, :changes, []), &before_hook?/1) do
      [app, thing | _after] = String.split(PluginHook.event_name(resource, action.name), ":")
      "#{app}:#{thing}:before_#{action.name}"
    end
  end

  defp before_hook?(%Ash.Resource.Change{change: {PluginBeforeHook, _opts}}), do: true
  defp before_hook?(_change), do: false
end
