# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.HubToolTryTest do
  @moduledoc """
  Try it of an outside server's tools (#321), against a real MCP server on this machine
  (`MishkaAutomation.Test.OutsideServer`): its fields come from the tool's own input schema, a
  missing or wrong value is refused under its field with nothing called, and a tool that cannot be
  tried says why, only as far as the person's rights reach. For a site admin and for a master on a
  picked site.
  """
  use MishkaAutomation.Test.HubPageCase

  import MishkaAutomation.Test.Leaving, only: [assert_close_asks: 2]
  import MishkaAutomation.ConnCase, only: [after_submit: 2, attribute_words: 3]

  alias MishkaAutomation.Hub.{Call, Caller, Catalog, TriedCard}
  alias MishkaAutomation.Hub.Page.McpPage
  alias MishkaAutomation.{HubCall, HubServer, Scope, Tools, Wait}
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Test.{Hub, OutsideServer}
  alias MishkaAutomationWeb.Hub.ToolTry
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Accounts.AdminSite

  @ask "outside:docs:ask"
  @write "outside:docs:write"
  @fields "[data-testid=hub-tryout-args] form"

  setup ctx do
    schema = %{
      "type" => "object",
      "required" => ["question"],
      "properties" => %{
        "question" => %{"type" => "string", "description" => "What to ask."},
        "limit" => %{"type" => "integer", "minimum" => 1},
        "repo" => %{"anyOf" => [%{"type" => "string"}, %{"type" => "array"}]}
      }
    }

    test = self()

    outside =
      OutsideServer.start!(
        tools: [
          OutsideServer.tool("ask", read: true, schema: schema),
          OutsideServer.tool("write", schema: schema)
        ],
        answer: fn name, args, _headers ->
          send(test, {:called, name, args})
          {:ok, "the answer"}
        end
      )

    server = docs!(outside, ctx.site_admin, ctx.site.id)
    :ok = MishkaAutomation.Test.Engine.drain()
    :ok = OutsideServer.confirm!(@ask, ctx.master, ctx.site.id)
    :ok = AdminSite.keep(ctx.master, ctx.site.id)
    %{server: server, outside: outside}
  end

  defp try_named(conn, name) do
    {:ok, view, _html} = open_hub(conn, :hub, nil, try: name)
    render_async(view)
    view
  end

  test "a reading tool's fields are drawn, checked and sent, for a site admin and a master",
       ctx do
    for conn <- [ctx.site_admin_conn, ctx.master_conn] do
      view = try_named(conn, @ask)
      assert has_element?(view, "[data-testid=hub-tryout-picked]", "question, limit, repo")
      assert has_element?(view, "#{@fields} input[name='form[args][question]']")
      assert has_element?(view, "#{@fields} input[name='form[args][limit]'][dir=ltr]")

      view |> form(@fields, form: %{args: %{limit: "0"}}) |> render_submit()
      said = render(view)
      assert said =~ "question is required."
      assert said =~ "limit is at least 1."
      [form] = attribute_words(view, @fields, "id")
      assert [["focus_first", _refused_field]] = after_submit(view, form <> "-wrapper")
      view |> form(@fields, form: %{args: %{question: "How?", limit: "many"}}) |> render_submit()
      assert render(view) =~ "limit must be a whole number."
      refute has_element?(view, "[data-testid=hub-tryout-result]")
      refute_received {:called, _name, _args}

      view
      |> form(@fields, form: %{args: %{question: "How?", limit: "3", repo: ~s(["a/b"])}})
      |> render_submit()

      render(view)
      assert has_element?(view, "[data-testid=hub-tryout-result][data-tone=ok]", "the answer")
      assert_received {:called, "ask", %{"question" => "How?", "limit" => 3, "repo" => ["a/b"]}}
      assert has_element?(view, "#{@fields} input[name='form[args][question]'][value='How?']")
    end
  end

  test "a changing tool has the same fields on its own page, and its call asks first", ctx do
    for conn <- [ctx.site_admin_conn, ctx.master_conn] do
      {:ok, view, _html} = open_hub(conn, :tool, @write)
      assert has_element?(view, "[data-testid=tool-input]", "Question · needed")
      assert has_element?(view, "[data-testid=tool-input] code", "repo")
      view |> element("[data-testid=tool-try]") |> render_click()

      try_it = fn args, run ->
        view
        |> form("#tool-try-args-form", form: %{args: args, key: "change"})
        |> render_submit(%{form: %{run: run}})

        render(view)
      end

      typed = %{args: %{question: "Now?"}, key: "change"}
      view |> form("#tool-try-args-form", form: typed) |> render_change()
      assert_close_asks(view, "tool-try-window")

      assert try_it.(%{question: ""}, "call") =~ "question is required."
      refute has_element?(view, "[data-testid=tool-try-result]")

      try_it.(%{question: "Now?"}, "dry")
      assert has_element?(view, "[data-testid=tool-try-result]", "only the server knows")

      try_it.(%{question: "Now?"}, "call")
      assert has_element?(view, "[data-testid=tool-try-result][data-tone=asked]")
      refute_received {:called, _name, _args}
    end
  end

  test "a tried call that asks first runs in its open window, and its card ends with the window",
       ctx do
    {:ok, _set} = StandIns.set_tool_policy(ctx.master, ctx.site.id, tool(ctx, @ask), :ask)

    admin = decider!(ctx)

    for {conn, person} <- [
          {log_in(build_conn_for_host(), admin), admin},
          {ctx.master_conn, ctx.master}
        ],
        {name, open, result} <- [
          {@ask, &on_hub/2, "[data-testid=hub-tryout-result]"},
          {@write, &on_page/2, "[data-testid=tool-try-result]"}
        ] do
      # The box is still open: it shows the answer by itself.
      view = open.(conn, name)
      assert has_element?(view, "#{result}[data-tone=asked]", "it waits for a person")
      assert has_element?(view, result, "when it is closed, the question ends and nothing runs")
      card = waiting(ctx)
      link = "#{result} a[href='#{Routes.decisions_path(card.id)}'][target=_blank]"
      assert has_element?(view, link, "Open its card in a new tab")
      refute_received {:called, _name, _args}

      card = answer!(card, "approved", person)
      assert card.then_text == "The call runs once in the window that asked, while it is open"
      render(view)
      assert has_element?(view, "#{result}[data-tone=ok]", "the answer")
      assert_received {:called, _name, %{"question" => "Now?"}}
      {:ok, decided, _html} = live(conn, Routes.decisions_path(card.id))
      assert render_async(decided) =~ "its answer shows there"

      # A no is said in words.
      view = open.(conn, name)
      ctx |> waiting() |> answer!("rejected", person)
      render(view)
      assert has_element?(view, "#{result}[data-tone=refused]", "A person said no")

      # The page is left: the card ends for whoever has it open, and nobody can say yes.
      view = open.(conn, name)
      card = waiting(ctx)
      {:ok, deck, _html} = live(conn, Routes.decisions_path(card.id))
      render_async(deck)
      assert has_element?(deck, "[data-testid=chosen-approve]")
      ended(card, fn -> GenServer.stop(view.pid) end)
      render_async(deck)
      refute has_element?(deck, "[data-testid=chosen-approve]")
      assert unmarked(text(deck)) =~ "The window that asked was closed, so nothing runs"

      assert {:error, _ended} =
               Scope.update(card, :answer, %{answer: %{"answer" => "approved"}}, person)

      {:ok, list, _html} = live(conn, Routes.decisions_path(card.id) <> "&tab=expired")
      render_async(list)
      assert has_element?(list, "#row-#{card.id} [data-testid=card-kind]", "Taken back")

      assert [%{outcome: :refused, reason: "window_closed", pending: nil}] =
               for(row <- calls(ctx.site.id), row.card_id == card.id, do: row)

      refute_received {:called, _name, _args}
    end
  end

  test "a record the person may see in the archive is said to be archived, any other only not found",
       ctx do
    admin = create_admin("a#{System.unique_integer([:positive])}@example.com", ctx.site.id, ["*"])
    page = create_page!(site_id: ctx.site.id)
    theirs = create_page!(site_id: create_site!().id)
    for one <- [page, theirs], do: Ash.destroy!(one, authorize?: false, tenant: one.site_id)

    for conn <- [log_in(build_conn_for_host(), admin), ctx.master_conn] do
      {:ok, view, _html} = open_hub(conn, :tool, "runtime:page:destroy")
      view |> element("[data-testid=tool-try]") |> render_click()

      said = fn id, run ->
        view
        |> form("#tool-try-args-form", form: %{args: %{id: id}, key: "change"})
        |> render_submit(%{form: %{run: run}})

        render(view)
        view |> element("[data-testid=tool-try-result]") |> render()
      end

      for run <- ["call", "dry"] do
        assert said.(page.id, run) =~ "This record is archived"

        for id <- [theirs.id, Ecto.UUID.generate()] do
          html = said.(id, run)
          assert html =~ "No record of this id is here"
          refute html =~ "archived"
        end
      end
    end
  end

  test "a tried card ends when its window is closed or its box goes on to something else", ctx do
    {:ok, _set} = StandIns.set_tool_policy(ctx.master, ctx.site.id, tool(ctx, @ask), :ask)

    for conn <- [log_in(build_conn_for_host(), decider!(ctx)), ctx.master_conn] do
      window = on_page(conn, @write)
      ended(waiting(ctx), fn -> render_click(window, "close_window", %{"id" => ToolTry.id()}) end)
      refute has_element?(window, "[data-testid=tool-try-result]")

      hub = on_hub(conn, @ask)

      ended(waiting(ctx), fn ->
        hub |> element("[data-testid=hub-tryout-tool]") |> render_click()
      end)

      refute has_element?(hub, "[data-testid=hub-tryout-result]")
    end

    refute_received {:called, _name, _args}
  end

  test "a yes the page did not take before its window was closed runs nothing", ctx do
    admin = decider!(ctx)

    {:ok, caller} =
      Caller.builder(%{user: admin, site_id: ctx.site.id, group: "dev", read_only: false})

    {:asked, %{card: card_id}} =
      Call.run(caller, @write, %{"question" => "Now?"}, tried_on: :tool)

    ctx |> waiting() |> answer!("approved", admin)
    beside = TriedCard.watch(card_id, ctx.site.id)
    ref = Process.monitor(beside)
    :ok = TriedCard.left(beside)
    assert_receive {:DOWN, ^ref, :process, ^beside, _reason}

    assert [%{outcome: :refused, reason: "window_closed", ran_at: %DateTime{}}] =
             for(row <- calls(ctx.site.id), row.card_id == card_id, do: row)

    assert Ash.get!(Wait, card_id, authorize?: false, tenant: ctx.site.id).state == :answered
    assert Call.card_status(caller, card_id) == {:done, :refused}
    refute_received {:called, _name, _args}
  end

  test "a card whose server is removed can't happen any more, says why and takes no answer",
       ctx do
    other = create_site!()
    theirs = docs!(ctx.outside, ctx.master, other.id)
    :ok = MishkaAutomation.Test.Engine.drain()

    {:ok, caller} =
      Caller.builder(%{user: ctx.master, site_id: other.id, group: "dev", read_only: false})

    {:asked, %{card: their_card}} = Call.run(caller, @write, %{"question" => "Ours?"})

    admin = decider!(ctx)

    for {conn, person} <- [
          {log_in(build_conn_for_host(), admin), admin},
          {ctx.master_conn, ctx.master}
        ] do
      box = on_page(conn, @write)
      card = waiting(ctx)
      {:ok, deck, _html} = live(conn, Routes.decisions_path(card.id))
      render_async(deck)
      assert has_element?(deck, "[data-testid=chosen-approve]")

      [server] =
        for %{removed_at: nil} = row <-
              Ash.read!(HubServer, authorize?: false, tenant: ctx.site.id),
            do: row

      server
      |> Ash.Changeset.for_update(:remove, %{why: "Not used"},
        actor: ctx.site_admin,
        tenant: ctx.site.id
      )
      |> Ash.update!()

      why = ~s(The call can't happen any more: its server "Docs" was removed)
      send(deck.pid, :sync)
      render_async(deck)
      assert deck |> render() |> LazyHTML.from_fragment() |> LazyHTML.text() |> unmarked() =~ why
      refute has_element?(deck, "[data-testid=chosen-approve]")

      assert {:error, _ended} =
               Scope.update(card, :answer, %{answer: %{"answer" => "approved"}}, person)

      {:ok, ended, _html} = live(conn, Routes.decisions_path(card.id) <> "&tab=expired")
      render_async(ended)

      assert has_element?(
               ended,
               "#row-#{card.id} [data-testid=card-kind]",
               "Can't happen any more"
             )

      assert has_element?(ended, "[data-testid=drawer-gone]", "nobody can answer it any more")

      render(box)
      result = "[data-testid=tool-try-result][data-tone=refused]"
      assert has_element?(box, result, "The server of this tool was removed")

      assert [%{outcome: :refused, reason: "server_removed", pending: nil}] =
               for(row <- calls(ctx.site.id), row.card_id == card.id, do: row)

      docs!(ctx.outside, ctx.site_admin, ctx.site.id)
      :ok = MishkaAutomation.Test.Engine.drain()
    end

    # Another site's server of the same name keeps its card.
    assert Ash.get!(Wait, their_card, authorize?: false, tenant: other.id).state == :open
    assert Ash.reload!(theirs, authorize?: false).removed_at == nil
    refute_received {:called, _name, _args}
  end

  test "the card of a workflow's step ends the same way when its server is removed", ctx do
    admin = decider!(ctx)
    project = create_project!(actor: admin, tenant: ctx.site.id)

    step = %{
      "id" => "use",
      "group" => "g",
      "type" => "cms.tool_call",
      "name" => "Use",
      "settings" => %{"tool" => @write, "args" => %{"question" => "Now?"}}
    }

    draft = %{
      "meta" => %{"name" => "Ask the docs"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "g", "name" => "g"}],
      "steps" => [step]
    }

    opts = [actor: admin, tenant: ctx.site.id]
    workflow = published_workflow!(%{project_id: project.id, draft: draft}, opts)
    run = start_run!(%{workflow_id: workflow.id}, opts)
    :ok = MishkaAutomation.Test.Engine.drain()
    [card] = opts |> MishkaAutomation.list_waits!() |> Enum.filter(&(&1.run_id == run.id))
    conns = [log_in(build_conn_for_host(), admin), ctx.master_conn]

    decks =
      for conn <- conns do
        {:ok, deck, _html} = live(conn, Routes.decisions_path(card.id))
        render_async(deck)
        assert has_element?(deck, "[data-testid=chosen-approve]")
        deck
      end

    ctx.server
    |> Ash.Changeset.for_update(:remove, %{why: "Not used"},
      actor: ctx.site_admin,
      tenant: ctx.site.id
    )
    |> Ash.update!()

    :ok = MishkaAutomation.Test.Engine.drain()

    for deck <- decks do
      render_async(deck)
      refute has_element?(deck, "[data-testid=chosen-approve]")
    end

    for conn <- conns do
      {:ok, ended, _html} = live(conn, Routes.decisions_path(card.id) <> "&tab=expired")
      render_async(ended)
      kind = "#row-#{card.id} [data-testid=card-kind]"
      assert has_element?(ended, kind, "Can't happen any more")

      assert has_element?(
               ended,
               "[data-testid=drawer-gone]",
               words(~s(server "Docs" was removed))
             )
    end
  end

  defp calls(site_id), do: Ash.read!(HubCall, authorize?: false, tenant: site_id)

  defp docs!(outside, actor, site_id) do
    HubServer
    |> Ash.Changeset.for_create(
      :add,
      %{name: "Docs", url: outside.url, auth: "none", prefix: "docs", group: "dev"},
      actor: actor,
      tenant: site_id
    )
    |> Ash.create!()
  end

  defp decider!(ctx) do
    create_admin("d#{System.unique_integer([:positive])}@example.com", ctx.site.id, [
      "admin:dashboard:automation:*"
    ])
  end

  defp on_hub(conn, name) do
    view = try_named(conn, name)
    view |> form(@fields, form: %{args: %{question: "Now?"}}) |> render_submit()
    render(view)
    view
  end

  defp on_page(conn, name) do
    {:ok, view, _html} = open_hub(conn, :tool, name)
    view |> element("[data-testid=tool-try]") |> render_click()

    view
    |> form("#tool-try-args-form", form: %{args: %{question: "Now?"}, key: "change"})
    |> render_submit(%{form: %{run: "call"}})

    render(view)
    view
  end

  defp waiting(ctx) do
    [card] =
      for %{state: :open} = card <- Ash.read!(Wait, authorize?: false, tenant: ctx.site.id),
          do: card

    card
  end

  # Runs `leave` and waits until the card said that it ended.
  defp ended(card, leave) do
    id = card.id
    [topic] = MishkaAutomation.Topics.cards(card.site_id)
    :ok = Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, topic)
    leave.()

    assert_receive %Phoenix.Socket.Broadcast{payload: %{data: %Wait{id: ^id, state: :taken_back}}}

    :ok = Phoenix.PubSub.unsubscribe(MishkaCmsCore.PubSub, topic)
  end

  defp text(view), do: view |> render() |> LazyHTML.from_fragment() |> LazyHTML.text()

  defp answer!(card, answer, person) do
    given =
      Map.merge(
        %{"answer" => answer},
        if(answer == "rejected", do: %{"note" => "No."}, else: %{})
      )

    {:ok, card} = Scope.update(card, :answer, %{answer: given}, person)
    card
  end

  test "a tool that cannot be tried says why, and where to go on", ctx do
    why = "[data-testid=hub-tryout-why]"
    way = "[data-testid=hub-tryout-way]"

    view = try_named(ctx.site_admin_conn, @write)
    assert has_element?(view, why, "this box only reads")
    assert has_element?(view, "#{way}[href='#{Routes.tool_path(@write)}']")
    refute render(view) =~ "An agent would try other words"

    {:ok, _set} = StandIns.set_tool_policy(ctx.master, ctx.site.id, tool(ctx, @ask), :never)
    view = try_named(ctx.site_admin_conn, @ask)
    assert has_element?(view, why, "It is set to Never on this site")

    {:ok, _set} = StandIns.set_tool_policy(ctx.master, ctx.site.id, tool(ctx, @ask), nil)
    {:ok, _set} = StandIns.set_tool(ctx.master, ctx.site.id, tool(ctx, @ask), false)
    assert has_element?(try_named(ctx.site_admin_conn, @ask), why, "turned off in the Library")

    {:ok, _set} = StandIns.set_tool(ctx.master, ctx.site.id, tool(ctx, @ask), nil)
    Ash.Seed.update!(ctx.server, %{auth: "oauth"})
    view = try_named(ctx.site_admin_conn, @ask)
    assert has_element?(view, why, words(~s("Docs" wants your own sign-in)))
    assert has_element?(view, "#{way}[href='#{Routes.hub_server_path(ctx.server.id)}']")

    {:ok, page, _html} = open_hub(ctx.site_admin_conn, :tool, @write)
    page |> element("[data-testid=tool-try]") |> render_click()

    page
    |> form("#tool-try-args-form", form: %{args: %{question: "Now?"}, key: "change"})
    |> render_submit(%{form: %{run: "call"}})

    render(page)
    assert has_element?(page, "[data-testid=tool-try-result]", words("wants your own sign-in"))

    Ash.Seed.update!(ctx.server, %{auth: "none", health: :paused})
    assert has_element?(try_named(ctx.site_admin_conn, @ask), why, words(~s("Docs" is paused)))
  end

  test "a tool the person may not use is told as one that does not exist", ctx do
    said = fn conn, name ->
      view = try_named(conn, name)
      refute has_element?(view, "[data-testid=hub-tryout-way]")

      view
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("[data-testid=hub-tryout-why]")
      |> LazyHTML.text()
      |> String.trim()
    end

    all = Catalog.tools()
    [%{name: master_only} | _more] = all -- Catalog.seen_by(all, ctx.site_admin)
    nobody = said.(ctx.site_admin_conn, "outside:docs:no_such_tool")
    assert nobody == "It is not a tool you may use here."
    assert said.(ctx.site_admin_conn, master_only) == nobody
  end

  test "a tool whose action asks for a permission names it on its page, in Try it and in What I get",
       ctx do
    reads? = &(&1.derived and &1.risk == :read and &1.needs == [] and Tools.asked_for(&1) != [])
    tool = Enum.find(Catalog.seen_by(Catalog.tools(), ctx.site_admin), reads?)
    permissions = Tools.asked_for(tool)
    needs = Tools.needs_words(permissions)

    person =
      create_user_with_permissions!(
        ["admin:dashboard:automation:library", "admin:dashboard:automation:hub:keys"],
        site_id: ctx.site.id
      )

    conn = log_in(build_conn_for_host(), person)

    {:ok, page, _html} = live(conn, Routes.tool_path(tool.name))
    assert has_element?(page, "[data-testid=tool-need]", words(needs))
    refute has_element?(page, "[data-testid=tool-facts]", "Signed in")

    view = try_named(conn, tool.name)
    why = view |> element("[data-testid=hub-tryout-why]") |> render() |> unmarked()
    assert why =~ "It needs #{needs}, and you do not hold it."

    Hub.hub_mcp!(
      key: "shop",
      name: "Shop helper",
      tools: [tool.name],
      actor: ctx.site_admin,
      tenant: ctx.site.id
    )

    {:ok, view} = McpPage.read(ctx.site_admin, "shop")
    assert [%{gets: :no, why: {:needs, ^permissions}}] = McpPage.what_gets(view, person)
  end

  defp tool(ctx, name), do: Tools.of(name, ctx.site.id)
end
