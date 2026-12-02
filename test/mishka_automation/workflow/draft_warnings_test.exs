# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Plugins.PermanentSteps do
  @moduledoc false
  def call(%{types: types} = data),
    do: {:reply, %{data | types: types ++ [MishkaAutomation.Workflow.DraftWarningsTest.Pay]}}
end

defmodule MishkaAutomation.Workflow.DraftWarningsTest do
  # `register!/2` rebuilds a global event.
  use MishkaAutomation.DataCase, async: false

  alias MishkaAutomation.Resources.Changes.Draft, as: DraftChange
  alias MishkaAutomation.Workflow.Draft
  alias MishkaCmsCore.Test.Installer

  defmodule Pay do
    @moduledoc false
    use MishkaAutomation.StepType,
      key: "test.pay",
      kind: :tool,
      effect: :permanent,
      outcomes: ["ok"]

    @impl MishkaAutomation.StepType
    def label, do: "Pay"

    @impl MishkaAutomation.StepType
    def summary, do: "Takes a payment."

    @impl Jido.Action
    def run(_params, _context), do: {:ok, %{outcome: "ok", output: %{}}}
  end

  setup do
    :ok =
      Installer.register!(
        MishkaAutomation.Test.Plugins.PermanentSteps,
        MishkaAutomation.StepTypes.event()
      )
  end

  defp draft(rules) do
    %{
      "meta" => %{"name" => "Pay"},
      "trigger" => %{"type" => "manual"},
      "groups" => [%{"key" => "main", "name" => "Checkout", "rules" => rules}],
      "steps" => [%{"id" => "pay", "group" => "main", "type" => "test.pay", "name" => "Pay"}]
    }
  end

  test "a retried in-order group holding a step that cannot be undone is warned about, not refused" do
    draft = draft(%{"retry" => %{"times" => 1}})
    assert {:ok, _definition} = Draft.definition(draft)
    assert [%{group: "main", step: "pay", message: message}] = Draft.warnings(draft)
    assert message =~ "cannot be undone"
    assert [%{"warning" => true, "group" => "main"}] = DraftChange.problems(draft)
  end

  test "no retry, no warning" do
    assert Draft.warnings(draft(%{})) == []
    assert DraftChange.problems(draft(%{})) == []
  end

  test "a warned draft publishes" do
    site = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = MishkaAutomation.create_project!(%{name: "Pay"}, actor: admin, tenant: site.id)

    workflow =
      MishkaAutomation.create_workflow!(
        %{project_id: project.id, draft: draft(%{"retry" => %{"times" => 1}})},
        actor: admin,
        tenant: site.id
      )

    assert [%{"warning" => true}] = workflow.draft_problems

    assert {:ok, %{state: :active}} =
             MishkaAutomation.publish_workflow(workflow, actor: admin, tenant: site.id)
  end
end
