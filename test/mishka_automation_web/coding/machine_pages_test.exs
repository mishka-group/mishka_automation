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
  import MishkaAutomation.Test.Factory, only: [create_project!: 2, twin_project!: 2]
  import MishkaAutomation.Test.Hub, only: [hub_key!: 1]
  import MishkaAutomation.Test.StandInRunner, only: [ready_machine!: 2, runner!: 1]

  alias MishkaAutomation.Coding.Machines
  alias MishkaAutomation.{CodingMachine, HubCall, HubClient, Plugins}
  alias MishkaAutomation.Hub.Settings, as: HubSettings
  alias MishkaAutomationWeb.Coding.Pairing
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Settings
  alias MishkaCmsCore.Test.Text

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

  test "a machine with a runner says what it lacks, and a person has it start its agents again",
       ctx do
    machine = ready_machine!(ctx, name: "Rack")
    view = open(ctx.conn, Routes.machine_path(machine.id))
    refute has_element?(view, "[data-testid=machine-banner]")

    assert view |> element("[data-testid=machine-stat-cost]") |> render() =~
             "the key on this machine pays"

    press(view, "machine-restart")
    answer(view)
    assert [%{restart_at: %DateTime{}}] = reads(ctx)
    assert has_element?(view, "[data-testid=machine-restart][disabled]")

    Ash.Seed.update!(machine, %{version: "0.0.1-dev"})
    view = open(ctx.conn, Routes.machine_path(machine.id))
    banner = view |> element("[data-testid=machine-banner]") |> render()
    assert banner =~ "It gets no tasks yet"
    assert banner =~ "Its runner is older than this site needs."

    desk = paired!(ctx)
    view = open(ctx.conn, Routes.machine_path(desk.id))
    refute has_element?(view, "[data-testid=machine-restart]")
  end

  describe "what the model of a machine costs" do
    defp local!(ctx) do
      machine = ready_machine!(ctx, name: "Rack", agent: "claude_code")
      [program] = machine.programs
      Ash.Seed.update!(machine, %{programs: [%{program | "model" => "made-up-model-1"}]})
    end

    @price "[data-testid=machine-settings] form"

    defp pick(view, price) do
      view |> form(@price, %{"form" => %{"price_from" => price}}) |> render_change()
      view
    end

    defp save(view, given) do
      view |> form(@price, %{"form" => given}) |> render_submit()
      _read = render_async(view)
      view
    end

    # A person's own name, never the address they sign in with.
    defp named(%{email: email}),
      do: email |> to_string() |> String.split("@") |> hd() |> String.capitalize()

    defp facts(ctx, machine),
      do:
        ctx.conn
        |> open(Routes.machine_path(machine.id))
        |> element("[data-testid=machine-facts]")
        |> render()
        |> Text.unmarked()

    test "is typed by a person, who the page names, and the machine is ready then", ctx do
      machine = local!(ctx)
      view = open(ctx.conn, Routes.machine_path(machine.id))

      assert view |> element("[data-testid=machine-banner]") |> render() =~
               "No price is known for made-up-model-1"

      press(view, "machine-banner-act")
      _read = render_async(view)
      assert render(view) =~ "It is not in the list, so the machine gets no work by it."
      refute has_element?(view, "#{@price} [name='form[price_in]']")

      view |> pick("typed") |> save(%{"price_in" => "0.25", "price_out" => ""})
      assert render(view) =~ "Type both prices, or pick that it costs nothing."
      save(view, %{"price_in" => "0.25", "price_out" => "2,5"})
      assert render(view) =~ "A price from 0 to 1,000 dollars is needed."
      assert [%{price: nil}] = reads(ctx)

      save(view, %{"price_in" => "0.25", "price_out" => "2.5"})
      assert [%{price: price, priced_by_id: by, priced_at: %DateTime{}}] = reads(ctx)
      assert %{"model" => "made-up-model-1", "in" => 0.25, "out" => 2.5} = price
      assert by == ctx.admin.id
      refute has_element?(view, "[data-testid=machine-banner]")

      assert facts(ctx, machine) =~
               "made-up-model-1: $0.25 in and $2.5 out for 1M tokens, typed by #{named(ctx.admin)}"

      # What it was opened with is what is saved, so a save of another field changes no price.
      again = open(ctx.conn, Routes.machine_path(machine.id, "settings"))
      assert has_element?(again, "#{@price} [name='form[price_in]'][value='0.25']")
      save(again, %{"at_once" => "2"})
      assert [%{at_once: 2, price: ^price}] = reads(ctx)
    end

    test "is nothing for one that runs there, and the list's again when that is picked", ctx do
      machine = local!(ctx)
      view = open(ctx.conn, Routes.machine_path(machine.id, "settings"))
      view |> pick("free") |> save(%{})
      assert facts(ctx, machine) =~ "made-up-model-1: it costs nothing, says #{named(ctx.admin)}"

      view |> pick("list") |> save(%{})
      assert [%{price: nil, priced_by_id: nil, priced_at: nil}] = reads(ctx)
      assert facts(ctx, machine) =~ "made-up-model-1. No price is known for it"
    end

    test "is of the model the page showed, not of one the runner names since", ctx do
      machine = local!(ctx)
      view = ctx.conn |> open(Routes.machine_path(machine.id, "settings")) |> pick("free")
      [program] = machine.programs
      Ash.Seed.update!(machine, %{programs: [%{program | "model" => "made-up-model-2"}]})
      save(view, %{})
      assert render(view) =~ "The machine names another model now."
      assert [%{price: nil}] = reads(ctx)
    end

    test "is said of a model in the list, and not asked of an agent a person starts", ctx do
      machine = ready_machine!(ctx, name: "Rack")
      assert facts(ctx, machine) =~ "claude-haiku-5-5: $"
      assert facts(ctx, machine) =~ "at most, by the price list"

      desk = paired!(ctx)
      refute facts(ctx, desk) =~ "Its model"
      view = open(ctx.conn, Routes.machine_path(desk.id, "settings"))
      refute has_element?(view, "[name='form[price_from]']")
    end
  end

  test "a server runner without a model says that it runs the checks, not that it gets no work",
       ctx do
    view = open(ctx.conn, Routes.machine_path(runner!(ctx).id))
    banner = view |> element("[data-testid=machine-banner]") |> render()
    assert banner =~ "It runs the checks and starts no agent"
    refute banner =~ "It gets no tasks yet"
  end

  test "a machine is paired from the page, and its code is gone with the drawer", ctx do
    view = open(ctx.conn, Routes.agents_path())
    assert has_element?(view, "[data-testid=coding-machines-empty]")
    press(view, "agents-pair")

    # What it works for is on the tab that opens first, so nobody pairs a machine that takes nothing.
    first = view |> element("#coding-pair-window form") |> render() |> LazyHTML.from_fragment()

    assert first
           |> LazyHTML.query("[role=tabpanel]:not([hidden]) [id$=-project_ids]")
           |> Enum.any?()

    values = %{"form" => %{"name" => "Lena's laptop"}}
    view |> form("#coding-pair-window form", values) |> render_submit()
    _read = render_async(view)

    assert [%{kind: :mcp, owner_id: owner} = machine] = reads(ctx)
    assert owner == ctx.admin.id
    code = view |> element("[data-testid=coding-code]") |> render()
    assert [code] = Regex.run(~r/[2-9A-Z]{3}-[2-9A-Z]{3}/, code)
    assert has_element?(view, "#coding-command[data-copy*='/mcp/dev']")
    refute has_element?(view, "#coding-command[data-copy*='#{code}']")

    assert has_element?(
             view,
             "#coding-tell[data-copy*='#{code} on the mishka-localhost-dev server']"
           )

    assert has_element?(
             view,
             "#coding-work[data-copy*='On the mishka-localhost-dev server, do only the task']"
           )

    assert has_element?(view, "[data-machine='#{machine.id}'][data-state=waiting]")

    render_click(view, "coding_code_done", %{})
    refute render(view) =~ code
    refute has_element?(view, "[data-testid=coding-code]")
  end

  test "the command takes a key until the site lets agents register, and then signs in", ctx do
    {view, closed} = command!(ctx, "Desk one")
    assert closed =~ "$MISHKA_MCP_KEY"
    assert closed =~ "Authorization: Bearer"

    assert has_element?(
             view,
             "#coding-code-drawer [data-testid=coding-key-note] a[href='#{Routes.hub_mcp_path("dev")}']"
           )

    assert view |> element("[data-testid=coding-key-note]", "Read only off") |> has_element?()

    assert has_element?(
             view,
             "#coding-key-command[data-copy='read -rs MISHKA_MCP_KEY && export MISHKA_MCP_KEY']"
           )

    assert has_element?(view, "[data-testid=coding-owner]", "The machine is yours")
    assert steps(view) == ~w(key terminal add tell see work)

    assert copied(view, "coding-work") == [
             ~s(On the mishka-localhost-dev server, do only the task "paste its title here".)
           ]

    refute has_element?(view, "[data-step=tell]", "--standalone")
    assert view |> element("[data-testid=coding-pull-command]") |> render() =~ "$MISHKA_MCP_KEY"

    {view, _command} = command!(ctx, "Desk open", %{"agent" => "opencode"})
    assert has_element?(view, "[data-step=tell]", "opencode --standalone")

    Settings.put(HubSettings.keys().registration, true, site_id: ctx.site.id)
    {view, opened} = command!(ctx, "Desk two")
    refute opened =~ "MISHKA_MCP_KEY"
    refute has_element?(view, "[data-testid=coding-key-note]")
    assert steps(view) == ~w(add login tell see work)
    assert has_element?(view, "[data-step=add]", "It has no key in it")
    assert copied(view, "coding-login") == ["claude mcp login mishka-localhost-dev"]
  end

  test "the drawer names whose agent may use the code, and changes once it was used", ctx do
    keys = "admin:dashboard:automation:hub:keys"
    lena = create_user_with_permissions!([@agents, keys], site_id: ctx.site.id)
    master = create_user_with_permissions!(["*"])
    :ok = AdminSite.keep(master, ctx.site.id)

    for {conn, name} <- [{ctx.conn, "Desk"}, {log_in(build_conn_for_host(), master), "Rack"}],
        page <- [:list, :machine] do
      machine = machine!(ctx, name: name, owner_id: lena.id)
      burnt!(ctx, machine)
      view = with_code(conn, page, machine)

      %{owner_text: owner} = Ash.load!(machine, :owner_text, actor: ctx.admin)
      assert view |> element("[data-testid=coding-owner]") |> render() =~ owner
      code = view |> element("[data-testid=coding-code]") |> render()
      [code] = Regex.run(~r/[2-9A-Z]{3}-[2-9A-Z]{3}/, code)

      key = hub_key!(group: "dev", actor: lena, tenant: ctx.site.id)
      caller = %{site_id: ctx.site.id, client_id: key.id, user_id: lena.id}
      assert {:ok, machine} = Machines.pair_agent(caller, code)
      _read = render_async(view)

      drawer = view |> element("#coding-code-drawer") |> render() |> Text.unmarked()
      assert drawer =~ "Paired: #{name}"
      assert has_element?(view, "[data-testid=coding-paired]")
      refute render(view) =~ code
      refute has_element?(view, "[data-testid=coding-code]")
      way = "[data-testid=coding-code-open][href='#{Routes.machine_path(machine.id)}']"
      assert has_element?(view, way) == (page == :list)
      {:ok, _gone} = CodingMachine.change(machine, :unpair, %{why: "Sold"}, ctx.admin)
    end
  end

  defp burnt!(ctx, machine) do
    machine
    |> Ash.Changeset.for_update(:burn, %{}, tenant: ctx.site.id, authorize?: false)
    |> Ash.update!()
  end

  defp with_code(conn, :list, machine) do
    view = open(conn, Routes.agents_path())

    view
    |> element("[data-testid=coding-machine-pair][data-machine='#{machine.id}']")
    |> render_click()

    answer(view)
    view
  end

  defp with_code(conn, :machine, machine) do
    view = open(conn, Routes.machine_path(machine.id))
    press(view, "machine-pair")
    view
  end

  defp steps(view), do: attributes(view, "#coding-code-drawer", "[data-step]", "data-step")
  defp copied(view, id), do: attributes(view, "[data-step]:has(##{id})", "##{id}", "data-copy")

  defp attributes(view, within, selector, name) do
    view
    |> element(within)
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(selector)
    |> LazyHTML.attribute(name)
  end

  test "what is copied is what goes in: no remark and no invisible mark", ctx do
    for registration <- [false, true], agent <- ~w(claude_code codex opencode) do
      Settings.put(HubSettings.keys().registration, registration, site_id: ctx.site.id)
      machine = %{kind: :mcp, agent: agent, site_id: ctx.site.id, id: "m", name: "Desk"}
      shown = Pairing.shown(machine, "ABC-234")

      for text <- [shown.command, shown.login, shown.tell], is_binary(text) do
        refute text =~ ~r/^\s*#/m
        refute text =~ ~r/[\x{2066}-\x{2069}\x{200e}\x{200f}]/u
      end

      assert shown.tell ==
               "Pair this machine with the code ABC-234 on the mishka-localhost-dev server."

      assert shown.command =~ "mishka-localhost-dev"
    end
  end

  test "the file for OpenCode is JSON as it is copied, and the code stands apart", ctx do
    {:ok, open_code} = Plugins.fetch(:coding_agents, "opencode")
    assert :pull in open_code.info().ways

    machine = %{kind: :mcp, agent: "opencode", site_id: ctx.site.id, id: "m", name: "Desk"}
    assert %{command: file, tell: told, key?: true} = Pairing.shown(machine, "ABC-234")
    assert %{"mcp" => _servers} = JSON.decode!(file)
    assert told == "Pair this machine with the code ABC-234 on the mishka-localhost-dev server."
  end

  # The page after a machine was made on it, and the command it shows.
  defp command!(ctx, name, more \\ %{}) do
    view = open(ctx.conn, Routes.agents_path())
    press(view, "agents-pair")

    values = Map.put(more, "name", name)
    view |> form("#coding-pair-window form", %{"form" => values}) |> render_submit()
    _read = render_async(view)
    {view, view |> element("#coding-command") |> render()}
  end

  test "a wrong value keeps the window open with its sentence", ctx do
    machine!(ctx)
    view = open(ctx.conn, Routes.agents_path())
    press(view, "agents-pair")

    values = %{"form" => %{"name" => "desk", "at_once" => "9"}}
    html = view |> form("#coding-pair-window form", values) |> render_submit()
    assert html =~ "A whole number between 1 and"
    assert [_one] = reads(ctx)
  end

  test "how many tasks at once is said once, whatever is typed and wherever", ctx do
    machine = paired!(ctx)

    for {path, opens, form} <- [
          {Routes.agents_path(), "agents-pair", "#coding-pair-window form"},
          {Routes.machine_path(machine.id, "settings"), nil,
           "[data-testid=machine-settings] form"}
        ],
        typed <- ["0", "9", "33"] do
      view = open(ctx.conn, path)
      if opens, do: press(view, opens)

      html =
        view
        |> form(form, %{"form" => %{"name" => "Other", "at_once" => typed}})
        |> render_submit()

      # Once under the field from the start, and once more as what is wrong.
      assert [_before, _hint, _wrong | _more] =
               String.split(html, "A whole number between 1 and")

      refute html =~ ~r/must be (less|more|greater)|or (less|more)\b/
    end

    assert [%{at_once: 1}] = reads(ctx)
  end

  test "it belongs to nobody who may not use the coding agents", ctx do
    coder = create_user_with_permissions!([@agents], site_id: ctx.site.id)
    outside = create_user_with_permissions!(["admin:dashboard:blog"], site_id: ctx.site.id)
    state = %{current_user: ctx.admin, defaults: %{site_id: ctx.site.id}}

    offered = fn state ->
      MishkaCmsCore.Accounts.User
      |> Ash.Query.for_read(:picker_read)
      |> MishkaAutomationWeb.Pickers.coders(state)
      |> Ash.read!(authorize?: false, page: false)
      |> Enum.map(& &1.id)
    end

    assert Enum.sort(offered.(state)) == Enum.sort([ctx.admin.id, coder.id])
    # The owner a machine has already stays to be seen.
    assert outside.id in offered.(put_in(state, [:defaults, :owner_id], outside.id))
  end

  test "a machine that a person's agent serves says its last call, never that the agent is open",
       ctx do
    machine = paired!(ctx)
    {:ok, _paused} = CodingMachine.change(machine, :pause, %{}, ctx.admin)
    view = open(ctx.conn, Routes.machine_path(machine.id))

    assert has_element?(view, "[data-testid=machine-pill]", "Paused")
    assert has_element?(view, "[data-testid=machine-stat-seen]", "its agent's last call")
    assert has_element?(view, "[data-testid=machine-now]", "Live")
    assert has_element?(view, "[data-testid=machine-back][href='#{Routes.agents_path()}']")

    # Claude Code left three minutes ago: the site heard no goodbye, so it says what it knows.
    called!(ctx, machine, 3)
    view = open(ctx.conn, Routes.machine_path(machine.id))
    seen = view |> element("[data-testid=machine-stat-seen]") |> render() |> Text.unmarked()
    assert seen =~ "3 min. ago"
    refute render(view) =~ "agent is open"
  end

  defp called!(ctx, machine, minutes) do
    HubClient
    |> Ash.get!(machine.hub_client_id, tenant: ctx.site.id, authorize?: false)
    |> Ash.Seed.update!(%{last_used_at: DateTime.add(DateTime.utc_now(), -minutes, :minute)})
  end

  test "its Facts, its pause and its settings say the same of a step that waits for it", ctx do
    machine = paired!(ctx)

    facts = fn ->
      open(ctx.conn, Routes.machine_path(machine.id))
      |> element("[data-testid=machine-facts]")
      |> render()
    end

    # Only an AI step has a model to go to: a Coding agent step never has.
    assert facts.() =~ "Then an AI step uses the API model, and a Coding agent step ends as late"

    {:ok, _edited} =
      CodingMachine.change(machine, :edit, %{wait_hours: 0, when_off: :stop}, ctx.admin)

    assert facts.() =~ "A step does not wait: it stops and tells its owner"

    settings = open(ctx.conn, Routes.machine_path(machine.id, "settings"))
    assert render(settings) =~ "A Coding agent step ends as late: no model does its work."

    # The values nobody sees take no cell before the name.
    hidden = "> div > [data-role=gervaz-hidden-field]:only-child"

    assert has_element?(
             settings,
             "[data-testid=machine-settings] [data-group=machine] fieldset[class*='gervaz-hidden-field'] .grid #{hidden}"
           )
  end

  test "no card of its page asks for twelve columns in a grid that has two", ctx do
    machine = paired!(ctx)

    for tab <- ["overview", "settings"] do
      view = open(ctx.conn, Routes.machine_path(machine.id, tab))
      assert has_element?(view, "[data-testid^=machine-]")
      refute has_element?(view, "div[class*='grid-cols-[minmax'] > .col-span-12")
    end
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
    refute has_element?(view, "[data-testid=coding-code]")
    view |> form("[data-role=gervaz-question] form") |> render_submit()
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
    unpair(view, %{"why" => "The laptop was replaced"})
    assert has_element?(view, "[data-testid=machine-banner]", "The laptop was replaced")
    press(view, "machine-banner-act")
    assert has_element?(view, "[data-testid=machine-pill]", "Connected")
  end

  defp unpair(view, values),
    do: view |> form("#machine-unpair-window form", %{"form" => values}) |> render_submit()

  # The sentence without the marks that keep a value's own writing direction.
  defp key_ends(view) do
    view
    |> element("#machine-unpair-window form")
    |> render()
    |> String.replace(["\u2068", "\u2069"], "")
    |> String.replace("&quot;", "\"")
  end

  test "a key revoked on the hub is said at once on the open pages, with the way to a new one",
       ctx do
    machine = paired!(ctx)
    list = open(ctx.conn, Routes.agents_path())
    view = open(ctx.conn, Routes.machine_path(machine.id))
    assert has_element?(view, "[data-testid=machine-pill]", "Connected")
    :erlang.trace(list.pid, true, [:receive])

    HubClient
    |> Ash.get!(machine.hub_client_id, tenant: ctx.site.id, authorize?: false)
    |> Ash.Changeset.for_update(:revoke, %{why: "Lost"}, actor: ctx.admin, tenant: ctx.site.id)
    |> Ash.update!()

    # The list was read a moment ago, so what it hears waits for its turn.
    assert_receive {:trace, _list, :receive, :refresh_due}
    for page <- [list, view], do: render_async(page)
    assert has_element?(list, "[data-machine='#{machine.id}'][data-state=key_ended]")
    assert has_element?(view, "[data-testid=machine-pill]", "Its key ended")
    assert has_element?(view, "[data-testid=machine-banner]", "Make a new key")

    view |> element("[data-testid=machine-banner] button") |> render_click()
    answer(view, "The old one was revoked")
    assert has_element?(view, "[data-testid=coding-code]")
  end

  test "unpairing names the key, says what else it is used for, and can leave it", ctx do
    key = hub_key!(group: "dev", actor: ctx.admin, tenant: ctx.site.id)

    {:ok, machine} =
      Machines.pair_agent(
        %{site_id: ctx.site.id, client_id: key.id, user_id: ctx.admin.id},
        machine!(ctx).__metadata__.code
      )

    view = open(ctx.conn, Routes.machine_path(machine.id))
    press(view, "machine-unpair")
    assert key_ends(view) =~ ~s("#{key.name}" stops at once. It was used for nothing else)

    log!(ctx, key, "tasks.list")
    log!(ctx, key, "blog.list_posts")
    log!(ctx, key, "blog.get_post")
    view = open(ctx.conn, Routes.machine_path(machine.id))
    press(view, "machine-unpair")
    assert key_ends(view) =~ "made 2 other calls"

    # With the key kept, the window no longer says that it stops.
    view
    |> form("#machine-unpair-window form", %{"form" => %{"keep_key" => "true"}})
    |> render_change()

    refute key_ends(view) =~ "stops at once"
    assert key_ends(view) =~ ~s("#{key.name}" goes on everywhere else)

    assert unpair(view, %{"why" => "", "keep_key" => "true"}) =~ "is required"
    unpair(view, %{"why" => "Only the machine", "keep_key" => "true"})
    assert has_element?(view, "[data-testid=machine-banner]", "goes on")

    kept = Ash.get!(HubClient, key.id, tenant: ctx.site.id, authorize?: false)
    assert {kept.revoked_at, kept.ends_at} == {nil, key.ends_at}
    assert Machines.bound(ctx.site.id, key.id) == nil
  end

  test "one that never connected is unpaired with no word of a key", ctx do
    machine = machine!(ctx)
    view = open(ctx.conn, Routes.machine_path(machine.id))
    press(view, "machine-unpair")
    assert key_ends(view) =~ "It never connected, so it has no key."
    refute key_ends(view) =~ "Keep the key"

    unpair(view, %{"why" => "Made by mistake"})
    banner = view |> element("[data-testid=machine-banner]") |> render()
    assert banner =~ "It had not connected yet"
    refute banner =~ "Its key"
  end

  test "a site has one server runner: its row and the window say so, and its page frees the place",
       ctx do
    list = open(ctx.conn, Routes.agents_path())
    press(list, "agents-pair")
    assert has_element?(list, "[data-testid=coding-pair-server]", "It is paired from there")

    # Its code ended unused, as after a day off.
    server =
      ctx
      |> machine!(kind: :server, name: "Rack")
      |> Ash.Seed.update!(%{code_ends_at: DateTime.add(DateTime.utc_now(), -1, :minute)})

    list = open(ctx.conn, Routes.agents_path())
    assert has_element?(list, "[data-testid=coding-machine-pair]", "The one server runner")
    press(list, "agents-pair")
    assert has_element?(list, "[data-testid=coding-pair-server]", "Rack")

    view = open(ctx.conn, Routes.machine_path(server.id))
    press(view, "machine-unpair")
    assert has_element?(view, "#machine-unpair-window", "This cannot be taken back.")
    refute has_element?(view, "#machine-unpair-window", "You can undo this")
    unpair(view, %{"why" => "Moved to another computer"})

    assert has_element?(view, "[data-testid=machine-banner]", "Moved to another computer")
    assert has_element?(view, "[data-testid=machine-banner-act]", "Pair it again")
    refute has_element?(view, "button", "Undo")

    list = open(ctx.conn, Routes.agents_path())
    assert has_element?(list, "[data-testid=coding-server-pair]")
  end

  test "it works for projects of its own site alone, for a master on All sites too", ctx do
    other = create_site!()
    stranger = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)

    for {who, site} <- [{ctx.admin, ctx.site}, {stranger, other}] do
      opts = [actor: who, tenant: site.id]
      [name: "General"] |> create_project!(opts) |> twin_project!(opts)
    end

    machine = paired!(ctx)
    AdminSite.keep(ctx.master, "all")

    for {conn, more} <- [{ctx.conn, ""}, {ctx.master_conn, " · #{ctx.site.name}"}] do
      view = open(conn, Routes.machine_path(machine.id, "settings"))
      picker = "[data-testid=machine-settings] [id$=-project_ids]"

      view
      |> element(picker <> "[phx-hook]")
      |> render_hook("relation_focus", %{"filter" => "project_ids"})

      _read = render_async(view)

      offered =
        view
        |> element("[data-testid=machine-settings] [id$=-field-project_ids]")
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("[role=option]")
        |> Enum.map(&(&1 |> LazyHTML.text() |> String.trim()))

      assert offered == for(name <- ["Shop", "General", "General (2)"], do: name <> more)
    end
  end

  test "its Settings tab saves, says what is not saved and discards", ctx do
    machine = paired!(ctx)
    view = open(ctx.conn, Routes.machine_path(machine.id, "settings"))
    form = "[data-testid=machine-settings] form"

    view |> form(form, %{"form" => %{"at_once" => "4"}}) |> render_change()
    assert has_element?(view, "[data-testid=machine-settings-dirty]")
    assert has_element?(view, "#automation-leave-guard[data-armed=true]")
    press(view, "machine-settings-discard")
    refute has_element?(view, "[data-testid=machine-settings-dirty]")
    refute has_element?(view, "#automation-leave-guard[data-armed=true]")

    view |> form(form, %{"form" => %{"at_once" => "4", "hours" => "night"}}) |> render_submit()
    _heard = render(view)
    assert {:ok, %{at_once: 4, hours: :night}} = CodingMachine.of(machine.id, ctx.admin)

    press(view, "machine-new-key")
    answer(view, "It was left on a train")
    assert has_element?(view, "[data-testid=coding-code]")
    assert has_element?(view, "[data-testid=machine-pill]", "Waiting")
  end

  test "its Activity is the hub's own log of its agent, and its steps tab lists none yet",
       ctx do
    machine = paired!(ctx)

    for {tab, testid} <- [
          {"tasks", "machine-tasks"},
          {"steps", "machine-steps"},
          {"activity", "machine-activity"}
        ],
        do:
          assert(
            ctx.conn
            |> open(Routes.machine_path(machine.id, tab))
            |> has_element?("[data-testid=#{testid}]")
          )
  end

  test "its Activity starts at its pairing, whatever its key did before", ctx do
    key = hub_key!(group: "dev", actor: ctx.admin, tenant: ctx.site.id)
    log!(ctx, key, "blog.before")

    {:ok, machine} =
      Machines.pair_agent(
        %{site_id: ctx.site.id, client_id: key.id, user_id: ctx.admin.id},
        machine!(ctx).__metadata__.code
      )

    log!(ctx, key, "tasks.after")
    html = ctx.conn |> open(Routes.machine_path(machine.id, "activity")) |> render()
    assert html =~ "tasks.after"
    refute html =~ "blog.before"
  end

  defp log!(ctx, key, tool) do
    call = %{client_id: key.id, user_id: ctx.admin.id, group: "dev", tool: tool, outcome: :ok}

    HubCall
    |> Ash.Changeset.for_create(:log, call, tenant: ctx.site.id, authorize?: false)
    |> Ash.create!()
  end

  test "a person's page shows the paired machines they own, and follows them", ctx do
    path = Routes.person_path(ctx.admin.id)
    assert ctx.conn |> open(path) |> has_element?("[data-testid=person-no-machine]")

    machine = paired!(ctx, owner_id: ctx.admin.id)
    _waiting = machine!(ctx, name: "Not paired", owner_id: ctx.admin.id)
    view = open(ctx.conn, path)
    link = "[data-testid=person-machine][href='#{Routes.machine_path(machine.id)}']"

    assert has_element?(view, link, "Desk")
    refute has_element?(view, "[data-testid=person-machine]", "Not paired")

    {:ok, _paused} = CodingMachine.change(machine, :pause, %{}, ctx.admin)
    send(view.pid, :refresh_due)
    _read = render_async(view)
    assert has_element?(view, link, "Paused")

    assert ctx.master_conn |> open(path) |> has_element?(link, "Desk")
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
