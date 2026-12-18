# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.HubOpenForgedTest do
  @moduledoc """
  The wall behind an MCP open to anyone (#188 stage 7, ADR 0024), proven from every side a person
  or a bug could come at it: a forged New MCP form, a forged Ash action, a row written straight
  into the database past every validation, a closed site, and a tool whose declaration or policy
  changed after it was picked. In each, a stranger with no key never reaches a tool that needs a
  sign-in, and no Ash action of such a tool runs.
  """
  use MishkaAutomation.Test.HubPageCase

  @moduletag :capture_log

  use MishkaAutomation.Test.HubOpenCase

  import MishkaAutomation.Test.Hub

  require Ash.Query

  alias MishkaAutomation.Hub.{Catalog, Open}
  alias MishkaAutomation.{HubMcp, HubMcpPerson}
  alias MishkaAutomation.Test.Hooks.{HubBoardTools, HubBoardToolsNeeds, HubBoardToolsStaffed}
  alias MishkaAutomation.Test.HubBoard.{Notice, Shut}

  @open ["board.notices", "board.notice"]
  @needs_sign_in ["board.all_notices", "board.hide", "board.my_notices", "outside.fetch"]
  @ash_events [
    [:ash, :hub_board, :read, :start],
    [:ash, :hub_board, :update, :start]
  ]

  setup do
    :ok = plug_in("hub:tools", HubBoardTools)
    on_exit(fn -> Catalog.forget() end)
    %{ip: address()}
  end

  defp address,
    do:
      {198, 51, rem(System.unique_integer([:positive]), 250),
       rem(System.unique_integer([:positive]), 250)}

  defp door(ctx, key, method, params \\ %{}) do
    %{build_conn_for_host("localhost") | remote_ip: ctx.ip}
    |> call_hub(nil, key, method, params)
  end

  defp listed(ctx, key) do
    {200, %{"tools" => tools}} = ctx |> door(key, "tools/list") |> hub_answer()
    tools |> Enum.map(& &1["name"]) |> Enum.sort()
  end

  # Each call from its own address: a refused call counts two against its address.
  defp called(ctx, key, name, arguments \\ %{}) do
    {200, %{"content" => [%{"text" => text}]}} =
      %{ctx | ip: address()}
      |> door(key, "tools/call", %{"name" => name, "arguments" => arguments})
      |> hub_answer()

    JSON.decode!(text)
  end

  defp wire(name), do: String.replace(name, ".", "-")

  defp notice!(site_id, attrs \\ %{}) do
    n = System.unique_integer([:positive])

    Notice
    |> Ash.Changeset.for_create(
      :seed,
      Map.merge(
        %{site_id: site_id, title: "Notice #{n}", slug: "n-#{n}", body: "Read", secret: "s#{n}"},
        attrs
      ),
      tenant: site_id
    )
    |> Ash.create!(authorize?: false)
  end

  defp open_rows(site_id),
    do:
      HubMcp
      |> Ash.Query.filter(access == :open)
      |> Ash.read!(authorize?: false, tenant: site_id)

  describe "a forged New MCP form" do
    defp new_open(conn) do
      {:ok, view, _html} = open_hub(conn)
      view |> element("[data-testid=hub-mcp-new]") |> render_click()
      render_async(view)

      view
      |> form("[id^=hub-mcp-form] form")
      |> render_change(%{"form" => %{"access" => "open"}})

      view
    end

    defp submit(view, params) do
      view
      |> form("[id^=hub-mcp-form] form")
      |> render_submit(%{
        "form" =>
          Map.merge(
            %{"name" => "Board", "key" => "forged", "access" => "open", "why" => "Public"},
            params
          )
      })
    end

    test "with a hand-written tool that needs a sign-in makes no row", ctx do
      for conn <- [ctx.site_admin_conn, ctx.master_conn],
          name <- @needs_sign_in do
        conn |> new_open() |> submit(%{"tools" => [name]})
        assert open_rows(ctx.site.id) == [], "#{name} was saved into an open MCP"
      end
    end

    test "with writes or people never saves an open MCP that writes or lists anyone", ctx do
      for conn <- [ctx.site_admin_conn, ctx.master_conn] do
        conn |> new_open() |> submit(%{"tools" => @open, "reads_only" => "false"})
        conn |> new_open() |> submit(%{"tools" => @open, "people" => [ctx.site_admin.id]})
      end

      assert Enum.all?(open_rows(ctx.site.id), & &1.reads_only)
      assert Ash.read!(HubMcpPerson, authorize?: false, tenant: ctx.site.id) == []
    end
  end

  describe "a forged action" do
    defp add(actor, site_id, attrs) do
      {action, tenant, attrs} =
        case actor.site_id do
          nil -> {:master_add, nil, Map.put(attrs, :site_id, site_id)}
          _site -> {:add, site_id, attrs}
        end

      HubMcp
      |> Ash.Changeset.for_create(
        action,
        Map.merge(
          %{
            key: "f#{System.unique_integer([:positive])}",
            name: "Forged",
            access: :open,
            why: "Public",
            tools: @open
          },
          attrs
        ),
        actor: actor,
        tenant: tenant
      )
      |> Ash.create()
    end

    test "a tool that needs a sign-in, writes or people are refused, as a site admin and a master",
         ctx do
      for actor <- [ctx.site_admin, ctx.master],
          attrs <-
            Enum.map(@needs_sign_in, &%{tools: [&1]}) ++
              [%{reads_only: false}, %{people: [ctx.site_admin.id]}] do
        assert {:error, _refused} = add(actor, ctx.site.id, attrs),
               "#{inspect(attrs)} saved for #{actor.email}"
      end

      assert open_rows(ctx.site.id) == []
    end

    test "an Edit that sneaks in a tool that needs a sign-in is refused", ctx do
      assert {:ok, mcp} = add(ctx.site_admin, ctx.site.id, %{})

      for {action, actor, tenant} <- [
            {:edit, ctx.site_admin, ctx.site.id},
            {:master_edit, ctx.master, nil}
          ],
          name <- @needs_sign_in do
        assert {:error, _refused} =
                 mcp
                 |> Ash.Changeset.for_update(action, %{tools: [name | @open]},
                   actor: actor,
                   tenant: tenant
                 )
                 |> Ash.update()
      end

      assert [%HubMcp{tools: tools}] = open_rows(ctx.site.id)
      assert Enum.sort(tools) == Enum.sort(@open)
    end

    test "a site admin naming another site is refused", ctx do
      other = create_site!()

      assert {:error, _not_theirs} =
               HubMcp
               |> Ash.Changeset.for_create(
                 :add,
                 %{key: "theirs", name: "Theirs", access: :open, why: "Public", tools: @open},
                 actor: ctx.site_admin,
                 tenant: other.id
               )
               |> Ash.create()

      assert {:error, _master_only} =
               HubMcp
               |> Ash.Changeset.for_create(
                 :master_add,
                 %{
                   site_id: other.id,
                   key: "theirs",
                   name: "Theirs",
                   access: :open,
                   why: "Public",
                   tools: @open
                 },
                 actor: ctx.site_admin
               )
               |> Ash.create()

      assert open_rows(other.id) == []
    end
  end

  describe "a forged row" do
    setup ctx do
      mcp =
        forge_open!(ctx.site.id,
          key: "leak",
          reads_only: false,
          tools: @needs_sign_in ++ ["board.notices"],
          actor: ctx.master
        )

      %{forged: mcp}
    end

    test "lists only the one tool truly open to anyone", ctx do
      assert listed(ctx, "leak") ==
               Enum.sort(~w(board-notices call_tool describe_tool find_tools))

      refute_exposed(anyone(ctx.site.id, "leak"), @needs_sign_in)
    end

    test "never runs a tool that needs a sign-in, whichever way it is named", ctx do
      notice!(ctx.site.id)
      ref = :telemetry_test.attach_event_handlers(self(), @ash_events)

      for name <- @needs_sign_in,
          arguments <- [
            {name, %{}},
            {wire(name), %{}},
            {"call_tool", %{"name" => name, "arguments" => %{}}},
            {"call_tool", %{"name" => wire(name), "arguments" => %{}}}
          ] do
        {tool, args} = arguments
        assert called(ctx, "leak", tool, args)["class"] == "not_found"
      end

      refute_received {[:ash, :hub_board, _kind, :start], ^ref, _measurements, _meta}

      assert %{"status" => "ok"} = called(ctx, "leak", "board-notices")
      assert_received {[:ash, :hub_board, :read, :start], ^ref, _measurements, _meta}
    end

    test "its stranger reads only, whatever the row says", ctx do
      nobody = anyone(ctx.site.id, "leak")
      assert nobody.read_only
      assert Catalog.group(ctx.site.id, "leak").reads_only
    end

    test "the open read refuses a tool that is not open to anyone, called straight", ctx do
      nobody = anyone(ctx.site.id, "leak")

      for name <- ["board.all_notices", "board.my_notices", "board.hide"] do
        tool = Enum.find(Catalog.tools(), &(&1.name == name))
        assert {:failed, {:failed, _sentence}, %{}} = Open.run(nobody, tool, %{})
      end
    end

    test "on a closed site answers 404", ctx do
      close_site!(ctx.site.id, ctx.master)
      assert {404, _missing} = ctx |> door("leak", "tools/list") |> hub_answer()
    end
  end

  describe "a tool whose rules changed after it was picked" do
    setup ctx do
      mcp =
        hub_mcp!(
          key: "board",
          access: :open,
          tools: @open,
          why: "The board is public",
          actor: ctx.site_admin,
          tenant: ctx.site.id
        )

      notice!(ctx.site.id)
      %{mcp: mcp}
    end

    for {later, how} <- [
          {HubBoardToolsStaffed, "says it is for staff"},
          {HubBoardToolsNeeds, "makes it need a permission"}
        ] do
      @later later
      test "is no longer listed or called once its extension #{how}", ctx do
        assert "board-notices" in listed(ctx, "board")

        :ok = plug_in("hub:tools", @later)
        :ok = Catalog.forget()

        refute "board-notices" in listed(ctx, "board")
        assert called(ctx, "board", "board-notices")["class"] == "not_found"

        assert "board.notices" in Ash.get!(HubMcp, ctx.mcp.id,
                 authorize?: false,
                 tenant: ctx.site.id
               ).tools

        {:ok, view, _html} = open_hub(ctx.master_conn, :mcp, "board")

        assert has_element?(
                 view,
                 "[data-testid=hub-mcp-tool][data-tool='board.notices'][data-open=false]",
                 "No longer open to anyone"
               )

        assert has_element?(
                 view,
                 "[data-testid=hub-mcp-tool][data-tool='board.notice'][data-open=true]"
               )

        {:ok, view, _html} = open_hub(ctx.site_admin_conn, :mcp, "board")

        assert has_element?(
                 view,
                 "[data-testid=hub-mcp-tool][data-tool='board.notices'][data-open=false]",
                 "No longer open to anyone"
               )
      end
    end

    test "answers nothing once the resource's policy refuses nobody", ctx do
      assert [_one] = called(ctx, "board", "board-notices")["result"]["records"]

      Shut.shut!()

      assert %{"status" => "ok", "result" => %{"records" => []}} =
               called(ctx, "board", "board-notices")
    end
  end
end
