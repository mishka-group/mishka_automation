# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Settings do
  @moduledoc """
  The four settings of the plugin Coding agents, declared on `"automation:plugin:settings"` as any
  plugin declares its own (`MishkaAutomation.Settings.PluginSettings`) and drawn on its page.
  `MishkaAutomation.Coding.settings/1` reads them. The boxes to choose from are the installed ones
  (`MishkaAutomation.Coding.Box`).
  """

  use MishkaInstaller.Event.Hook, event: "automation:plugin:settings", initial: %{priority: 10}
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.{Coding, Plugins}

  @impl true
  def call(%{settings: settings} = data),
    do: {:reply, %{data | settings: Map.put(settings, Coding.plugin(), fields())}}

  def call(data), do: {:reply, data}

  defp fields do
    [
      %{
        name: "box",
        type: :select,
        label: gettext("Sandbox by default"),
        note:
          gettext(
            "Untrusted work, such as a pull request from outside, always runs in gVisor or a microVM."
          ),
        options: for(box <- Plugins.infos(:coding_boxes), do: {box.label, box.key}),
        default: "container"
      },
      %{
        name: "rounds",
        type: :number,
        label: gettext("Fix rounds after a failed check"),
        unit: gettext("rounds"),
        min: 0,
        max: 5,
        default: 2,
        span: 1
      },
      %{
        name: "dollars",
        type: :number,
        label: gettext("A task may cost at most"),
        note:
          gettext(
            "For a task that names no limit, when a runner starts its agent: over all its attempts, and at most one question to the model more. The key on that machine pays."
          ),
        unit: gettext("US dollars"),
        min: 1,
        max: 500,
        default: 5,
        span: 1
      },
      %{
        name: "wait",
        type: :number,
        label: gettext("A step waits for a machine"),
        unit: gettext("hours"),
        min: 0,
        max: 72,
        default: 2,
        span: 1
      }
    ]
  end
end
