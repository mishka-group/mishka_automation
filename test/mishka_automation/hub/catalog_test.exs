# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.CatalogTest do
  @moduledoc """
  The hub SDK's one read (#171): an operation's tool and a plain map's tool come out in one shape,
  a malformed map is dropped, and a caller finds only the tools of its group that its user may
  use, on its own site, as the site's choices allow.
  """
  # The test's tools are plugins on global events.
  use MishkaAutomation.Test.Case, async: false

  import ExUnit.CaptureLog

  alias MishkaAutomation.Hub.{Caller, Catalog, Tool}
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Test.Hooks.{HubBrokenTools, HubOperations, HubStuckTools, HubTools}
  alias MishkaAutomation.Tools
  alias MishkaCmsCore.Agent.Operation
  alias MishkaCmsCore.Install.Extensions

  @area "admin:dashboard:automation:project"

  setup do
    :ok = plug_in(Operation.event(), HubOperations)
    :ok = plug_in("hub:tools", HubTools)
    site = create_site!()
    :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")
    %{site: site, staff: create_user_with_permissions!([@area], site_id: site.id)}
  end

  defp caller(user, site, opts \\ []) do
    {:ok, caller} =
      Caller.builder(%{
        user: user,
        site_id: site.id,
        group: Keyword.get(opts, :group, "dev"),
        read_only: Keyword.get(opts, :read_only, false)
      })

    caller
  end

  defp names(tools),
    do: tools |> Enum.map(& &1.name) |> Enum.filter(&String.starts_with?(&1, "hub_test"))

  test "an operation's tool and a plain map's tool come out in one shape" do
    tools = Map.new(Catalog.tools(), &{&1.name, &1})

    assert %Tool{resource: MishkaAutomation.Project, action: :read, risk: :read, group: "content"} =
             tools["hub_test:project:read"]

    assert tools["hub_test:project:read"].needs == [@area, "admin:api:automation:project"]

    assert %Tool{
             action: :read,
             risk: :read,
             open_to: :site_user,
             group: "account",
             app: :mishka_automation
           } =
             tools["hub_test.my_projects"]
  end

  test "a map that names no action is dropped with one warning" do
    :ok = plug_in("hub:tools", HubBrokenTools)

    log =
      capture_log(fn -> refute Enum.any?(Catalog.tools(), &(&1.name == "hub_test.broken")) end)

    assert length(String.split(log, "hub_test.broken")) == 2
  end

  test "a tool whose input schema never builds is dropped with one warning, and the rest keep theirs" do
    short_schema_timeout()
    :ok = plug_in("hub:tools", HubStuckTools)
    ref = watch_telemetry([Catalog.dropped_event()])

    log =
      capture_log(fn ->
        names = Enum.map(Catalog.tools(), & &1.name)
        refute "hub_test.stuck_notes" in names
        assert "hub_test:project:read" in names
      end)

    assert_received {_event, ^ref, %{count: 1}, %{tool: "hub_test.stuck_notes", reason: :schema}}

    assert length(String.split(log, "hub_test.stuck_notes")) == 2

    assert [%{name: "hub_test.stuck_notes", reason: :schema, source: source}] =
             Enum.filter(Catalog.dropped(), &String.starts_with?(&1.name, "hub_test"))

    assert source == "Mishka Automation Hub Stuck"

    read = Enum.find(Catalog.tools(), &(&1.name == "hub_test:project:read"))

    assert {:ok, %{"properties" => %{"filter" => held}}} =
             Catalog.ash_schema(Tool.schema_key(read))

    assert %{"properties" => %{"filter" => ^held}} = Tool.schema(read)
  end

  defp short_schema_timeout do
    before = Application.get_env(:mishka_automation, :hub_schema_timeout)
    Application.put_env(:mishka_automation, :hub_schema_timeout, 100)

    on_exit(fn ->
      if before,
        do: Application.put_env(:mishka_automation, :hub_schema_timeout, before),
        else: Application.delete_env(:mishka_automation, :hub_schema_timeout)
    end)
  end

  test "Automation's groups are on the hub:groups event" do
    assert ~w(all read content dev account) -- Enum.map(Catalog.groups(), & &1.key) == []
    assert Catalog.at(nil, "account").open_to == :site_user
  end

  test "a staff member with the permission finds the group's tools, a tool that names its group in it and a removal that asks first",
       ctx do
    found = ctx.staff |> caller(ctx.site) |> Catalog.for("dev") |> names()

    assert found == [
             "hub_test:project:create",
             "hub_test:project:destroy",
             "hub_test:project:update"
           ]

    assert ctx.staff |> caller(ctx.site) |> Catalog.for("content") |> names() == [
             "hub_test:project:read"
           ]
  end

  test "a user without the permission does not get the tool", ctx do
    other =
      create_user_with_permissions!(["admin:dashboard:automation:run"], site_id: ctx.site.id)

    assert other |> caller(ctx.site) |> Catalog.for("dev") |> names() == []
  end

  test "a read-only caller gets only reads", ctx do
    found = ctx.staff |> caller(ctx.site, read_only: true) |> Catalog.for("all") |> names()

    assert found == ["hub_test.my_projects", "hub_test:project:read"]
  end

  test "a site user gets only the tools open to site users, and no staff group", ctx do
    buyer = create_user_with_permissions!([], site_id: ctx.site.id)

    assert buyer |> caller(ctx.site, group: "account") |> Catalog.for("account") |> names() ==
             ["hub_test.my_projects"]

    assert buyer |> caller(ctx.site) |> Catalog.for("dev") == []
    assert buyer |> caller(ctx.site) |> Catalog.for("all") == []
  end

  test "a tool of an extension that is off on the site is gone", ctx do
    {:ok, _} = MishkaCmsCore.Settings.put("mishka_automation.active", false, site_id: ctx.site.id)

    assert ctx.staff |> caller(ctx.site) |> Catalog.for("dev") |> names() == []
  end

  test "a tool of an extension not installed on the site is gone" do
    elsewhere = create_site!()
    staff = create_user_with_permissions!([@area], site_id: elsewhere.id)

    assert staff |> caller(elsewhere) |> Catalog.for("dev") |> names() == []
  end

  test "a tool the site set to Never or turned off is gone", ctx do
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)

    {:ok, _} =
      StandIns.set_tool_policy(admin, ctx.site.id, Tools.of("hub_test:project:create"), :never)

    {:ok, _} = StandIns.set_tool(admin, ctx.site.id, Tools.of("hub_test:project:update"), false)

    {:ok, _} =
      StandIns.set_tool_policy(admin, ctx.site.id, Tools.of("hub_test:project:destroy"), :never)

    assert ctx.staff |> caller(ctx.site) |> Catalog.for("dev") |> names() == []
  end

  test "find scores by the words of the name and the summary; describe names one tool", ctx do
    staff = caller(ctx.staff, ctx.site)

    assert [%{name: "hub_test:project:update"} | _rest] =
             Catalog.find(staff, "dev", "update projects")

    assert Catalog.find(staff, "dev", "zzzz qqqq wwww") == []

    assert {:ok, %Tool{name: "hub_test:project:read"}} =
             Catalog.describe(staff, "content", "hub_test:project:read")

    assert {:ok, %Tool{risk: :permanent, default: :ask}} =
             Catalog.describe(staff, "dev", "hub_test:project:destroy")

    assert {:error, :not_found} = Catalog.describe(staff, "content", "hub_test:project:create")
    assert {:error, :not_found} = Catalog.describe(staff, "dev", "hub_test:project:read")
  end

  test "reads only the site's outside servers, once, and says what it answered", ctx do
    ref = watch_telemetry([Catalog.event()])
    staff = caller(ctx.staff, ctx.site)

    # The site's hub rules are read into memory once (`Rules.Kept`), on the first call after
    # another test changed them; the call measured here is the next one.
    Catalog.for(staff, "dev")
    {found, queried} = queries(fn -> Catalog.for(staff, "dev") end)

    assert queried == ["mishka_automation_hub_servers"]
    count = length(found)
    site_id = ctx.site.id

    assert_received {[:mishka_cms, :automation_hub, :catalog], ^ref, %{count: ^count},
                     %{op: :for, group: "dev", site_id: ^site_id}}
  end
end
