# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Coding.RunnerDoorTest do
  @moduledoc """
  What a machine calls (#71): the runner's door over HTTP, where a wrong, used and late code read the
  same and a key works on its own site only, and the hub tool an agent pairs with, whose code the
  call log never keeps.
  """

  # `serve_localhost!/1` caches the master site for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaAutomation.Dev.Generator, only: [generate: 1, coding_machine: 1]
  import MishkaAutomation.Test.Factory, only: [create_project!: 2]
  import MishkaAutomation.Test.Hub
  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.{Coding, CodingMachine, HubCall}
  alias MishkaAutomation.Coding.Machines.Code
  alias MishkaAutomation.Settings.Installed
  alias MishkaCmsCore.Install.Extensions

  @hello %{"version" => "0.1.0", "agents" => ["claude_code"], "boxes" => []}

  setup :serve_localhost!

  setup %{site: site} do
    :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = create_project!([name: "Shop"], actor: admin, tenant: site.id)
    %{admin: admin, project: project, from: stranger_address()}
  end

  defp machine!(ctx, opts),
    do:
      [project_ids: [ctx.project.id], actor: ctx.admin, tenant: ctx.site.id]
      |> Keyword.merge(opts)
      |> coding_machine()
      |> generate()

  defp call(ctx, path, body, key \\ nil) do
    conn =
      %{build_conn_for_host() | remote_ip: ctx.from}
      |> put_req_header("content-type", "application/json")

    conn = if key, do: put_req_header(conn, "authorization", "Bearer " <> key), else: conn
    post(conn, "/automation/runner/" <> path, JSON.encode!(body))
  end

  defp pair(ctx, code), do: call(ctx, "pair", Map.put(@hello, "code", code))

  test "a runner trades its code for a key, and polls with it", ctx do
    machine = machine!(ctx, kind: :runner)
    conn = pair(ctx, machine.__metadata__.code)

    assert %{"machine" => id, "key" => key, "public_key" => public, "hub" => hub} =
             json_response(conn, 200)

    assert id == machine.id
    assert get_resp_header(conn, "cache-control") == ["no-store"]
    assert String.starts_with?(key, Code.lead())
    assert byte_size(Base.decode64!(public)) == 32
    assert String.ends_with?(hub, "/mcp/dev")

    assert %{"machine" => %{"paused" => false, "at_once" => 1}, "work" => [], "orders" => []} =
             ctx |> call("poll", @hello, key) |> json_response(200)

    assert {:ok, %{version: "0.1.0", agents: ["claude_code"]} = paired} =
             CodingMachine.of(machine.id, ctx.admin)

    {:ok, paused} = CodingMachine.change(paired, :pause, %{}, ctx.admin)

    assert %{"machine" => %{"paused" => true}} =
             ctx |> call("poll", @hello, key) |> json_response(200)

    {:ok, _gone} = CodingMachine.change(paused, :unpair, %{why: "Sold"}, ctx.admin)
    assert ctx |> call("poll", @hello, key) |> json_response(401)
  end

  test "a wrong, a used and a late code read the same", ctx do
    machine = machine!(ctx, kind: :runner)
    code = machine.__metadata__.code
    assert json_response(pair(ctx, code), 200)
    refused = for tried <- [code, "ZZZ-ZZZ", "no"], do: json_response(pair(ctx, tried), 404)
    assert Enum.uniq(refused) == [%{"error" => "not_valid"}]
  end

  test "a body that is not the shape, one that is too big, no key and a plugin that is off",
       ctx do
    assert ctx |> call("pair", @hello) |> json_response(400)

    assert ctx
           |> call("pair", Map.merge(@hello, %{"code" => "7K2-94Q", "admin" => true}))
           |> json_response(400)

    assert ctx |> call("poll", @hello) |> json_response(401)
    assert ctx |> call("poll", @hello, "mrun_nothing") |> json_response(401)

    big = Map.put(@hello, "version", String.duplicate("a", 70_000))

    assert %{build_conn_for_host() | remote_ip: ctx.from}
           |> put_req_header("content-type", "application/json")
           |> put_req_header("content-length", "70100")
           |> post("/automation/runner/pair", JSON.encode!(big))
           |> json_response(413)

    {:ok, _off} = Installed.set(ctx.admin, ctx.site.id, Coding.plugin(), false)
    assert %{"error" => "off"} = ctx |> call("poll", @hello, "mrun_x") |> json_response(404)
  end

  test "wrong keys from one address are not tried at leisure", ctx do
    for _ <- 1..20, do: assert(ctx |> call("poll", @hello, "mrun_no") |> json_response(401))
    conn = call(ctx, "poll", @hello, "mrun_no")
    assert json_response(conn, 429)
    assert get_resp_header(conn, "retry-after") == ["60"]
  end

  test "an agent pairs its machine through the hub, and unpairing ends its next call", ctx do
    key = hub_key!(group: "dev", actor: ctx.admin, tenant: ctx.site.id, read_only: false)
    token = key.__metadata__.token
    machine = machine!(ctx, [])
    code = machine.__metadata__.code

    input = %{"name" => "machines.pair", "arguments" => %{"input" => %{"pairing_token" => code}}}
    args = %{"name" => "call_tool", "arguments" => %{"input" => input}}

    assert {200, answer} =
             build_conn_for_host() |> call_hub(token, "dev", "tools/call", args) |> hub_answer()

    refute answer["isError"], inspect(answer)
    assert inspect(answer) =~ to_string(machine.name)

    calls = Ash.read!(HubCall, tenant: ctx.site.id, authorize?: false)
    assert Enum.any?(calls, &(&1.tool == "machines.pair" and &1.outcome == :ok))
    refute inspect(calls, limit: :infinity, printable_limit: :infinity) =~ code

    {:ok, paired} = CodingMachine.of(machine.id, ctx.admin, [:state])
    assert paired.state == :connected
    {:ok, gone} = CodingMachine.change(paired, :unpair, %{why: "Sold"}, ctx.admin)

    assert {401, _refused} =
             build_conn_for_host() |> call_hub(token, "dev", "tools/list") |> hub_answer()

    {:ok, _back} = CodingMachine.change(gone, :undo_unpair, %{}, ctx.admin)

    assert {200, _tools} =
             build_conn_for_host() |> call_hub(token, "dev", "tools/list") |> hub_answer()
  end
end
