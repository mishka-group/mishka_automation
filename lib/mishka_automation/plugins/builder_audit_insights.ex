# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Plugins.BuilderAuditInsights do
  @moduledoc """
  Adds Automation's card over the workflow editor's Audit on the builder's
  `builder:audit:insights` registry, for the workflow kind only (`editors:
  ["automation.workflow"]`): `MishkaAutomationWeb.Builder.Insights`, what the workflow's runs say
  about its draft. Another extension adds its own card beside it the same way.
  """
  use MishkaInstaller.Event.Hook, event: "builder:audit:insights", initial: %{priority: 50}

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaCmsCore.Builder.Descriptor

  @impl true
  def call(%{panels: panels} = payload), do: {:reply, %{payload | panels: panels ++ [entry()]}}
  def call(payload), do: {:reply, payload}

  @doc "The card, as the builder collects it."
  @spec entry() :: Descriptor.t()
  def entry do
    {:ok, entry} =
      Descriptor.builder(%{
        key: "automation-runs",
        kind: :audit_insight,
        label: gettext_noop("From its runs"),
        priority: 50,
        render: MishkaAutomationWeb.Builder.Insights,
        editors: [MishkaAutomationWeb.Builder.WorkflowKind.key()]
      })

    entry
  end
end
