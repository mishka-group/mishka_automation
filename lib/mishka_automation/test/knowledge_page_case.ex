# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.KnowledgePageCase do
  @moduledoc """
  The test kit of a section on the Knowledge pages (#233, #234): an extension that adds a part to
  `automation.knowledge` or `automation.knowledge.note` on `"dashboard:page_parts"`
  (`MishkaCmsCoreWeb.Live.Admin.PageParts`), or hides one on `"knowledge:sections"`, draws it in a
  LiveView test, as a master and as a site admin, in a couple of lines:

      defmodule MyExtension.KnowledgeTileTest do
        use MishkaAutomation.Test.KnowledgePageCase,
          endpoint: MyExtension.TestEndpoint,
          plugin: MyExtension.KnowledgeTile

        test "my tile is on Knowledge for both", ctx do
          for conn <- [ctx.master_conn, ctx.site_admin_conn] do
            {:ok, _view, html} = open_knowledge(conn)
            assert html =~ "Notes the shop wrote"
          end
        end

        test "my tab is on one note", ctx do
          note = note!(ctx, title: "Refund policy")
          {:ok, _view, html} = open_knowledge(ctx.site_admin_conn, :note, note, tab: "my_tab")
          assert html =~ "Refund policy"
        end
      end

  ## What each test gets

  `use` takes `endpoint:` (the project's test endpoint, `MishkaAutomation.TestEndpoint` in
  Automation's own suite) and `plugin:` (the hook to register for each test, or none). The setup
  serves the CMS on `localhost` (`MishkaCmsCore.Test.Admin.serve_localhost!/1`), marks Automation
  installed on that site, gives it the memories every site has
  (`MishkaAutomation.Knowledge.ensure_memories/1`), registers the plugin, and hands the test:

    * `site`, the site, and `master` with `master_conn`, a master signed in with that site picked;
    * `site_admin` with `site_admin_conn`, an admin of the site who reads Knowledge, adds notes
      and makes memories;
    * `memory`, the site's Site memory.

  `note!/2` keeps a note in it (or in `memory:`) through
  `MishkaAutomation.Dev.Generator.knowledge_note/1`, as the site admin unless `actor:` names
  another.

  ## Opening a page

  `open_knowledge/2,3,4` opens a page and waits until it is done with what it reads off its first
  paint, its own reads and those of the gervaz tables inside them
  (`MishkaAutomation.Test.Case.settled/1`, which a test calls after a press too):

    * `open_knowledge(conn)` or `open_knowledge(conn, :knowledge, nil, scope: "project")`;
    * `open_knowledge(conn, :note, note)`: one note (a `MishkaAutomation.KnowledgeNote` or its id),
      `tab: "versions"` for a tab.

  Assert on what the section says and does, not on its exact markup.

  ## Speed

  A page test serves `localhost`, which the node caches, so a module that uses this case runs on
  its own (`async: false`); every test makes its own rows inside its sandbox, and nothing sleeps.
  """

  use ExUnit.CaseTemplate

  alias MishkaAutomation.Dev.Generator
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Install.Extensions
  alias MishkaCmsCore.Test.{Admin, Factory}

  @admin [
    "admin:dashboard:automation:knowledge",
    "admin:dashboard:automation:knowledge:write",
    "admin:dashboard:automation:knowledge:share",
    "admin:dashboard:automation:knowledge:memory",
    "admin:dashboard:automation:project",
    "admin:dashboard:automation:library"
  ]

  using opts do
    quote do
      use MishkaAutomation.Test.Case, async: false

      import Phoenix.ConnTest
      import Phoenix.LiveViewTest
      import MishkaCmsCore.Test.Admin

      import MishkaAutomation.Test.KnowledgePageCase, only: [note!: 1, note!: 2]

      @endpoint Keyword.get(unquote(opts), :endpoint, MishkaAutomation.TestEndpoint)
      @knowledge_page_plugin Keyword.get(unquote(opts), :plugin)

      setup :serve_localhost!

      setup context do
        MishkaAutomation.Test.KnowledgePageCase.setup_knowledge(context, @knowledge_page_plugin)
      end

      defp open_knowledge(conn, page \\ :knowledge, subject \\ nil, opts \\ []) do
        {:ok, view, _html} =
          live(conn, MishkaAutomation.Test.KnowledgePageCase.path(page, subject, opts))

        {:ok, view, view |> settled() |> render()}
      end
    end
  end

  @doc """
  The permissions the case's site admin holds: Knowledge with writing, sharing (so their notes for
  the whole site need no one else's yes, #235) and memories, projects and the Library.
  """
  @spec admin_permissions() :: [String.t()]
  def admin_permissions, do: @admin

  @doc false
  @spec setup_knowledge(map(), module() | nil) :: map()
  def setup_knowledge(%{site: site}, plugin) do
    :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")
    {:ok, _made} = MishkaAutomation.Knowledge.ensure_memories(site.id)
    plugged(plugin)

    master =
      Admin.create_admin("knowledge-master-#{System.unique_integer([:positive])}@example.com")

    AdminSite.keep(master, site.id)
    master_conn = Admin.log_in(Admin.build_conn_for_host(), master)

    site_admin = Factory.create_user_with_permissions!(@admin, site_id: site.id)
    site_admin_conn = Admin.log_in(Admin.build_conn_for_host(), site_admin)

    {:ok, memory} = MishkaAutomation.Knowledge.site_memory(site.id)

    %{
      master: master,
      master_conn: master_conn,
      site_admin: site_admin,
      site_admin_conn: site_admin_conn,
      memory: memory
    }
  end

  defp plugged(nil), do: :ok

  defp plugged(plugin),
    do: :ok = MishkaAutomation.Test.Case.plug_in("dashboard:page_parts", plugin)

  @doc """
  A note kept in the context's Site memory (or `memory:`, a memory or its id) by the site admin
  (or `actor:`), through `Generator.knowledge_note/1`: `attrs` are its input (`title:`, `text:`,
  `tags:`, `scope:` and its ids).
  """
  @spec note!(map(), keyword()) :: struct()
  def note!(%{site: site, site_admin: site_admin, memory: memory}, attrs \\ []) do
    {actor, attrs} = Keyword.pop(attrs, :actor, site_admin)
    {memory, attrs} = Keyword.pop(attrs, :memory, memory)
    memory_id = (is_map(memory) && memory.id) || memory

    Generator.generate(
      Generator.knowledge_note([memory_id: memory_id] ++ attrs ++ [actor: actor, tenant: site.id])
    )
  end

  @doc """
  The address of the Knowledge page `page` (`:knowledge`, or `:note` with a note or its id), with
  `opts` in its query; see the moduledoc.
  """
  @spec path(atom(), term(), keyword()) :: String.t()
  def path(page, subject \\ nil, opts \\ [])
  def path(:knowledge, _subject, opts), do: Routes.knowledge_path(opts)
  def path(:note, %{id: id}, opts), do: path(:note, id, opts)

  def path(:note, id, opts) when is_binary(id),
    do: Routes.knowledge_note_path(id, opts[:tab])
end
