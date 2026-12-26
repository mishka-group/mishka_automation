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

  defp events(resource), do: after_events(resource) ++ asks(resource)

  defp after_events(resource) do
    ways = ways(resource)
    names = Enum.flat_map(@written, &Map.get(ways, &1, []))

    case Map.has_key?(ways, :create) or Map.has_key?(ways, :update) do
      true -> names ++ [PluginHook.save_event_name(resource)]
      false -> names
    end
  end

  @doc """
  The `"<app>:<resource>:after_<action>"` events the core's notifier fires on `resource`, by the
  kind of action: `%{create: [...], update: [...], destroy: [...]}`, a kind with no action left
  out. `%{}` for a resource without the notifier. An "any way" choice of the trigger picker
  (`MishkaAutomation.Triggers.Events`) taps every event of one kind: `:destroy` holds a destroy
  that archives (Page's `:destroy`) and one that deletes alike, as the notifier fires both.
  """
  @spec ways(module()) :: %{optional(:create | :update | :destroy) => [String.t(), ...]}
  def ways(resource) do
    case PluginHook in Ash.Resource.Info.notifiers(resource) do
      true ->
        for action <- Ash.Resource.Info.actions(resource),
            action.type in @written,
            reduce: %{} do
          ways ->
            name = PluginHook.event_name(resource, action.name)
            Map.update(ways, action.type, [name], &(&1 ++ [name]))
        end

      false ->
        %{}
    end
  end

  @doc """
  The events of `resource` that are one act under two names, by each of the two: an action and the
  one a master runs in its place (`:publish` and `:master_publish`,
  `MishkaAutomation.Scope.action/2`), of the same kind. A page runs one or the other by who is
  signed in, so a trigger on either starts on both (`MishkaAutomation.Triggers.Events`).

      %{"blog:blog_post:after_publish" => ["blog:blog_post:after_publish", "blog:blog_post:after_master_publish"],
        "blog:blog_post:after_master_publish" => ["blog:blog_post:after_publish", "blog:blog_post:after_master_publish"]}
  """
  @spec twins(module()) :: %{optional(String.t()) => [String.t(), ...]}
  def twins(resource) do
    for events <- [asks(resource) | Map.values(ways(resource))],
        event <- events,
        master = String.replace(event, ~r/:(after|before)_/, ":\\1_master_"),
        master in events,
        name <- [event, master],
        into: %{},
        do: {name, [event, master]}
  end

  @doc """
  The `"<app>:<resource>:before_<action>"` events of `resource`: one for each create, update and
  destroy action that runs the core's `PluginBeforeHook`, which hands the action's changeset and
  reads the one that comes back, and `"<app>:<resource>:before_save"` for those that run it with
  `event: :save`.
  """
  @spec asks(module()) :: [String.t()]
  def asks(resource) do
    for action <- Ash.Resource.Info.actions(resource),
        action.type in @written,
        event <- asked(resource, action),
        uniq: true,
        do: event
  end

  defp asked(resource, action), do: for({asks, _told} <- asked_told(resource, action), do: asks)

  # Each event the action asks with the one the notifier fires once it is done.
  defp asked_told(resource, action) do
    for %Ash.Resource.Change{change: {PluginBeforeHook, opts}} <- Map.get(action, :changes, []) do
      case opts[:event] do
        nil ->
          {named(resource, "before_#{action.name}"), PluginHook.event_name(resource, action.name)}

        :save ->
          {named(resource, "before_save"), PluginHook.save_event_name(resource)}

        event ->
          {named(resource, "before_#{event}"), PluginHook.event_name(resource, action.name)}
      end
    end
  end

  @doc """
  The event the core's notifier fires once the action that asks `event`, one of `asks/1`, is done:
  `after_publish` for `before_publish`, `after_save` for `before_save`. nil for a resource without
  the notifier, which tells nobody.
  """
  @spec told_after(module(), String.t()) :: String.t() | nil
  def told_after(resource, event) do
    fired = after_events(resource)

    told =
      for action <- Ash.Resource.Info.actions(resource),
          {^event, told} <- asked_told(resource, action),
          told in fired,
          do: told

    List.first(told)
  end

  @doc """
  Whether `event`, one of `asks/1`, is not asked when a master does the same: the action it is named
  for has a `master_` twin that does not fire it. A person who picks the event is told so. An action
  beside a `tenant_` one is no site admin's (`:create` of an account, whose `:master_create` twins
  `:tenant_create`), so it has no such twin.
  """
  @spec master_unasked?(module(), String.t()) :: boolean()
  def master_unasked?(resource, event) do
    actions = Map.new(Ash.Resource.Info.actions(resource), &{to_string(&1.name), &1})

    Enum.any?(actions, fn {name, _action} ->
      twin = actions["master_" <> name]

      named(resource, "before_" <> name) == event and twin != nil and
        not is_map_key(actions, "tenant_" <> name) and event not in asked(resource, twin)
    end)
  end

  @doc """
  The name `what` takes on `resource` beside the core's own (`"<app>:<resource>:<what>"`), as
  `PluginHook.event_name/2` spells the app and the resource: `named(Media, "any_create")` is
  `"cms_core:media:any_create"`.
  """
  @spec named(module(), String.t()) :: String.t()
  def named(resource, what) do
    [app, thing | _after] = String.split(PluginHook.event_name(resource, :x), ":")
    "#{app}:#{thing}:#{what}"
  end
end
