# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Hooks.Audit do
  @moduledoc """
  Adds the AI steps' findings to the workflow editor's Audit on the builder's
  `builder:audit:checks` registry, for the workflow kind only
  (`MishkaAutomationWeb.AI.StepAudit`): a model with no key, a judge that grades its own work, an
  agent with no most cost, a tool card nobody may answer, and a start from outside that reaches an
  agent which changes things with nobody asked, or an AI step no budget holds. Another extension
  adds its own findings beside them the same way.
  """
  use MishkaInstaller.Event.Hook, event: "builder:audit:checks", initial: %{priority: 60}

  alias MishkaAutomationWeb.AI.StepAudit
  alias MishkaAutomationWeb.Builder.WorkflowKind

  @impl true
  def call(%{checks: checks, editor: editor, document: document, ctx: ctx} = payload)
      when is_list(checks) and is_map(ctx) do
    case editor == WorkflowKind.key() do
      true -> {:reply, %{payload | checks: checks ++ StepAudit.findings(document, ctx)}}
      false -> {:reply, payload}
    end
  end

  def call(payload), do: {:reply, payload}
end
