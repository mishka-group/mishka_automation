# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.SiteZone do
  @moduledoc """
  What follows a site's time zone moves with it: when the setting `MishkaAutomation.SiteClock` reads is
  saved, a job works out the next time of every schedule on "Same as the site"
  (`MishkaAutomation.Resources.Actions.FollowZone`), of that site, or of every site for the Global value.

  A plain mishka_installer plugin on the core's `cms_core:setting:after_save`
  (`MishkaCmsCore.Runtime.Resources.Notifiers.PluginHook.save_event_name/1`), which a site admin's and a
  master's save both fire. `MishkaAutomation.Hooks.SiteZoneInherited` and
  `MishkaAutomation.Hooks.SiteZoneInheritedByMaster` hear a site going back to the Global value.
  """

  alias MishkaAutomation.SiteClock
  alias MishkaCmsCore.Runtime.Resources.Notifiers.PluginHook
  alias MishkaCmsCore.Runtime.Resources.Setting

  use MishkaInstaller.Event.Hook,
    event: PluginHook.save_event_name(Setting),
    initial: %{priority: 60}

  @impl true
  def call(setting, _meta) do
    :ok = changed(setting)
    {:reply, setting}
  end

  @doc "Queues the job when `setting` is the time zone of its site, and does nothing for any other."
  @spec changed(map()) :: :ok
  def changed(%{key: key, site_id: site_id}) do
    if key == SiteClock.setting() do
      AshOban.schedule(MishkaAutomation.Trigger, :follow_zone,
        action_arguments: %{site_id: site_id}
      )
    end

    :ok
  end
end

defmodule MishkaAutomation.Hooks.SiteZoneInherited do
  @moduledoc "As `MishkaAutomation.Hooks.SiteZone`, for a site admin who takes the site's own time zone away."

  alias MishkaCmsCore.Runtime.Resources.Notifiers.PluginHook
  alias MishkaCmsCore.Runtime.Resources.Setting

  use MishkaInstaller.Event.Hook,
    event: PluginHook.event_name(Setting, :destroy),
    initial: %{priority: 60}

  @impl true
  def call(setting, _meta) do
    :ok = MishkaAutomation.Hooks.SiteZone.changed(setting)
    {:reply, setting}
  end
end

defmodule MishkaAutomation.Hooks.SiteZoneInheritedByMaster do
  @moduledoc "As `MishkaAutomation.Hooks.SiteZoneInherited`, for a master."

  alias MishkaCmsCore.Runtime.Resources.Notifiers.PluginHook
  alias MishkaCmsCore.Runtime.Resources.Setting

  use MishkaInstaller.Event.Hook,
    event: PluginHook.event_name(Setting, :master_destroy),
    initial: %{priority: 60}

  @impl true
  def call(setting, _meta) do
    :ok = MishkaAutomation.Hooks.SiteZone.changed(setting)
    {:reply, setting}
  end
end
