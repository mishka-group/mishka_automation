# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.SecretShapesTest do
  @moduledoc """
  A key pasted into a call's arguments, under a harmless name, never reaches the call log: the
  hub's key lead is one of the core's secret shapes (`"agent:secret_shapes"`,
  `MishkaAutomation.Hooks.HubSecretShapes`), for a signed-in call (`MishkaAutomation.HubCall`)
  and an open MCP's refused one (`MishkaAutomation.Hub.OpenLog`).
  """
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Hub.{Call, Caller, OpenLog}
  alias MishkaAutomation.{HubCall, HubClient}
  alias MishkaAutomation.Test.Hooks.{HubOperations, HubTools}
  alias MishkaCmsCore.Agent.{Operation, SecretShapes}
  alias MishkaCmsCore.Install.Extensions

  setup do
    :ok = plug_in(Operation.event(), HubOperations)
    :ok = plug_in("hub:tools", HubTools)
    site = create_site!()
    :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")

    staff =
      create_user_with_permissions!(
        [
          "admin:dashboard:automation:project",
          "admin:dashboard:automation:hub:keys",
          "admin:dashboard:automation:decision"
        ],
        site_id: site.id
      )

    client =
      HubClient
      |> Ash.Changeset.for_create(:issue, %{name: "agent", group: "dev"},
        actor: staff,
        tenant: site.id
      )
      |> Ash.create!()

    {:ok, caller} =
      Caller.builder(%{
        user: staff,
        site_id: site.id,
        client_id: client.id,
        group: "dev",
        read_only: false,
        calls_a_minute: 60
      })

    %{site: site, caller: caller}
  end

  test "the hub's key lead is one of the core's secret shapes" do
    assert "mhub_" in SecretShapes.leads()
    assert SecretShapes.secret_shaped?("mhub_" <> String.duplicate("x9", 20))
    refute SecretShapes.secret_shaped?("hub_client:read")
  end

  test "a key under a harmless name is not in a signed-in call's row", ctx do
    sample = "mhub_" <> String.duplicate("x9", 20)
    args = %{"input" => %{"name" => "Kept_one", "description" => sample}}
    assert {:ok, _made} = Call.run(ctx.caller, "hub_test:project:create", args)

    assert [%HubCall{tool: "hub_test:project:create"} = row] =
             Ash.read!(HubCall, authorize?: false, tenant: ctx.site.id)

    assert row.args == %{"name" => "Kept_one"}
    refute inspect(row, limit: :infinity, printable_limit: :infinity) =~ sample
  end

  test "a key under a harmless name is not in an open MCP's refused row", ctx do
    sample = "mhub_" <> String.duplicate("x9", 20)
    mcp = %{site_id: ctx.site.id, group: "board", mcp_id: Ecto.UUID.generate()}

    OpenLog.note(mcp, :refused, %{
      tool: "board.hide",
      reason: "not_found",
      args: %{"title" => sample, "page" => 2}
    })

    assert [%HubCall{args: args}] = Ash.read!(HubCall, authorize?: false, tenant: ctx.site.id)
    assert args == %{"page" => 2}
  end
end
