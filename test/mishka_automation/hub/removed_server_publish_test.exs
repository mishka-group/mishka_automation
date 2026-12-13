# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.RemovedServerPublishTest do
  @moduledoc """
  After an outside server is removed (#66), a workflow whose step calls one of its tools cannot
  be published, and the refusal names the tool.
  """
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.HubServer

  setup :automation_site

  test "a draft that calls a removed server's tool is refused with the tool's name", ctx do
    server =
      Ash.Seed.seed!(HubServer, %{
        site_id: ctx.site.id,
        name: "Issues",
        url: "https://issues.example.com/mcp",
        auth: "none",
        prefix: "issues",
        health: :healthy,
        tools: [%{"name" => "close_issue", "description" => "Closes an issue."}]
      })

    server
    |> Ash.Changeset.for_update(:remove, %{why: "Gone"}, tenant: ctx.site.id, authorize?: false)
    |> Ash.update!()

    draft = %{
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "g", "name" => "g"}],
      "steps" => [
        %{
          "id" => "close",
          "group" => "g",
          "type" => "cms.tool_call",
          "name" => "Close it",
          "settings" => %{"tool" => "outside:issues:close_issue", "args" => %{}}
        }
      ]
    }

    workflow =
      create_workflow!(%{project_id: ctx.project.id, name: "Closes", draft: draft}, opts(ctx))

    assert {:error, error} = MishkaAutomation.publish_workflow(workflow, opts(ctx))
    assert Exception.message(error) =~ "outside:issues:close_issue"
  end
end
