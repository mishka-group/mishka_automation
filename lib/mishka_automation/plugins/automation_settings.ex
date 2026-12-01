# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Plugins.AutomationSettings do
  @moduledoc """
  Registers Automation's settings with the Settings page through the `settings:register`
  mishka_installer hook, under the **Automation** tab, group **Runs**, each a value for every site
  that a site may change for itself (`scope: :both`):

    * `automation.runs.max_seconds`: how long a run may take, in seconds; `0` is no limit, and
      empty takes the app's (one day unless the config says otherwise);
    * `automation.runs.count_waiting`: whether time a run spends waiting for a person counts
      against that limit; off unless set, so a card keeps its own expiry.

  `MishkaAutomation.Defaults` reads them between the app config and the `automation:limits`
  event, and a workflow's own `limits.max_run_seconds` wins over them. Registered in
  `MishkaAutomation.Application`.
  """

  use MishkaInstaller.Event.Hook, event: "settings:register", initial: %{priority: 45}
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Defaults
  alias MishkaCmsCore.Settings

  @impl true
  def call(%{definitions: definitions} = data),
    do: {:reply, %{data | definitions: definitions ++ definitions()}}

  def call(data), do: {:reply, data}

  @doc "Automation's setting definitions."
  @spec definitions() :: [map()]
  def definitions do
    keys = Defaults.setting_keys()

    [
      Settings.define(keys.max_seconds, :integer,
        default: nil,
        min: 0,
        max: 2_592_000,
        category: "automation",
        group: gettext_noop("Runs"),
        scope: :both,
        source: :plugin,
        label: gettext_noop("Time limit for a run (seconds)"),
        description:
          gettext_noop(
            "How long one run of a workflow may take before it stops. 0 is no limit; empty takes the app's, one day. A workflow's own limit wins over this."
          )
      ),
      Settings.define(keys.count_waiting, :boolean,
        default: nil,
        category: "automation",
        group: gettext_noop("Runs"),
        scope: :both,
        source: :plugin,
        label: gettext_noop("Count time spent waiting for a person"),
        description:
          gettext_noop(
            "Off: while a run waits for a person's answer its time limit stands still, and the card keeps its own expiry. On: waiting counts like any other time."
          )
      )
    ]
  end
end
