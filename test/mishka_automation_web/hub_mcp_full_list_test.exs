# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.HubMcpFullListTest do
  @moduledoc """
  A made MCP of a few picked tools lists them at once (`:full`, ADR 0022): `tools/list` answers
  the door's tools and the picks its person may use, by their wire names, whichever way the
  client asks (the revision of the MCP header, the 2026-07-28 revision, a bare `curl` with no
  revision at all), and only those of the three a person who holds one of their permissions may
  use. A tool that is not open there is refused with the way to the tools that are: the list
  itself in full mode, `find_tools` in search mode (#188, the Chrome check of 2026-12-13).
  """
  # serve_localhost!/1 caches the master site for the whole node, and the tools are global plugins.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin
  import MishkaAutomation.Test.Hub

  alias MishkaAutomation.Hub.Page.{Facts, McpPage}
  alias MishkaAutomation.Test.Hooks.{HubOperations, HubTools}
  alias MishkaCmsCore.Agent.Operation
  alias MishkaCmsCore.Install.Extensions

  @keys "admin:dashboard:automation:hub:keys"
  @manage "admin:dashboard:automation:hub:manage"
  @area "admin:dashboard:automation:project"
  @workflow "admin:dashboard:automation:workflow"
  @picked ["workflows.read", "hub_test:project:read", "hub_test:project:create"]
  @door ~w(call_tool decision_add_line decision_status decision_take_back describe_tool lua_docs lua_eval)

  setup :serve_localhost!

  setup %{site: site} do
    :ok = plug_in(Operation.event(), HubOperations)
    :ok = plug_in("hub:tools", HubTools)
    :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")
    admin = create_user_with_permissions!([@manage, @keys, @area, @workflow], site_id: site.id)

    hub_mcp!(key: "trio", tools: @picked, reads_only: false, actor: admin, tenant: site.id)

    staff = hub_key!(group: "trio", read_only: false, actor: admin, tenant: site.id)
    person = create_user_with_permissions!([@workflow], site_id: site.id)
    theirs = hub_key!(group: "trio", user_id: person.id, actor: admin, tenant: site.id)

    %{admin: admin, staff: staff.__metadata__.token, theirs: theirs.__metadata__.token}
  end

  defp names({200, %{"tools" => tools}}), do: tools |> Enum.map(& &1["name"]) |> Enum.sort()

  defp list(token, path \\ "trio"),
    do: build_conn_for_host() |> call_hub(token, path, "tools/list") |> hub_answer()

  defp picks(names), do: names -- (@door ++ ["find_tools"])

  defp bare_curl(token) do
    build_conn_for_host()
    |> put_req_header("content-type", "application/json")
    |> put_req_header("accept", "application/json, text/event-stream")
    |> put_req_header("authorization", "Bearer " <> token)
    |> Phoenix.ConnTest.dispatch(
      Application.fetch_env!(:mishka_cms_core, :endpoint),
      :post,
      "/mcp/trio",
      ~s({"jsonrpc":"2.0","id":1,"method":"tools/list"})
    )
    |> hub_answer()
  end

  defp revision_2026(token) do
    meta = %{
      "io.modelcontextprotocol/protocolVersion" => "2026-07-28",
      "io.modelcontextprotocol/clientCapabilities" => %{}
    }

    body =
      Jason.encode!(%{
        "jsonrpc" => "2.0",
        "id" => 1,
        "method" => "tools/list",
        "params" => %{"_meta" => meta}
      })

    build_conn_for_host()
    |> put_req_header("content-type", "application/json")
    |> put_req_header("accept", "application/json, text/event-stream")
    |> put_req_header("mcp-protocol-version", "2026-07-28")
    |> put_req_header("mcp-method", "tools/list")
    |> put_req_header("authorization", "Bearer " <> token)
    |> Phoenix.ConnTest.dispatch(
      Application.fetch_env!(:mishka_cms_core, :endpoint),
      :post,
      "/mcp/trio",
      body
    )
    |> hub_answer()
  end

  defp refusal(token, path, name, arguments \\ %{}) do
    {200, %{"content" => [%{"text" => text} | _rest]}} =
      build_conn_for_host()
      |> call_hub(token, path, "tools/call", %{"name" => name, "arguments" => arguments})
      |> hub_answer()

    Jason.decode!(text)
  end

  # The full-list budget for one test: the CMS's derived tools put `dev` over the window, so a
  # test of a list in its budget sets one it fits in.
  defp budget(tokens) do
    before = Application.get_env(:mishka_automation, :hub_full_budget)
    Application.put_env(:mishka_automation, :hub_full_budget, tokens)

    on_exit(fn ->
      if before,
        do: Application.put_env(:mishka_automation, :hub_full_budget, before),
        else: Application.delete_env(:mishka_automation, :hub_full_budget)
    end)
  end

  describe "tools/list on a made MCP of three tools" do
    test "a staff key that may use all three gets all three by their wire names", ctx do
      names = names(list(ctx.staff))

      assert picks(names) ==
               ~w(hub_test__project__create hub_test__project__read workflows-read)

      assert Enum.all?(@door, &(&1 in names))
    end

    test "a person who holds only the workflows' permission gets only workflows.read of them",
         ctx do
      assert ctx.theirs |> list() |> names() |> picks() == ["workflows-read"]
    end

    test "every way a client asks gets the same list", ctx do
      assert ctx.theirs |> bare_curl() |> names() |> picks() == ["workflows-read"]
      assert ctx.theirs |> revision_2026() |> names() |> picks() == ["workflows-read"]
    end
  end

  describe "a list in its budget" do
    test "its page and the hub page say it is listed in full", ctx do
      budget(1_000_000)
      assert {:ok, %{group: %{mode: :full}}} = McpPage.read(ctx.admin, "trio")
      assert %{mode: :full} = Enum.find(Facts.groups(), &(&1.key == "dev"))
    end
  end

  describe "a list over its budget" do
    setup do
      budget(1)
    end

    test "tools/list names only the door, find_tools says why and finds them, and a call still runs",
         ctx do
      assert ctx.staff |> list() |> names() |> picks() == []

      assert {200, %{"content" => [%{"text" => text} | _rest]}} =
               build_conn_for_host()
               |> call_hub(ctx.staff, "trio", "tools/call", %{
                 "name" => "find_tools",
                 "arguments" => %{"input" => %{"text" => "project"}}
               })
               |> hub_answer()

      # An agent reads the answer as data: no bidi isolate around the count, nor anywhere else.
      assert %{"status" => "ok", "message" => message, "tools" => found} = JSON.decode!(text)
      assert message =~ "3 tools"
      refute text =~ ~r/[\x{2066}-\x{2069}]/u
      assert message =~ "find_tools"
      assert "hub_test:project:read" in Enum.map(found, & &1["name"])

      assert %{"status" => "ok"} =
               refusal(ctx.staff, "trio", "call_tool", %{
                 "input" => %{"name" => "hub_test:project:read"}
               })
    end

    test "its page and the hub page say it is searched, as tools/list hands it", ctx do
      assert {:ok, %{group: %{mode: :search}}} = McpPage.read(ctx.admin, "trio")
      assert {:ok, %{group: %{mode: :search}}} = McpPage.read(ctx.admin, "dev")

      assert %{mode: :search} = Enum.find(Facts.groups(), &(&1.key == "dev"))
    end
  end

  describe "a tool not open here" do
    test "in full mode the refusal points to the list and describe_tool, and to find_tools for a list over its budget",
         ctx do
      assert %{"errors" => [%{"code" => "not_found", "message" => message}]} =
               refusal(ctx.theirs, "trio", "hub_test__project__read")

      assert message =~ "tools/list"
      assert message =~ "describe_tool"
      assert message =~ "find_tools"
      assert message =~ "only the fixed tools"
    end

    test "its call is kept under the tool's own name, as an answered one is; a made-up name as it came",
         ctx do
      refusal(ctx.theirs, "trio", "hub_test__project__create")
      refusal(ctx.theirs, "trio", "hub_test__nothing__here")

      kept =
        MishkaAutomation.HubCall
        |> Ash.read!(authorize?: false, tenant: ctx.site.id)
        |> Enum.map(&{&1.tool, &1.outcome})

      assert {"hub_test:project:create", :refused} in kept
      assert {"hub_test__nothing__here", :refused} in kept
    end

    test "in search mode the refusal points to find_tools", ctx do
      all = hub_key!(group: "all", actor: ctx.admin, tenant: ctx.site.id)

      assert %{"errors" => [%{"code" => "not_found", "message" => message}]} =
               refusal(all.__metadata__.token, "all", "call_tool", %{
                 "input" => %{"name" => "nope"}
               })

      assert message =~ "find_tools"
    end
  end
end
