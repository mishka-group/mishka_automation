# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Coding.WorkspaceCardTest do
  @moduledoc """
  "Workspace rules" of the page Coding agents (#40): the box of a new run and the names it may reach,
  as a site admin, as somebody who only reads, and as a master on All sites.
  """

  # The page's host is the node's.
  use MishkaAutomation.Test.KnowledgePageCase

  alias MishkaAutomation.Coding.Workspace
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Accounts.AdminSite

  @npm "registry.npmjs.org"

  setup %{site: site} do
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    %{admin: admin, conn: log_in(build_conn_for_host(), admin)}
  end

  defp open(conn) do
    {:ok, view, _html} = live(conn, Routes.agents_path())
    _read = render_async(view)
    view
  end

  defp press(view, testid), do: view |> element("[data-testid=#{testid}]") |> render_click()
  defp press_host(view, host), do: view |> element("[phx-value-host='#{host}']") |> render_click()

  defp shown?(view, host),
    do: has_element?(view, "[data-testid=agents-host][data-host='#{host}']")

  defp answer(view), do: view |> form("[data-role=gervaz-question] form") |> render_submit()

  defp add(view, host, why) do
    press(view, "agents-host-add")

    view
    |> form("#coding-host-window form", %{"form" => %{"host" => host, "why" => why}})
    |> render_submit()

    render(view)
  end

  test "a host is added with a reason, removed after a question, and put back", ctx do
    view = open(ctx.conn)
    assert shown?(view, "hex.pm")
    refute shown?(view, @npm)

    added = add(view, @npm, "The builder needs it")
    assert added =~ "may be reached from the box now"
    assert shown?(view, @npm)
    refute has_element?(view, "#coding-host-window")

    assert press_host(view, @npm) =~ "the old list until they end"
    assert shown?(view, @npm)
    _answered = answer(view)
    refute shown?(view, @npm)
    refute @npm in Workspace.hosts(ctx.site.id)

    view |> element("[data-role=gervaz-toast-undo]") |> render_click()
    assert shown?(view, @npm)
    assert @npm in Workspace.hosts(ctx.site.id)
  end

  test "an address that is no name, a name twice and no reason stay in the window", ctx do
    view = open(ctx.conn)
    assert add(view, "https://registry.npmjs.org/left-pad", "Packages") =~ "coding-host-window"

    for {host, why} <- [{"10.0.0.8", "Inside"}, {"hex.pm", "Twice"}, {@npm, ""}] do
      view
      |> form("#coding-host-window form", %{"form" => %{"host" => host, "why" => why}})
      |> render_submit()

      assert has_element?(view, "#coding-host-window")
    end

    assert Workspace.hosts(ctx.site.id) == Workspace.hosts(nil)
  end

  test "the sandbox of a new run is switched, and the page says so", ctx do
    view = open(ctx.conn)
    note = view |> element("[data-testid=agents-hosts-note]") |> render()
    assert note =~ "can send the code it works on to every host in this list"
    assert has_element?(view, "[data-testid=agents-box-container][aria-pressed=true]")
    assert press(view, "agents-box-gvisor") =~ "Runs that are going keep their box"
    assert has_element?(view, "[data-testid=agents-box-gvisor][aria-pressed=true]")
    assert %{picked: "gvisor"} = Workspace.boxes(ctx.site.id)
    _unknown = render_click(view, "workspace_box", %{"option" => "none"})
    assert %{picked: "gvisor"} = Workspace.boxes(ctx.site.id)
  end

  test "who only reads the page sees the rules and changes none", ctx do
    reader =
      create_user_with_permissions!(["admin:dashboard:automation:agents"], site_id: ctx.site.id)

    view = build_conn_for_host() |> log_in(reader) |> open()
    assert shown?(view, "hex.pm")
    assert has_element?(view, "[data-testid=agents-box]", "Container")

    for testid <- ~w(agents-host-add agents-host-remove agents-box-gvisor),
        do: refute(has_element?(view, "[data-testid=#{testid}]"))

    _pressed = render_click(view, "workspace_host_removed", %{"host" => "hex.pm"})
    _pressed = render_click(view, "workspace_box", %{"option" => "gvisor"})
    _pressed = render_click(view, "workspace_host_add", %{})
    refute has_element?(view, "#coding-host-window")
    assert "hex.pm" in Workspace.hosts(ctx.site.id)
    assert %{picked: "container"} = Workspace.boxes(ctx.site.id)
  end

  test "a master on All sites changes the list every site starts from", ctx do
    AdminSite.keep(ctx.master, "all")
    view = open(ctx.master_conn)
    assert has_element?(view, "[data-testid=agents-rules]", "holds for every site")
    press_add = view |> element("[data-testid=agents-host-add]") |> render_click()
    assert press_add =~ "You are on All sites"
    _added = add(view, @npm, "Every site builds with it")
    assert shown?(view, @npm)
    assert @npm in Workspace.hosts(ctx.site.id)
  end

  test "another admin's page follows the change", ctx do
    first = open(ctx.conn)
    second = open(ctx.conn)
    :erlang.trace(second.pid, true, [:receive])
    _added = add(first, @npm, "The builder needs it")
    # What is heard within two seconds of the last read is read once they are up.
    assert_receive {:trace, _view, :receive, :refresh_due}
    _read = render_async(second)
    assert shown?(second, @npm)
  end
end
