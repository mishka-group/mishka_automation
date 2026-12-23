# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Coding.MachinePagesTest do
  @moduledoc """
  Pairing a machine from the page Coding agents (#40) and living with it on its own (#71): the code
  is shown once, a reader changes nothing, a master picks the site, and both pages follow what
  happens elsewhere.
  """

  # `plug_in/2` rebuilds a node-wide event, and the page's host is the node's.
  use MishkaAutomation.Test.KnowledgePageCase

  import MishkaAutomation.Dev.Generator, only: [generate: 1, coding_machine: 1]
  import MishkaAutomation.Test.Factory, only: [create_project!: 2]
  import MishkaAutomation.Test.Hub, only: [hub_key!: 1]

  alias MishkaAutomation.Coding.Machines
  alias MishkaAutomation.CodingMachine
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Accounts.AdminSite

  @agents "admin:dashboard:automation:agents"

  setup %{site: site} do
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = create_project!([name: "Shop"], actor: admin, tenant: site.id)
    %{admin: admin, project: project, conn: log_in(build_conn_for_host(), admin)}
  end

  defp machine!(ctx, opts \\ []),
    do:
      [name: "Desk", project_ids: [ctx.project.id], actor: ctx.admin, tenant: ctx.site.id]
      |> Keyword.merge(opts)
      |> coding_machine()
      |> generate()

  defp paired!(ctx, opts \\ []) do
    machine = machine!(ctx, opts)
    key = hub_key!(group: "dev", actor: ctx.admin, tenant: ctx.site.id)
    caller = %{site_id: ctx.site.id, client_id: key.id, user_id: ctx.admin.id}
    {:ok, machine} = Machines.pair_agent(caller, machine.__metadata__.code)
    machine
  end

  defp open(conn, path) do
    {:ok, view, _html} = live(conn, path)
    _read = render_async(view)
    view
  end

  defp press(view, testid),
    do: view |> element("[data-testid=#{testid}]") |> render_click()

  defp answer(view), do: view |> form("[data-role=gervaz-question] form") |> render_submit()

  defp answer(view, reason),
    do: view |> form("[data-role=admin-question] form", %{"reason" => reason}) |> render_submit()

  defp reads(ctx), do: Ash.read!(CodingMachine, tenant: ctx.site.id, authorize?: false)

  test "a machine is paired from the page, and its code is gone with the drawer", ctx do
    view = open(ctx.conn, Routes.agents_path())
    assert has_element?(view, "[data-testid=coding-machines-empty]")
    press(view, "agents-pair")

    values = %{"form" => %{"name" => "Lena's laptop"}}
    view |> form("#coding-pair-window form", values) |> render_submit()
    _read = render_async(view)

    assert [%{kind: :mcp, owner_id: owner} = machine] = reads(ctx)
    assert owner == ctx.admin.id
    code = view |> element("[data-testid=coding-code]") |> render()
    assert [code] = Regex.run(~r/[2-9A-Z]{3}-[2-9A-Z]{3}/, code)
    assert has_element?(view, "#coding-command[data-copy*='/mcp/dev']")
    assert has_element?(view, "[data-machine='#{machine.id}'][data-state=waiting]")

    render_click(view, "coding_code_done", %{})
    refute render(view) =~ code
    refute has_element?(view, "[data-testid=coding-code]")
  end

  test "a wrong value keeps the window open with its sentence", ctx do
    machine!(ctx)
    view = open(ctx.conn, Routes.agents_path())
    press(view, "agents-pair")

    values = %{"form" => %{"name" => "desk", "at_once" => "9"}}
    html = view |> form("#coding-pair-window form", values) |> render_submit()
    assert html =~ "whole number between"
    assert [_one] = reads(ctx)
  end

  test "the list follows a pairing, finds by name and keeps its pages", ctx do
    machine = machine!(ctx)
    for n <- 1..9, do: machine!(ctx, name: "Rack #{n}")
    view = open(ctx.conn, Routes.agents_path())
    assert has_element?(view, "[data-testid=coding-machines-pages]")

    view |> form("#coding-machines-search-form", %{"q" => "desk"}) |> render_change()
    _read = render_async(view)
    assert has_element?(view, "[data-machine='#{machine.id}'][data-state=waiting]")
    refute has_element?(view, "[data-testid=coding-machine]", "Rack")

    {:ok, _burnt} =
      machine
      |> Ash.Changeset.for_update(:burn, %{}, tenant: ctx.site.id, authorize?: false)
      |> Ash.update()

    send(view.pid, :coding_look_again)
    _read = render_async(view)
    assert has_element?(view, "[data-testid=coding-machine-pair][data-machine='#{machine.id}']")
    press(view, "coding-machine-pair")
    assert has_element?(view, "[data-testid=coding-code]")
  end

  test "the page of a machine renames, pauses, unpairs with a reason and takes it back", ctx do
    machine = paired!(ctx)
    view = open(ctx.conn, Routes.machine_path(machine.id))
    assert has_element?(view, "[data-testid=machine-pill]", "Connected")

    press(view, "machine-rename")

    view
    |> form("#machine-form-window form", %{"form" => %{"name" => "Studio"}})
    |> render_submit()

    assert render(view) =~ "Studio"

    press(view, "machine-pause")
    answer(view)
    assert has_element?(view, "[data-testid=machine-pill]", "Paused")
    press(view, "machine-banner-act")
    assert has_element?(view, "[data-testid=machine-pill]", "Connected")

    press(view, "machine-unpair")
    answer(view, "The laptop was replaced")
    assert has_element?(view, "[data-testid=machine-banner]", "The laptop was replaced")
    press(view, "machine-banner-act")
    assert has_element?(view, "[data-testid=machine-pill]", "Connected")
  end

  test "its Settings tab saves, says what is not saved and discards", ctx do
    machine = paired!(ctx)
    view = open(ctx.conn, Routes.machine_path(machine.id, "settings"))
    form = "[data-testid=machine-settings] form"

    view |> form(form, %{"form" => %{"at_once" => "4"}}) |> render_change()
    assert has_element?(view, "[data-testid=machine-settings-dirty]")
    press(view, "machine-settings-discard")
    refute has_element?(view, "[data-testid=machine-settings-dirty]")

    view |> form(form, %{"form" => %{"at_once" => "4", "hours" => "night"}}) |> render_submit()
    _heard = render(view)
    assert {:ok, %{at_once: 4, hours: :night}} = CodingMachine.of(machine.id, ctx.admin)

    press(view, "machine-new-key")
    answer(view, "It was left on a train")
    assert has_element?(view, "[data-testid=coding-code]")
    assert has_element?(view, "[data-testid=machine-pill]", "Waiting")
  end

  test "its Activity is the hub's own log of its agent, and the rest says it is not built", ctx do
    machine = paired!(ctx)

    for {tab, testid} <- [
          {"tasks", "machine-later-tasks"},
          {"steps", "machine-later-steps"},
          {"activity", "machine-activity"}
        ],
        do:
          assert(
            ctx.conn
            |> open(Routes.machine_path(machine.id, tab))
            |> has_element?("[data-testid=#{testid}]")
          )
  end

  test "the Settings page says how many are connected, with the way here", ctx do
    paired!(ctx)
    machine!(ctx, name: "Rack")
    view = open(ctx.conn, Routes.settings_path("models"))
    assert has_element?(view, "[data-testid=settings-models-agents]", "1 machine is connected.")
    assert has_element?(view, "[data-testid=settings-models-agents-open]")
  end

  test "a reader sees both pages and no way to change; their own machine they may unpair", ctx do
    reader = create_user_with_permissions!([@agents], site_id: ctx.site.id)
    conn = log_in(build_conn_for_host(), reader)
    theirs = machine!(ctx, name: "Theirs", owner_id: reader.id)
    shared = machine!(ctx)

    list = open(conn, Routes.agents_path())
    refute has_element?(list, "[data-testid=agents-pair]")
    refute has_element?(list, "[data-testid=coding-server-pair]")
    _pressed = render_click(list, "coding_pair", %{"kind" => "mcp"})
    refute has_element?(list, "#coding-pair-window")

    page = open(conn, Routes.machine_path(shared.id))

    for testid <- ~w(machine-rename machine-limits machine-unpair),
        do: refute(has_element?(page, "[data-testid=#{testid}]"))

    refute has_element?(page, "[data-testid=machine-banner-act]")
    _pressed = render_click(page, "machine_paused", %{})
    assert {:ok, %{paused_at: nil}} = CodingMachine.of(shared.id, ctx.admin)

    own = open(conn, Routes.machine_path(theirs.id))
    assert has_element?(own, "[data-testid=machine-unpair]")
  end

  test "a master on All sites sees each machine's site and picks one to pair on", ctx do
    AdminSite.keep(ctx.master, "all")
    machine = machine!(ctx)
    view = open(ctx.master_conn, Routes.agents_path())

    assert has_element?(
             view,
             "[data-machine='#{machine.id}'] [data-role=site-label]",
             ctx.site.name
           )

    press(view, "agents-pair")
    assert has_element?(view, "#coding-pair-window [role=combobox][phx-value-filter=site_id]")

    page = open(ctx.master_conn, Routes.machine_path(machine.id))
    assert has_element?(page, "[data-testid=machine-rename]")
  end

  test "another site's machine is not here", ctx do
    other = MishkaCmsCore.Test.Factory.create_site!()
    stranger = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)
    project = create_project!([name: "Theirs"], actor: stranger, tenant: other.id)

    machine =
      machine!(ctx, project_ids: [project.id], actor: stranger, tenant: other.id)

    view = open(ctx.conn, Routes.machine_path(machine.id))
    assert has_element?(view, "[data-testid=agent-machine-not-here]")
  end
end
