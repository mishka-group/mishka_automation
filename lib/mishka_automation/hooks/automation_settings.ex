# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.AutomationSettings do
  @moduledoc """
  Gates every setting Automation keeps for a site through the `settings:register` mishka_installer
  hook: one definition with `match: :prefix` over `automation.`, so writing any of them takes
  Automation's settings area (`admin:dashboard:automation:settings`, or its API twin) instead of
  the CMS's own setting area.

  The settings themselves are drawn and saved on Automation's own Settings page
  (`MishkaAutomationWeb.Live.Admin.Dashboard.Settings.Index`): the switch "Automation is on"
  (`MishkaAutomation.Settings.Switch`) and the site's limits (`MishkaAutomation.Settings.SiteLimits`). A prefix
  definition is never seeded, listed or drawn, so they are not drawn a second time on the CMS's
  settings page. Registered in `MishkaAutomation.Application`.

  The hub's rules (`automation.hub.rules`, `MishkaAutomation.Hub.Rules.Kept`), a site's open
  index (`automation.hub.open_index`, `MishkaAutomation.Resources.Changes.HubOpenIndex`) and a
  built-in MCP turned off (`automation.hub.group_off.<key>`, `MishkaAutomation.Hub.Settings`,
  ADR 0028) take the hub's manage area instead, a longer prefix of their own.

  The sites a master opened to MCPs without sign-in (`MishkaAutomation.Hub.Open.sites_key/0`) and
  their ceilings (`MishkaAutomation.Hub.OpenLimits.keys/0`) are a master's alone (scope
  `:master`), not drawn on the CMS's settings page: a master keeps them on Automation's Settings
  page, MCPs without sign-in (`MishkaAutomationWeb.Settings.OpenMcps`).

  It also declares the master-only list of the sites that may run workflows in memory
  (`MishkaAutomation.Memory.sites_key/0`, ADR 0017), each server's memory cap
  (`MishkaAutomation.Memory.NodeCap.key/0`, a master's, drawn on the same Settings part) and, for each script language that is not on by default
  (`MishkaAutomation.ScriptLanguage`, such as Elixir), the master-only list of the sites that may
  write it (`MishkaAutomation.ScriptLanguages.sites_key/1`, scope `:master`, site ids). It is not
  drawn on the CMS's settings page (`visible: false`), where it could only be typed as ids: a
  master picks the sites by name on Automation's Settings page, Script languages
  (`MishkaAutomationWeb.Settings.Scripts`). The languages are read when the definitions are
  gathered, so a language an extension adds is listed once the settings gather them again.
  """

  use MishkaInstaller.Event.Hook, event: "settings:register", initial: %{priority: 45}

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.{Plugins, ScriptLanguages}
  alias MishkaCmsCore.Settings

  @areas ["admin:dashboard:automation:settings", "admin:api:automation:settings"]

  @impl true
  def call(%{definitions: definitions} = data),
    do: {:reply, %{data | definitions: definitions ++ definitions()}}

  def call(data), do: {:reply, data}

  @doc """
  Automation's setting definitions: the gate of every `automation.` key, and the sites list of
  each script language a master turns on.
  """
  @spec definitions() :: [map()]
  def definitions do
    [
      Settings.define("automation.", :string,
        match: :prefix,
        category: "automation",
        source: :plugin,
        permission: @areas
      )
      | [hub_rules(), open_index(), group_off(), open_sites(), memory_sites(), node_cap()] ++
          open_ceilings() ++ language_sites()
    ]
  end

  # The hub's rules (`MishkaAutomation.Hub.Rules.Kept`) are the hub's managers' to write, not
  # the settings area's: a prefix definition only says what writing the key takes.
  defp hub_rules,
    do:
      Settings.define(MishkaAutomation.Hub.Rules.Kept.key(), :string,
        match: :prefix,
        category: "automation",
        source: :plugin,
        permission: ["admin:dashboard:automation:hub:manage", "admin:api:automation:hub:manage"]
      )

  defp open_index,
    do:
      Settings.define(MishkaAutomation.Resources.Changes.HubOpenIndex.key(), :string,
        match: :prefix,
        category: "automation",
        source: :plugin,
        permission: ["admin:dashboard:automation:hub:manage", "admin:api:automation:hub:manage"]
      )

  defp group_off,
    do:
      Settings.define(MishkaAutomation.Hub.Settings.group_off_prefix(), :boolean,
        match: :prefix,
        category: "automation",
        source: :plugin,
        permission: ["admin:dashboard:automation:hub:manage", "admin:api:automation:hub:manage"]
      )

  defp open_sites do
    Settings.define(MishkaAutomation.Hub.Open.sites_key(), :list,
      default: [],
      scope: :master,
      category: "automation",
      source: :plugin,
      group: gettext_noop("MCPs without sign-in"),
      validate: &site_ids?/1,
      visible: false,
      label: gettext_noop("Sites that may have MCPs without sign-in"),
      description:
        gettext_noop(
          "Only on these sites may an admin make an MCP anyone can call with no key; empty: no site. Picked on Automation's Settings page, MCPs without sign-in."
        )
    )
  end

  defp open_ceilings do
    most = MishkaAutomation.Hub.OpenLimits.most()

    for {name, key} <- MishkaAutomation.Hub.OpenLimits.keys() do
      Settings.define(key, :integer,
        default: nil,
        min: 1,
        max: Map.fetch!(most, name),
        scope: :master,
        category: "automation",
        source: :plugin,
        group: gettext_noop("MCPs without sign-in"),
        visible: false,
        label: gettext_noop("A ceiling of the MCPs without sign-in"),
        description:
          gettext_noop(
            "Calls a minute an open MCP may take; set by a master on Automation's Settings page, MCPs without sign-in."
          )
      )
    end
  end

  defp node_cap do
    Settings.define(MishkaAutomation.Memory.NodeCap.key(), :integer,
      default: nil,
      min: 1,
      scope: :master,
      category: "automation",
      source: :plugin,
      group: gettext_noop("Memory runs"),
      visible: false,
      label: gettext_noop("Memory runs at once on each server"),
      description:
        gettext_noop(
          "Every server holds at most this many memory runs in flight; empty: the app's ceiling. Set on Automation's Settings page, Memory runs."
        )
    )
  end

  defp memory_sites do
    Settings.define(MishkaAutomation.Memory.sites_key(), :list,
      default: [],
      scope: :master,
      category: "automation",
      source: :plugin,
      group: gettext_noop("Memory runs"),
      validate: &site_ids?/1,
      visible: false,
      label: gettext_noop("Sites that may run workflows in memory"),
      description:
        gettext_noop(
          "A memory run keeps no journal and is lost if the server stops, so only these sites may switch a workflow to memory; empty: no site. Picked on Automation's Settings page, Memory runs."
        )
    )
  end

  defp language_sites do
    for language <- ScriptLanguages.all(),
        not Plugins.values(language).on_by_default,
        label = language.info().label do
      Settings.define(ScriptLanguages.sites_key(language), :list,
        default: [],
        scope: :master,
        category: "automation",
        source: :plugin,
        group: gettext_noop("Script languages"),
        validate: &site_ids?/1,
        visible: false,
        label: {gettext_noop("Sites that may write {$language}"), language: label},
        description:
          gettext_noop(
            "Only these sites may write workflow code in this language, each person also needing its permission; empty: no site. Picked on Automation's Settings page, Script languages."
          )
      )
    end
  end

  defp site_ids?(ids) when is_list(ids),
    do: Enum.all?(ids, &match?({:ok, _uuid}, Ecto.UUID.cast(&1)))

  defp site_ids?(_value), do: false
end
