# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Trust.RiskClassTest do
  # Registers plugins on global installer events.
  use MishkaAutomation.Test.Case, async: false

  require Ash.Query

  alias MishkaAutomation.{Events, Plugins, RiskClass, StepRun, Tools}
  alias MishkaAutomation.Trust.Gate
  alias MishkaCmsCore.Agent.Operation
  alias MishkaCmsCore.Test.Installer

  describe "facts and kinds" do
    test "a step's kind follows its step type's effect, an HTTP GET only reads, and steering steps have none" do
      kinds =
        for type <- ~w(http health_check condition delay approval fan_out),
            into: %{},
            do:
              {type,
               Gate.kind(Gate.of(%{"type" => type, "settings" => %{"method" => "POST"}}, nil))}

      assert kinds == %{
               "http" => "outside",
               "health_check" => "read",
               "condition" => nil,
               "delay" => nil,
               "approval" => nil,
               "fan_out" => nil
             }

      assert Gate.kind(Gate.of(%{"type" => "http", "settings" => %{"method" => "GET"}}, nil)) ==
               "read"

      assert Gate.kind(Gate.of(%{"type" => "http"}, nil)) == "read"
      assert Gate.kind(Gate.of(%{"type" => "http", "effect" => "outside"}, nil)) == "outside"
    end

    test "a step may be stricter than its type, never looser" do
      assert Gate.of(%{"type" => "condition", "effect" => "permanent"}, nil).effect == :permanent
      post = %{"method" => "POST"}

      assert Gate.of(%{"type" => "http", "settings" => post, "effect" => "undoable"}, nil).effect ==
               :outside

      assert Gate.kind(Gate.of(%{"type" => "condition", "publishes" => true}, nil)) == "permanent"

      assert Gate.of(%{"type" => "condition", "risk_class" => "payments"}, nil).risk_class ==
               "payments"

      assert Gate.of(%{type: "http", effect: "permanent"}, nil).effect == :permanent
    end

    test "a step of a type that is not installed is only what it says itself" do
      assert Gate.kind(Gate.of(%{"type" => "gone"}, nil)) == nil
      assert Gate.kind(Gate.of(%{"type" => "gone", "effect" => "outside"}, nil)) == "outside"
    end
  end

  describe "risk classes" do
    test "the core's classes are a plugin kind, in the design's order" do
      assert RiskClass.known() == ~w(sign_in payments migrations production delete)
      assert Plugins.event(:risk_classes) == Events.risk_classes()
      assert %{label: "Payments"} = MishkaAutomation.RiskClass.Payments.info()
    end

    test "a tool that deletes is Delete with no plugin, and a plugin names its own tools' class" do
      Installer.register!(MishkaAutomation.Test.Hooks.Tools, Operation.event())

      assert Tools.of("automation_test:project:destroy").risk_class == "delete"
      assert Tools.of("automation_test:project:publish").risk_class == nil

      Installer.register!(MishkaAutomation.Test.Hooks.ToolRisks, Events.tool_risks())

      by_name = Map.new(Tools.all(), &{&1.name, &1.risk_class})

      assert by_name["automation_test:project:publish"] == "payments"
      assert by_name["automation_test:project:destroy"] == "delete"
      assert by_name["automation_test:project:update_1"] == nil
      assert by_name["automation_test:project:read"] == nil
      assert Tools.of("automation_test:project:publish").risk_class == "payments"
    end
  end

  describe "step runs" do
    setup :automation_site

    test "each step run keeps its kind of step and its risk class", ctx do
      draft = %{
        "meta" => %{"name" => "Kinds"},
        "triggers" => [%{"type" => "manual"}],
        "groups" => [%{"key" => "g", "name" => "g"}],
        "steps" => [
          %{
            "id" => "look",
            "group" => "g",
            "type" => "condition",
            "name" => "Look",
            "settings" => %{"rules" => [%{"path" => "input.x", "op" => "not_empty"}]},
            "risk_class" => "payments",
            "effect" => "undoable"
          }
        ]
      }

      workflow =
        published_workflow!(
          %{project_id: ctx.project.id, draft: draft},
          actor: ctx.admin,
          tenant: ctx.site.id
        )

      run =
        start_run!(%{workflow_id: workflow.id, input: %{"x" => 1}},
          actor: ctx.admin,
          tenant: ctx.site.id
        )

      drain()

      assert [%{risk_kind: "undo", risk_class: "payments"}] =
               StepRun
               |> Ash.Query.filter(run_id == ^run.id)
               |> Ash.read!(tenant: ctx.site.id, authorize?: false)
    end
  end
end
