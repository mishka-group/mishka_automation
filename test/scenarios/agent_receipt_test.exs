# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Scenarios.AgentReceiptTest do
  @moduledoc """
  An agent step that checks its own work (#83), in a workflow the real engine runs against the
  stand-in provider: it sends an old address on, reads the receipt of that change with
  `receipts.read`, and hears that the row in the database says something else, though the tool had
  answered ok. A second change that landed is verified.

  Not async: the core's receipts switch, the step types and the stand-in's provider are the node's.
  """
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.{AgentTurn, Tools}
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Test.AI
  alias MishkaAutomation.Test.Receipts, as: Fixture

  @create "runtime:redirect:create"
  @areas [
    "admin:dashboard:automation:*",
    "admin:dashboard:runtime:redirect",
    "admin:dashboard:agent:receipts"
  ]

  setup do
    site = create_site!()
    admin = create_user_with_permissions!(@areas, site_id: site.id)
    Fixture.install!(site.id)
    Fixture.keep!()
    {:ok, _} = StandIns.set_tool_policy(admin, site.id, Tools.of(@create), :alone)
    stand_in = AI.stand_in!()
    AI.provider!(stand_in, actor: admin, tenant: site.id)
    %{site: site, admin: admin, stand_in: stand_in}
  end

  # The model's next turn: it reads the receipt whose id the last answer of a tool gave it.
  defp reads_the_receipt(%{"messages" => messages}) do
    [id] = Regex.run(~r/rcpt_[0-9a-z]+/, messages |> List.last() |> JSON.encode!())
    {:tool_call, "receipts-read", %{"input" => %{"id" => id}}}
  end

  # The turn after it: what the tool told it goes to the test, whole.
  defp hears(%{"messages" => messages}, test) do
    send(test, {:heard, messages |> List.last() |> told()})
    {:text, "I looked at the receipt."}
  end

  defp told(%{"content" => content}) when is_binary(content), do: JSON.decode!(content)
  defp told(%{"content" => [block | _rest]}), do: told(block)
  defp told(%{"text" => text}), do: JSON.decode!(text)

  defp run!(ctx) do
    test = self()

    AI.expect_call(
      ctx.stand_in,
      {:tool_call, "runtime-redirect-create",
       %{"input" => %{"from_path" => "/old", "to" => "/new", "active" => false}}}
    )

    AI.expect_call(ctx.stand_in, {:by, &reads_the_receipt/1})
    AI.expect_call(ctx.stand_in, {:by, &hears(&1, test)})

    settings = %{
      "prompt" => "Send /old on to /new, and check that it is there.",
      "tools" => [@create, "receipts.read"],
      "max_tokens" => 128
    }

    draft = %{
      "meta" => %{"name" => "Send it on"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "g", "name" => "g"}],
      "steps" => [
        %{
          "id" => "use",
          "group" => "g",
          "name" => "Send it on",
          "type" => "ai.agent",
          "settings" => settings
        }
      ]
    }

    project = create_project!(name: "Addresses", actor: ctx.admin, tenant: ctx.site.id)

    workflow =
      %{project_id: project.id, draft: draft} |> published_workflow!(opts(ctx)) |> at_level!(4)

    start_run!(%{workflow_id: workflow.id, input: %{}}, opts(ctx))
    drain()

    [_changed, read, _said] =
      AgentTurn |> Ash.Query.sort(turn: :asc) |> Ash.read!(opts(ctx))

    assert [%{"state" => "ran"}] = read.calls
    assert_received {:heard, receipt}
    receipt
  end

  test "it hears that the database did not keep what the tool said it did", ctx do
    Fixture.move_new_redirects!()

    assert %{"status" => "failed", "stopped_at" => "db_read_back", "stages" => stages} = run!(ctx)
    assert Enum.any?(stages, &match?(%{"name" => "db_read_back", "status" => "failed"}, &1))
  end

  test "it hears that a change that landed is verified", ctx do
    assert %{"status" => "verified", "stopped_at" => nil, "operation" => @create} = run!(ctx)
  end
end
