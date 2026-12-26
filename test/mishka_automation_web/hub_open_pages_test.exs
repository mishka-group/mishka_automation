# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.HubOpenPagesTest do
  @moduledoc """
  The hub pages of an MCP open to anyone (#188 stage 7, ADR 0032): New MCP's fourth card is on for
  a site admin and a master, and off with its sentence only on a site a master closed; the picker lists only tools open to
  anyone and the MCP saves only with a why; its row says Open; its page has no People and no Keys
  tab and no New key, and its Connect lines carry no key and parse.
  """
  use MishkaAutomation.Test.HubPageCase

  @moduletag :capture_log

  setup do
    :ok = plug_in("hub:tools", MishkaAutomation.Test.Hooks.HubBoardTools)
  end

  import MishkaAutomation.Test.HubOpenCase, only: [open_site!: 2, close_site!: 2]

  alias MishkaAutomation.HubMcp
  alias MishkaAutomation.Test.Hub

  defp open_new(view) do
    view |> element("[data-testid=hub-mcp-new]") |> render_click()
    render_async(view)
    view
  end

  defp choose_open(view) do
    view
    |> form("[id^=hub-mcp-form] form")
    |> render_change(%{"form" => %{"access" => "open"}})

    view
  end

  defp open_mcp!(ctx) do
    Hub.hub_mcp!(
      key: "board",
      name: "Board",
      access: :open,
      tools: ["board.notices"],
      why: "Public notices",
      actor: ctx.site_admin,
      tenant: ctx.site.id
    )
  end

  test "the Open card is on for a site admin and a master on a site no master touched", ctx do
    for conn <- [ctx.site_admin_conn, ctx.master_conn] do
      {:ok, view, _html} = open_hub(conn)
      open_new(view)

      assert has_element?(view, "input[value=open]")
      refute has_element?(view, "input[value=open][disabled]")
    end
  end

  test "on a closed site the Open card is off with its sentence", ctx do
    close_site!(ctx.site.id, ctx.master)
    {:ok, view, _html} = open_hub(ctx.site_admin_conn)
    open_new(view)

    assert has_element?(view, "input[value=open][disabled]")
    assert render(view) =~ "A master closed this site to MCPs without sign-in."
  end

  test "the picker lists only open tools, and it saves only with a why", ctx do
    {:ok, view, _html} = open_hub(ctx.site_admin_conn)
    view |> open_new() |> choose_open()

    assert has_element?(view, "[data-testid=tools-pick-open-only]")
    assert has_element?(view, "[data-testid=tools-pick-row][data-tool='board.notices']")
    refute has_element?(view, "[data-testid=tools-pick-row][data-tool='board.all_notices']")
    refute has_element?(view, "[data-testid=tools-pick-row][data-tool='workflows.read']")

    view |> element("[data-testid=tools-pick-row][data-tool='board.notices']") |> render_click()

    params = %{"name" => "Board", "key" => "board", "access" => "open", "reads_only" => "true"}
    view |> form("[id^=hub-mcp-form] form") |> render_submit(%{"form" => params})
    assert Ash.read!(HubMcp, tenant: ctx.site.id, authorize?: false) == []

    view
    |> form("[id^=hub-mcp-form] form")
    |> render_submit(%{"form" => Map.put(params, "why", "Public notices")})

    {to, _flash} = assert_redirect(view)
    assert to =~ "/automation/hub/mcps/board"
    assert [%HubMcp{access: :open}] = Ash.read!(HubMcp, tenant: ctx.site.id, authorize?: false)
  end

  test "the picker holds what the site holds, and Anyone takes off a pick that needs a sign-in",
       ctx do
    {:ok, _} =
      MishkaAutomation.Settings.StandIns.set_tool_policy(
        ctx.master,
        ctx.site.id,
        MishkaAutomation.Tools.of("board.notice"),
        :ask
      )

    {:ok, view, _html} = open_hub(ctx.site_admin_conn)
    open_new(view)

    view
    |> element("[data-testid=tools-pick-search]")
    |> render_change(%{"tools_q" => "every notice"})

    view
    |> element("[data-testid=tools-pick-row][data-tool='board.all_notices']")
    |> render_click()

    view
    |> element("[data-testid=tools-pick-search]")
    |> render_change(%{"tools_q" => ""})

    choose_open(view)

    assert has_element?(view, "[data-testid=tools-pick-taken-off]", "1 tool was taken off")
    refute has_element?(view, "[data-testid=tools-pick-drop]", "board.all_notices")
    assert has_element?(view, "[data-testid=tools-pick-row][data-tool='board.notices']")
    refute has_element?(view, "[data-testid=tools-pick-row][data-tool='board.notice']")

    assert has_element?(
             view,
             "[data-testid=tools-pick-open-held][data-tool='board.notice'][data-cap=ask]",
             "asks a person first"
           )
  end

  test "its page counts the calls of anyone, never of its keys: it has none", ctx do
    open_mcp!(ctx)
    calls = "[data-testid=hub-mcp-number-calls]"

    {:ok, page, _html} = open_hub(ctx.site_admin_conn, :mcp, "board")
    assert has_element?(page, calls, "by anyone, no key needed")
    refute has_element?(page, calls, "across its keys")
  end

  test "its row says Open to anyone", ctx do
    open_mcp!(ctx)
    {:ok, view, _html} = open_hub(ctx.site_admin_conn)
    assert has_element?(view, "[data-testid=hub-mcp-row][data-key=board]", "Open to anyone")
  end

  test "a site the master closes shows its open MCP closed on its page and its row, live", ctx do
    open_mcp!(ctx)
    {:ok, page, _html} = open_hub(ctx.site_admin_conn, :mcp, "board")
    {:ok, hub, _html} = open_hub(ctx.site_admin_conn)

    assert has_element?(page, "[data-testid=hub-mcp-state][data-state=on]")
    assert has_element?(page, "[data-testid=hub-mcp-head-pause]")
    assert has_element?(hub, "[data-testid=hub-mcp-row][data-key=board][data-state=on]")

    close_site!(ctx.site.id, ctx.master)
    render_async(hub)

    assert has_element?(
             page,
             "[data-testid=hub-mcp-state][data-state=closed]",
             "Closed by a master"
           )

    assert has_element?(page, "[data-testid=hub-mcp-banner][data-tone=closed]")
    assert render(page) =~ "once a master opens the site again"
    refute has_element?(page, "[data-testid=hub-mcp-head-pause]")
    refute has_element?(page, "[data-testid=hub-mcp-access-chip]", "Open to anyone")

    assert has_element?(hub, "[data-testid=hub-mcp-row][data-key=board][data-state=closed]")

    refute has_element?(
             hub,
             "[data-testid=hub-mcp-row][data-key=board] [data-testid=hub-mcp-pause]"
           )

    refute has_element?(hub, "[data-testid=hub-mcp-row][data-key=board]", "Open to anyone")

    open_site!(ctx.site.id, ctx.master)
    render_async(hub)

    assert has_element?(page, "[data-testid=hub-mcp-state][data-state=on]")
    assert has_element?(page, "[data-testid=hub-mcp-head-pause]")
    assert has_element?(hub, "[data-testid=hub-mcp-row][data-key=board][data-state=on]")
    assert has_element?(hub, "[data-testid=hub-mcp-row][data-key=board]", "Open to anyone")
  end

  test "the picker keeps its rows, by id and in order, when a tool is ticked", ctx do
    {:ok, view, _html} = open_hub(ctx.site_admin_conn)
    view |> open_new() |> choose_open()

    before = pick_rows(view)
    assert [_, _] = before
    assert Enum.all?(before, fn {id, _tool, _checked} -> is_binary(id) end)
    assert before |> MapSet.new(&elem(&1, 0)) |> MapSet.size() == 2
    assert has_element?(view, "[data-testid=tools-pick-source][data-source='']", "2")

    [{first_id, first, _}, {second_id, second, _}] = before
    view |> element("#" <> first_id) |> render_click()

    assert [{^first_id, ^first, "true"}, {^second_id, ^second, "false"}] = pick_rows(view)
    assert has_element?(view, "[data-testid=tools-pick-open-only]")

    view |> element("#" <> second_id) |> render_click()
    assert [{^first_id, ^first, "true"}, {^second_id, ^second, "true"}] = pick_rows(view)
  end

  defp pick_rows(view) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("[data-testid=tools-pick-row]")
    |> Enum.map(fn row ->
      [id] = LazyHTML.attribute(row, "id")
      [tool] = LazyHTML.attribute(row, "data-tool")
      [checked] = LazyHTML.attribute(row, "aria-checked")
      {id, tool, checked}
    end)
  end

  test "its page has no People, no Keys and no New key, and its lines carry no key", ctx do
    open_mcp!(ctx)

    for conn <- [ctx.site_admin_conn, ctx.master_conn] do
      {:ok, view, _html} = open_hub(conn, :mcp, "board")
      html = render(view)

      assert has_element?(view, "[data-testid=record-tabs-tools]")
      refute has_element?(view, "[data-testid=record-tabs-people]")
      refute has_element?(view, "[data-testid=record-tabs-keys]")
      refute has_element?(view, "[data-testid=hub-mcp-head-new_key]")
      _html = html

      {:ok, connect, _html} = open_hub(conn, :mcp, "board", tab: "connect")
      lines = render(connect)

      refute lines =~ "MISHKA_MCP_KEY"
      refute lines =~ "Authorization"
      refute has_element?(connect, "[data-testid=hub-mcp-connect-row][data-row=scope]")
      assert has_element?(connect, "[data-testid=hub-connect][data-way=open]")
    end
  end

  test "each agent's lines for an open MCP parse, with no header" do
    setup = %{address: "https://example.test/mcp/board", name: "mishka-board", way: :open}

    for agent <- MishkaAutomation.Hub.Connect.agents(),
        block <- MishkaAutomation.Hub.Connect.lines(agent, setup) do
      refute block.text =~ "Authorization"

      if String.starts_with?(block.text, "{"), do: assert({:ok, _json} = Jason.decode(block.text))
    end
  end

  test "a tool page says when its tool is open to anyone", ctx do
    {:ok, view, _html} = open_hub(ctx.site_admin_conn, :tool, "board.notices")
    assert has_element?(view, "[data-testid=tool-hub-open-to-anyone]")

    {:ok, view, _html} = open_hub(ctx.site_admin_conn, :tool, "workflows.read")
    refute has_element?(view, "[data-testid=tool-hub-open-to-anyone]")
  end
end
