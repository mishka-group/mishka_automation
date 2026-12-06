# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.BuilderSheetTabs do
  @moduledoc """
  Adds the Drafts and Versions tabs to the workflow builder's History sheet, on the builder's
  `builder:sheet:tabs` registry, for the workflow kind only (`editors: ["automation.workflow"]`):

    * `drafts` (`MishkaAutomationWeb.Builder.DraftsTab`): the named drafts, `config: %{drafts:
      true}` with its `run`, so the builder saves a named draft through it;
    * `versions` (`MishkaAutomationWeb.Builder.VersionsTab`): the published versions.

  Another extension adds its own tab beside them the same way, naming the same editor.
  """
  use MishkaInstaller.Event.Hook, event: "builder:sheet:tabs", initial: %{priority: 50}

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaCmsCore.Builder.Descriptor

  @impl true
  def call(%{tabs: tabs} = payload), do: {:reply, %{payload | tabs: tabs ++ entries()}}
  def call(payload), do: {:reply, payload}

  @doc "The two tabs, as the builder collects them."
  @spec entries() :: [Descriptor.t()]
  def entries do
    [
      entry(%{
        key: "drafts",
        label: gettext_noop("Drafts"),
        icon: "layers",
        priority: 20,
        render: MishkaAutomationWeb.Builder.DraftsTab,
        run: {MishkaAutomationWeb.Builder.DraftsTab, :save},
        config: %{drafts: true}
      }),
      entry(%{
        key: "versions",
        label: gettext_noop("Versions"),
        icon: "history",
        priority: 30,
        render: MishkaAutomationWeb.Builder.VersionsTab
      })
    ]
  end

  defp entry(attrs) do
    {:ok, entry} =
      attrs
      |> Map.merge(%{kind: :sheet_tab, editors: [MishkaAutomationWeb.Builder.WorkflowKind.key()]})
      |> Descriptor.builder()

    entry
  end
end
