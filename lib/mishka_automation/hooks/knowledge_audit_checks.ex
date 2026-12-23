# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.KnowledgeAuditChecks do
  @moduledoc """
  Adds Knowledge's findings to the workflow editor's Audit on the builder's
  `builder:audit:checks` registry, for the workflow kind only:
  `MishkaAutomationWeb.Builder.KnowledgeAudit` (a Keep a note step that names a memory the person
  may not keep notes in, one that keeps notes where the workflow's searches never read, and a step
  that adds notes with no memory the person may read).
  Another extension adds its own findings beside them the same way.
  """
  use MishkaInstaller.Event.Hook, event: "builder:audit:checks", initial: %{priority: 50}

  alias MishkaAutomationWeb.Builder.{KnowledgeAudit, WorkflowKind}

  @impl true
  def call(%{checks: checks, editor: editor, document: document, ctx: ctx} = payload)
      when is_list(checks) and is_map(ctx) do
    case editor == WorkflowKind.key() do
      true -> {:reply, %{payload | checks: checks ++ KnowledgeAudit.findings(document, ctx)}}
      false -> {:reply, payload}
    end
  end

  def call(payload), do: {:reply, payload}
end
