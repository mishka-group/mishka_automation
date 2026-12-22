# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Hooks.Library do
  @moduledoc """
  Fills the Tools and Skills tabs of the workflow builder's Library, on the builder's
  `builder:components` registry, for the workflow kind only: each tab's one entry draws its body
  (`MishkaAutomationWeb.AI.Library`). The builder shows the tabs only when it can draw such an entry
  (`MishkaAutomationWeb.Builder.Library.drawn?/1`); without them the step's own Tools and Skills
  chips are the way.
  """
  use MishkaInstaller.Event.Hook, event: "builder:components", initial: %{priority: 60}

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomationWeb.AI.Library
  alias MishkaAutomationWeb.Builder.WorkflowKind
  alias MishkaCmsCore.Builder.Descriptor

  @impl true
  def call(%{entries: entries} = payload),
    do: {:reply, %{payload | entries: entries ++ tabs()}}

  def call(payload), do: {:reply, payload}

  @doc "The entries that draw the two tabs, as the builder collects them."
  @spec tabs() :: [Descriptor.t()]
  def tabs,
    do: [
      tab("tools", gettext_noop("Tools"), {Library, :tools}),
      tab("skills", gettext_noop("Skills"), {Library, :skills})
    ]

  # `own`: it is drawn with the builder's colour tokens, as the kind's own parts are.
  defp tab(name, label, render) do
    {:ok, tab} =
      Descriptor.builder(%{
        key: name <> ":shelf",
        kind: :palette_entry,
        label: label,
        group: name,
        render: render,
        config: %{own: true},
        editors: [WorkflowKind.key()]
      })

    tab
  end
end
