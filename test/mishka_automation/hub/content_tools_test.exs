# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.ContentToolsTest do
  @moduledoc """
  The CMS's own content on the hub (#178, #179): the core runtime's and the page builder's
  operations are in the `content` group, their reads in `read`, all of them in `all`, and each
  call runs as the caller: a site admin and a master on the key's site work, a user of another
  site reads nothing of it and changes nothing. A builder change through the hub is a draft
  with the agent's name in History, and its undo puts the draft back byte for byte.
  """
  # The settings cache is the node's, and the builder's editor sessions are named processes.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Hub.{Call, Caller, Catalog, Tool}
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Tools
  alias MishkaCmsBuilder.{EditorSession, HistoryEvent}
  alias MishkaCmsCore.Install.Extensions
  alias MishkaCmsCore.Runtime.Authoring.{Drafts, Tree}
  alias MishkaCmsCore.Runtime.Authoring.Tree.Serializer
  alias MishkaCmsCore.Runtime.Page

  @moduletag :capture_log
  @pages "admin:dashboard:runtime:page"

  setup do
    {:ok, tree} = Tree.parse(~s(<div id="root"><h1>Contact Us</h1><p>Say hello</p></div>))
    {:ok, template} = Serializer.to_heex(tree)

    site = create_site!()
    other = create_site!()

    for id <- [site.id, other.id],
        do: :ok = Extensions.mark_installed!(id, :mishka_automation, "0.0.1")

    page = create_page!(site_id: site.id, template: template)
    theirs = create_page!(site_id: other.id, template: template)

    on_exit(fn ->
      for token <- MishkaCmsBuilder.States.EditorSessionState.tokens(),
          do: EditorSession.close(token)
    end)

    %{
      site: site,
      other: other,
      page: page,
      theirs: theirs,
      admin: create_user_with_permissions!([@pages], site_id: site.id),
      stranger: create_user_with_permissions!([@pages], site_id: other.id),
      master: create_user_with_permissions!(["*"]),
      owner: create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    }
  end

  defp caller(user, site_id, group \\ "content") do
    {:ok, caller} =
      Caller.builder(%{
        user: user,
        site_id: site_id,
        group: group,
        read_only: false,
        client_name: "Claude Code"
      })

    caller
  end

  defp alone!(ctx, site_id, name) do
    owner =
      if site_id == ctx.site.id,
        do: ctx.owner,
        else: create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site_id)

    {:ok, _} = StandIns.set_tool_policy(owner, site_id, Tools.of(name), :alone)
  end

  defp names(caller, group), do: caller |> Catalog.for(group) |> Enum.map(& &1.name)

  defp ids(answer), do: for(%{"id" => id} <- answer["records"], do: id)

  describe "the groups" do
    test "content holds the runtime's and the builder's tools, read their reads, all of them",
         ctx do
      content = names(caller(ctx.master, ctx.site.id), "content")
      read = names(caller(ctx.master, ctx.site.id, "read"), "read")
      all = names(caller(ctx.master, ctx.site.id, "all"), "all")
      dev = names(caller(ctx.master, ctx.site.id, "dev"), "dev")

      for name <- ~w(runtime:page:create runtime:page:update runtime:page_draft:publish
                     runtime:layout:read runtime:redirect:update builder:document:read
                     builder:document:apply builder:document:undo builder:template:create) do
        assert name in content and name in all, "#{name} is not in content and all"
        refute name in dev
      end

      for name <- ~w(runtime:page:read runtime:component:read builder:document:read),
          do: assert(name in read, "#{name} is not in read")

      for name <- ~w(runtime:page:create builder:document:apply),
          do: refute(name in read, "#{name} changes something, yet is in read")
    end

    test "find_tools \"page\" finds the runtime's page tools for a user with the pages permission and none without",
         ctx do
      found = ctx.admin |> caller(ctx.site.id) |> Catalog.find("content", "page")
      assert "runtime:page:read" in Enum.map(found, & &1.name)

      without =
        create_user_with_permissions!(["admin:dashboard:automation:workflow"],
          site_id: ctx.site.id
        )

      found = without |> caller(ctx.site.id) |> Catalog.find("content", "page")
      refute Enum.any?(found, &String.starts_with?(&1.name, "runtime:page"))
    end
  end

  test "a tool that writes a page in one language takes the language and says so", ctx do
    caller = caller(ctx.master, ctx.site.id)

    for name <-
          ~w(runtime:page:create runtime:page:update runtime:page_draft:create runtime:page_draft:update) do
      {:ok, tool} = Catalog.describe(caller, "content", name)
      language = Tool.schema(tool)["properties"]["input"]["properties"]["language"]

      assert %{"description" => described} = language, "#{name} takes no language"
      assert described =~ ~r/language/i
      assert tool.summary =~ ~r/language/i, "#{name} does not say it takes a language"
    end
  end

  describe "the runtime's pages" do
    test "a site admin and a master read and change the key site's page", ctx do
      alone!(ctx, ctx.site.id, "runtime:page:update")

      for user <- [ctx.admin, ctx.master] do
        assert {:ok, read} = Call.run(caller(user, ctx.site.id), "runtime:page:read", %{})
        assert ctx.page.id in ids(read)
        refute ctx.theirs.id in ids(read)

        title = "Changed by #{user.id}"

        assert {:ok, %{"title" => ^title}} =
                 Call.run(caller(user, ctx.site.id), "runtime:page:update", %{
                   "id" => ctx.page.id,
                   "input" => %{"title" => title}
                 })
      end
    end

    test "a user of another site neither reads nor changes it, on its own key or on this site's",
         ctx do
      alone!(ctx, ctx.other.id, "runtime:page:update")
      alone!(ctx, ctx.site.id, "runtime:page:update")

      assert {:ok, read} = Call.run(caller(ctx.stranger, ctx.other.id), "runtime:page:read", %{})
      refute ctx.page.id in ids(read)

      update = %{"id" => ctx.page.id, "input" => %{"title" => "Taken"}}

      assert {:failed, _sentence} =
               Call.run(caller(ctx.stranger, ctx.other.id), "runtime:page:update", update)

      assert {refused_or_failed, _why} =
               Call.run(caller(ctx.stranger, ctx.site.id), "runtime:page:update", update)

      assert refused_or_failed in [:refused, :failed]

      assert Ash.get!(Page, ctx.page.id, action: :master_get, authorize?: false).title ==
               ctx.page.title
    end
  end

  test "every runtime read runs for a site admin and a master on the key's site, and shows another site's user nothing of it",
       ctx do
    reads =
      for %{name: "runtime:" <> _, risk: :read} = tool <- Catalog.tools(),
          do: {tool.name, hd(tool.needs)}

    assert length(reads) >= 6
    admin = create_user_with_permissions!(Enum.map(reads, &elem(&1, 1)), site_id: ctx.site.id)
    stranger = create_user_with_permissions!(Enum.map(reads, &elem(&1, 1)), site_id: ctx.other.id)

    for {name, _need} <- reads, user <- [admin, ctx.master] do
      assert {:ok, %{"records" => _rows, "more" => _more}} =
               Call.run(caller(user, ctx.site.id), name, %{}),
             "#{name} did not run for #{user.email}"
    end

    assert {:ok, read} = Call.run(caller(stranger, ctx.other.id), "runtime:page:read", %{})
    assert ctx.theirs.id in ids(read)
    refute ctx.page.id in ids(read)

    for {name, _need} <- reads,
        do: assert({:refused, :not_found} = Call.run(caller(stranger, ctx.site.id), name, %{}))
  end

  describe "the builder" do
    defp read!(caller, page, more \\ %{}) do
      assert {:ok, document} =
               Call.run(caller, "builder:document:read", %{
                 "input" => Map.merge(%{"source" => "page", "id" => page.id}, more)
               })

      document
    end

    defp title_id(document) do
      [_, h1_id] = Regex.run(~r/<h1 data-node-id="(n[a-z0-9]{8})">/, document["heex"])
      Enum.find_value(document["texts"], &(&1["parent_id"] == h1_id && &1["node_id"]))
    end

    defp heading(caller, page, document, words, more \\ %{}) do
      Call.run(caller, "builder:document:apply", %{
        "input" =>
          Map.merge(
            %{
              "source" => "page",
              "id" => page.id,
              "label" => "Hero title",
              "ops" => [%{"kind" => "set_text", "node_id" => title_id(document), "text" => words}]
            },
            more
          )
      })
    end

    defp draft(draft_id, actor),
      do: "page" |> Drafts.get(draft_id, actor) |> elem(1) |> Map.fetch!(:template)

    test "an apply writes a draft with the agent's name in History, and undo restores it", ctx do
      alone!(ctx, ctx.site.id, "builder:document:undo")

      for user <- [ctx.admin, ctx.master] do
        hub = caller(user, ctx.site.id)

        assert {:ok, %{"history_id" => history_id, "draft_id" => draft_id}} =
                 heading(hub, ctx.page, read!(hub, ctx.page), "Welcome")

        assert draft(draft_id, user) =~ "Welcome"

        row = Ash.get!(HistoryEvent, history_id, authorize?: false, tenant: ctx.site.id)
        assert {row.author_type, row.backend, row.author_id} == {:agent, "Claude Code", user.id}

        assert {:ok, %{"draft_id" => ^draft_id}} =
                 Call.run(hub, "builder:document:undo", %{
                   "input" => %{
                     "source" => "page",
                     "id" => ctx.page.id,
                     "history_id" => history_id
                   }
                 })

        assert draft(draft_id, user) == ctx.page.template
      end

      assert Ash.get!(Page, ctx.page.id, action: :master_get, authorize?: false).template ==
               ctx.page.template
    end

    test "a user of another site cannot read or change the page", ctx do
      hub = caller(ctx.stranger, ctx.other.id)

      assert {:failed, _sentence} =
               Call.run(hub, "builder:document:read", %{
                 "input" => %{"source" => "page", "id" => ctx.page.id}
               })

      document = read!(caller(ctx.admin, ctx.site.id), ctx.page)
      assert {:failed, _sentence} = heading(hub, ctx.page, document, "Taken")
    end
  end
end
