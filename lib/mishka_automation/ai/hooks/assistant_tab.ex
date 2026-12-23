# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Hooks.AssistantTab do
  @moduledoc """
  Brings the assistant (`MishkaAutomation.AI.Assistant`) to the workflow builder, on its
  `builder:rails` registry, for the workflow kind only (#324): it draws the Assistant tab
  (`MishkaAutomationWeb.AI.AssistantTab`), and its key is what an ask is opened under.

  It is there on a site that has no model yet too, because the tab itself says what is missing and
  where it is set.
  """
  use MishkaInstaller.Event.Hook, event: "builder:rails", initial: %{priority: 50}

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.AI.Assistant
  alias MishkaAutomationWeb.AI.AssistantTab
  alias MishkaAutomationWeb.Builder.WorkflowKind
  alias MishkaCmsCore.Builder.Descriptor

  @impl true
  def call(%{tabs: tabs} = payload), do: {:reply, %{payload | tabs: tabs ++ [assistant()]}}
  def call(payload), do: {:reply, payload}

  @doc "The assistant, as the builder collects it."
  @spec assistant() :: Descriptor.t()
  def assistant do
    {:ok, assistant} =
      Descriptor.builder(%{
        key: Assistant.key(),
        kind: :ai_backend,
        label: gettext_noop("Assistant"),
        editors: [WorkflowKind.key()],
        render: AssistantTab,
        # Drawn with the builder's colour tokens, as the kind's own parts are.
        config: %{own: true}
      })

    assistant
  end
end
