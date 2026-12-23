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

  alias MishkaAutomation.Hub.Catalog
  alias MishkaAutomation.{HubServer, Tools}
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Test.OutsideServer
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

    server =
      HubServer
      |> Ash.Changeset.for_create(
        :add,
        %{name: "Docs", url: outside.url, auth: "none", prefix: "docs", group: "dev"},
        actor: ctx.site_admin,
        tenant: ctx.site.id
      )
      |> Ash.create!()

    :ok = MishkaAutomation.Test.Engine.drain()
    :ok = OutsideServer.confirm!(@ask, ctx.master, ctx.site.id)
    :ok = AdminSite.keep(ctx.master, ctx.site.id)
    %{server: server}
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
      view |> element("[data-testid=tool-try]") |> render_click()

      try_it = fn args, run ->
        view
        |> form("#tool-try-args-form", form: %{args: args, key: "change"})
        |> render_submit(%{form: %{run: run}})

        render(view)
      end

      assert try_it.(%{}, "call") =~ "question is required."
      refute has_element?(view, "[data-testid=tool-try-result]")

      try_it.(%{question: "Now?"}, "dry")
      assert has_element?(view, "[data-testid=tool-try-result]", "only the server knows")

      try_it.(%{question: "Now?"}, "call")
      assert has_element?(view, "[data-testid=tool-try-result][data-tone=asked]")
      refute_received {:called, _name, _args}
    end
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

  defp tool(ctx, name), do: Tools.of(name, ctx.site.id)
end
