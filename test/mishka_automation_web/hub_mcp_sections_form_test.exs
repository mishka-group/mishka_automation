# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.HubMcpSectionsFormTest do
  @moduledoc """
  The New MCP and Edit windows pick whole extensions, groups and outside servers (ADR 0035): each
  chip says how
  many tools it brings in, a site admin never sees "Include master-only tools" and a forged one is
  refused, Leave out shows once a section is picked, a tool a picked section holds is greyed, and
  Edit opens with the same picks.
  """
  use MishkaAutomation.Test.HubPageCase

  alias MishkaAutomation.Hub.Catalog
  alias MishkaAutomation.{HubMcp, HubServer}
  alias MishkaAutomation.Test.OutsideServer
  alias MishkaAutomationWeb.Templates.SectionsPick

  defp open_new(view) do
    view |> element("[data-testid=hub-mcp-new]") |> render_click()
    render_async(view)
    view
  end

  defp chip(field, value),
    do:
      "[data-testid=sections-pick][data-field=#{field}] [data-testid=sections-pick-chip][data-value='#{value}']"

  defp press(view, field, value) do
    view |> element(chip(field, value)) |> render_click()
    render(view)
  end

  defp save(view, params),
    do: view |> form("[id^=hub-mcp-form] form") |> render_submit(%{"form" => params})

  defp first_chip(ctx, field, user, master_tools? \\ false) do
    Catalog.tools()
    |> Catalog.on_site(ctx.site.id)
    |> Catalog.seen_by(user)
    |> SectionsPick.chips(field, master_tools?)
    |> hd()
  end

  defp made(ctx), do: Ash.read!(HubMcp, tenant: ctx.site.id, authorize?: false)

  test "a site admin picks a whole extension by its chip, with its count, and no master tick",
       ctx do
    %{value: app, count: count} = first_chip(ctx, :apps, ctx.site_admin)

    {:ok, view, _html} = open_hub(ctx.site_admin_conn)
    open_new(view)

    assert has_element?(view, chip(:apps, app) <> "[data-count='#{count}'][aria-pressed=false]")
    assert has_element?(view, "[data-testid=sections-pick][data-field=tool_groups]")
    refute has_element?(view, ~s(input[name="form[master_tools]"]))
    refute has_element?(view, "[id$=-excludes-pick]")

    press(view, :apps, app)
    assert has_element?(view, chip(:apps, app) <> "[aria-pressed=true]")
    assert has_element?(view, "[id$=-excludes-pick]")

    save(view, %{"name" => "Whole", "key" => "whole", "access" => "staff"})
    assert_redirect(view)

    assert [%HubMcp{key: "whole", tools: [], master_tools: false} = mcp] = made(ctx)
    assert Enum.map(mcp.apps, &Atom.to_string/1) == [app]
  end

  test "a master picks a whole group and includes master-only tools", ctx do
    %{value: group} = first_chip(ctx, :tool_groups, ctx.master, true)

    {:ok, view, _html} = open_hub(ctx.master_conn)
    open_new(view)

    assert has_element?(view, ~s(input[name="form[master_tools]"]))
    press(view, :tool_groups, group)

    save(view, %{
      "name" => "Grouped",
      "key" => "grouped",
      "access" => "staff",
      "master_tools" => "true"
    })

    assert_redirect(view)

    assert [%HubMcp{key: "grouped", tool_groups: [^group], master_tools: true}] = made(ctx)
  end

  test "a site admin's forged master tick never saves", ctx do
    %{value: app} = first_chip(ctx, :apps, ctx.site_admin)

    {:ok, view, _html} = open_hub(ctx.site_admin_conn)
    open_new(view)
    press(view, :apps, app)

    view
    |> element("[id^=hub-mcp-form] form")
    |> render_submit(%{
      "form" => %{
        "name" => "Forged",
        "key" => "forged",
        "access" => "staff",
        "apps" => [app],
        "master_tools" => "true"
      }
    })

    assert Enum.all?(made(ctx), &(&1.master_tools == false))
  end

  test "leave-outs that take out every tool it holds are refused, and nothing is made", ctx do
    # The smallest extension, so its leave-outs stay under the MCP's 200 and only the emptied
    # check answers.
    %{value: app} =
      Catalog.tools()
      |> Catalog.on_site(ctx.site.id)
      |> Catalog.seen_by(ctx.site_admin)
      |> SectionsPick.chips(:apps, false)
      |> Enum.min_by(& &1.count)

    names =
      for tool <-
            Catalog.tools() |> Catalog.on_site(ctx.site.id) |> Catalog.seen_by(ctx.site_admin),
          Atom.to_string(tool.app) == app,
          do: tool.name

    {:ok, view, _html} = open_hub(ctx.site_admin_conn)
    open_new(view)
    press(view, :apps, app)

    view
    |> element("[id^=hub-mcp-form] form")
    |> render_submit(%{
      "form" => %{
        "name" => "Emptied",
        "key" => "emptied",
        "access" => "staff",
        "apps" => [app],
        "excludes" => names
      }
    })

    assert has_element?(
             view,
             "[id$=-excludes-pick] > [data-testid=tools-pick-errors][role=alert]",
             "These leave-outs take out every tool"
           )

    refute has_element?(
             view,
             "[id$=-tools-pick] [data-testid=tools-pick-errors]",
             "These leave-outs take out every tool"
           )

    assert made(ctx) == []
  end

  # The marks of the form's search boxes as a browser posts them while the box of `focused` has
  # the focus: every mark in the form's order, that one "1", the rest "", decoded as Plug does.
  defp marks_posted(view, focused) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("[id^=hub-mcp-form] form input[type=hidden][id$=-searching]")
    |> Enum.map_join("&", fn mark ->
      [id] = LazyHTML.attribute(mark, "id")
      [name] = LazyHTML.attribute(mark, "name")
      URI.encode_www_form(name) <> "=" <> ((id == focused && "1") || "")
    end)
    |> Plug.Conn.Query.decode()
  end

  test "Enter in any picker's search box makes nothing, with a whole extension and Leave out shown",
       ctx do
    %{value: app} = first_chip(ctx, :apps, ctx.site_admin)

    {:ok, view, _html} = open_hub(ctx.site_admin_conn)
    open_new(view)
    press(view, :apps, app)
    assert has_element?(view, "[id$=-excludes-pick] [data-testid=tools-pick-search]")

    marks =
      view
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("[id^=hub-mcp-form] form [data-testid$=-pick-search]")
      |> Enum.map(fn box ->
        [focus] = LazyHTML.attribute(box, "phx-focus")
        [mark] = Regex.run(~r/#([\w-]+-searching)/, focus, capture: :all_but_first)
        mark
      end)

    assert Enum.any?(marks, &String.ends_with?(&1, "-tools-pick-searching"))
    assert Enum.any?(marks, &String.ends_with?(&1, "-excludes-pick-searching"))

    fields = %{"name" => "Early", "key" => "early", "access" => "staff", "apps" => [app]}

    for mark <- marks do
      view
      |> element("[id^=hub-mcp-form] form")
      |> render_submit(Map.put(marks_posted(view, mark), "form", fields))

      assert made(ctx) == [], "Enter in #{mark} made the MCP"
      assert has_element?(view, "#hub-mcp-window")
    end

    view
    |> element("[id^=hub-mcp-form] form")
    |> render_submit(Map.put(marks_posted(view, nil), "form", fields))

    assert_redirect(view)
    assert [%HubMcp{key: "early"}] = made(ctx)
  end

  test "a tool the picked extension holds is greyed in the tool list", ctx do
    %{value: app} = first_chip(ctx, :apps, ctx.site_admin)

    %{name: name} =
      Catalog.tools()
      |> Catalog.on_site(ctx.site.id)
      |> Catalog.seen_by(ctx.site_admin)
      |> Enum.find(&(Atom.to_string(&1.app) == app))

    row = "[id$=-tools-pick] [data-testid=tools-pick-row][data-tool='#{name}']"

    {:ok, view, _html} = open_hub(ctx.site_admin_conn)
    open_new(view)

    view
    |> element("[id$=-tools-pick] [data-testid=tools-pick-search]")
    |> render_change(%{"tools_q" => name})

    assert has_element?(view, row <> "[data-in-section=false]")

    press(view, :apps, app)
    assert has_element?(view, row <> "[data-in-section=true]")
  end

  test "Edit opens with the same whole extensions and leave-outs", ctx do
    %{value: app} = first_chip(ctx, :apps, ctx.site_admin)

    mcp =
      MishkaAutomation.Test.Hub.hub_mcp!(
        key: "kept",
        tools: [],
        apps: [String.to_existing_atom(app)],
        excludes: ["runtime:*"],
        actor: ctx.site_admin,
        tenant: ctx.site.id
      )

    {:ok, view, _html} = open_hub(ctx.site_admin_conn, :mcp, mcp)
    view |> element("[data-testid=hub-mcp-head-edit]") |> render_click()
    render_async(view)

    assert has_element?(view, chip(:apps, app) <> "[aria-pressed=true]")
    assert has_element?(view, ~s([id$=-excludes-pick] input[type=hidden][value="runtime:*"]))
  end

  defp server!(site, prefix, tools) do
    Ash.Seed.seed!(HubServer, %{
      site_id: site.id,
      name: String.capitalize(prefix),
      url: "https://#{prefix}.example.com/mcp",
      auth: "none",
      prefix: prefix,
      health: :healthy,
      tools: Enum.map(tools, &%{"name" => &1, "annotations" => %{"readOnlyHint" => true}})
    })
  end

  test "a site admin picks a whole outside server by its chip, with its count", ctx do
    crm = server!(ctx.site, "crm", ["find_contact", "find_deal"])
    :ok = OutsideServer.confirm!("outside:crm:find_contact", ctx.master, ctx.site.id)
    _elsewhere = server!(create_site!(), "elsewhere", ["find"])

    {:ok, view, _html} = open_hub(ctx.site_admin_conn)
    open_new(view)

    assert has_element?(
             view,
             chip(:servers, crm.id) <> "[data-count='2'][aria-pressed=false]",
             "Crm"
           )

    refute has_element?(view, "[data-testid=sections-pick][data-field=servers]", "Elsewhere")

    row = "[id$=-tools-pick] [data-testid=tools-pick-row][data-tool='outside:crm:find_contact']"

    view
    |> element("[id$=-tools-pick] [data-testid=tools-pick-search]")
    |> render_change(%{"tools_q" => "find_contact"})

    assert has_element?(view, row <> "[data-in-section=false]")

    press(view, :servers, crm.id)
    assert has_element?(view, chip(:servers, crm.id) <> "[aria-pressed=true]")
    assert has_element?(view, row <> "[data-in-section=true]")
    assert has_element?(view, "[id$=-excludes-pick]")

    save(view, %{"name" => "Outside", "key" => "outside", "access" => "staff"})
    assert_redirect(view)

    assert [%HubMcp{key: "outside", tools: [], servers: [id]}] = made(ctx)
    assert id == crm.id
  end

  test "Edit opens with the same whole servers", ctx do
    crm = server!(ctx.site, "crm", ["find_contact"])
    :ok = OutsideServer.confirm!("outside:crm:find_contact", ctx.master, ctx.site.id)

    mcp =
      MishkaAutomation.Test.Hub.hub_mcp!(
        key: "kept",
        tools: [],
        servers: [crm.id],
        actor: ctx.site_admin,
        tenant: ctx.site.id
      )

    {:ok, view, _html} = open_hub(ctx.site_admin_conn, :mcp, mcp)
    view |> element("[data-testid=hub-mcp-head-edit]") |> render_click()
    render_async(view)

    assert has_element?(view, chip(:servers, crm.id) <> "[aria-pressed=true]")
  end
end
