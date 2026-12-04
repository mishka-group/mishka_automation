# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.InsightsTest do
  @moduledoc """
  Automation's card over the workflow editor's Audit (`builder:audit:insights`): the steps its last
  runs did not reach, the risks the draft carries, and the plugin that hands the card only to the
  workflow editor.
  """
  use MishkaAutomation.DataCase, async: true

  alias MishkaAutomation.Plugins.BuilderAuditInsights
  alias MishkaAutomationWeb.Builder.{Insights, WorkflowKind}

  @document %{
    nodes: [
      %{id: "trigger", type: "trigger", label: "By hand"},
      %{id: "fetch", type: "http", label: "Fetch the page"},
      %{id: "approve", type: "approval", label: "Approve"}
    ]
  }

  test "the steps the last runs never reached are named, once a run finished" do
    runs = %{recent: %{"finished" => 3}, reached: MapSet.new(["fetch"])}
    assert Insights.untaken(@document, runs) == ["Approve"]

    assert Insights.untaken(@document, %{recent: %{"finished" => 0}, reached: MapSet.new()}) ==
             []
  end

  test "a step that reaches outside is a risk" do
    assert ["One step reaches outside this app."] = Insights.risks(@document)
    assert Insights.risks(%{nodes: []}) == []
  end

  test "the card is the workflow editor's own" do
    entry = BuilderAuditInsights.entry()
    assert entry.kind == :audit_insight
    assert entry.editors == [WorkflowKind.key()]
    assert entry.render == Insights
  end

  test "a workflow that never ran reads no numbers and reaches nothing" do
    site = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = MishkaAutomation.create_project!(%{name: "Content"}, actor: admin, tenant: site.id)

    workflow =
      MishkaAutomation.create_workflow!(%{name: "Quiet", project_id: project.id},
        actor: admin,
        tenant: site.id
      )

    assert {:ok, %{reached: reached}} = Insights.runs(workflow.id, admin)
    assert MapSet.size(reached) == 0
  end
end
