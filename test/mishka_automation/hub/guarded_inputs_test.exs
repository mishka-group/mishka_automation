# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.GuardedInputsTest do
  @moduledoc """
  The stored resources an agent writes through the hub take their maps and their free text
  through `GuardedStruct.AshResource` (#203 point 3): what a person or an agent types is trimmed
  and its spaces squished before it is kept, and the choices a field takes reach `describe_tool`
  as an `enum` (`MishkaAutomation.Hub.Limits`).
  """
  use MishkaAutomation.Test.Case, async: true

  alias MishkaAutomation.{Alert, BlockRule, Connection, HubClient, HubMcp, SavedTemplate, Trigger}
  alias MishkaAutomation.Hub.Limits

  @resources [Trigger, Connection, SavedTemplate, Alert, BlockRule, HubMcp, HubClient]

  test "each resource an agent writes declares its maps and free text with guarded_struct" do
    for resource <- @resources do
      assert GuardedStruct.AshResource in Spark.extensions(resource), inspect(resource)
      assert [_field | _more] = GuardedStruct.AshResource.Info.fields(resource)
    end
  end

  test "an alert's source and level reach describe_tool as their choices" do
    schema = %{
      "properties" => %{
        "input" => %{
          "properties" => %{
            "name" => %{"type" => "string"},
            "source" => %{"type" => "string"},
            "level" => %{"type" => "string"}
          }
        }
      }
    }

    inputs = Limits.put(schema, Alert, :create)["properties"]["input"]["properties"]

    assert "decision" in inputs["source"]["enum"]
    assert Enum.sort(inputs["level"]["enum"]) == ["error", "warn"]
    assert inputs["name"]["maxLength"] == 60
  end

  test "a rule's reason is kept with its spaces squished" do
    site = create_site!()
    master = create_user_with_permissions!(["*"], [])

    rule =
      BlockRule
      |> Ash.Changeset.for_create(:create, %{pattern: "deploy.*", why: "  Too   risky  here "},
        actor: master,
        tenant: site.id
      )
      |> Ash.create!()

    assert rule.why == "Too risky here"
  end
end
