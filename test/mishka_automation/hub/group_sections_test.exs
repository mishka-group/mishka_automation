# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.GroupSectionsTest do
  @moduledoc """
  An MCP that holds whole sections (`holds: :sections`, ADR 0035): every tool of its `apps` and
  `tool_groups`, now and later, its hand-picked `tools`, less its `excludes` (names or patterns);
  a master's tool comes in by a section only with `master_tools`; a whole outside server
  (`servers`) holds every tool of it, a tool it lists later too.
  """
  use ExUnit.Case, async: true

  alias MishkaAutomation.Hub.Group

  defp group(attrs) do
    {:ok, group} = Group.builder(Map.merge(%{key: "sect", label: "Sections"}, Map.new(attrs)))
    group
  end

  defp tool(name, app, attrs \\ []),
    do: Map.merge(%{name: name, app: app, group: nil, open_to: :staff}, Map.new(attrs))

  @post %{name: "blog:blog_post:read", app: :mishka_blog, group: nil, open_to: :staff}
  @page %{name: "document:page:read", app: :mishka_document, group: nil, open_to: :staff}
  @run %{name: "runtime:page:read", app: :mishka_cms_core, group: "content", open_to: :staff}
  @wipe %{
    name: "blog:blog_post:permanent_destroy",
    app: :mishka_blog,
    group: nil,
    open_to: :staff
  }
  @owner %{name: "blog:blog_post:master_read", app: :mishka_blog, group: nil, open_to: :master}

  test "a whole extension holds each of its tools, a later one too, and nothing of another" do
    group = group(holds: :sections, apps: [:mishka_blog, :mishka_document])

    assert Group.holds?(group, @post)
    assert Group.holds?(group, @page)
    assert Group.holds?(group, tool("blog:comment:read", :mishka_blog))
    refute Group.holds?(group, @run)
  end

  test "a whole group holds the tools that carry its tag" do
    group = group(holds: :sections, tool_groups: ["content"])

    assert Group.holds?(group, @run)
    refute Group.holds?(group, @post)
  end

  test "a hand-picked tool is held beside the sections" do
    group = group(holds: :sections, apps: [:mishka_document], tools: ["runtime:page:read"])

    assert Group.holds?(group, @run)
    assert Group.holds?(group, @page)
    refute Group.holds?(group, @post)
  end

  test "an exclude by name or by pattern takes a tool out of every way in" do
    group =
      group(
        holds: :sections,
        apps: [:mishka_blog, :mishka_cms_core],
        tools: ["document:page:read"],
        excludes: ["runtime:*", "blog:blog_post:permanent_destroy", "document:page:read"]
      )

    assert Group.holds?(group, @post)
    refute Group.holds?(group, @wipe)
    refute Group.holds?(group, @run)
    refute Group.holds?(group, @page)
  end

  test "an exclude holds for a picked group too" do
    group = group(holds: :picked, tools: ["blog:blog_post:read"], excludes: ["blog:*"])
    refute Group.holds?(group, @post)
  end

  test "a master's tool comes in by a section only with the tick, and when picked by hand" do
    refute Group.holds?(group(holds: :sections, apps: [:mishka_blog]), @owner)
    assert Group.holds?(group(holds: :sections, apps: [:mishka_blog], master_tools: true), @owner)

    assert Group.holds?(
             group(holds: :sections, apps: [:mishka_document], tools: [@owner.name]),
             @owner
           )
  end

  test "a whole outside server holds each of its tools, a later one too, and no other server's" do
    server = Ecto.UUID.generate()
    other = Ecto.UUID.generate()
    group = group(holds: :sections, servers: [server])

    assert Group.holds?(group, tool("outside:crm:find", nil, server_id: server))
    assert Group.holds?(group, tool("outside:crm:added_later", nil, server_id: server))
    refute Group.holds?(group, tool("outside:mail:send", nil, server_id: other))
    refute Group.holds?(group, @post)
  end

  test "an exclude takes a tool out of a whole outside server" do
    server = Ecto.UUID.generate()
    group = group(holds: :sections, servers: [server], excludes: ["outside:crm:delete_contact"])

    assert Group.holds?(group, tool("outside:crm:find", nil, server_id: server))
    refute Group.holds?(group, tool("outside:crm:delete_contact", nil, server_id: server))
  end
end
