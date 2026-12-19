# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.ContentToolsTest do
  @moduledoc """
  The CMS's own content on the hub (#178, #179): the core runtime's and the page builder's
  operations are in the `content` group, their reads in `read`, all of them in `all`, and each
  call runs as the caller: a site admin and a master on the key's site work, a user of another
  site reads nothing of it and changes nothing. Every runtime write the core declares runs through
  the door for a site admin and a master, and for nobody of another site. A builder change through
  the hub is a draft with the agent's name in History, and its undo puts the draft back byte for
  byte; a site admin's own write key saves a template and edits their page, a read-only key does
  neither, and no key reaches another site.
  """
  # The settings cache is the node's, and the builder's editor sessions are named processes.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Hub.{Auth, Call, Caller, Catalog, Tool}
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Tools
  alias MishkaCmsBuilder.{AgentAccess, EditorSession, HistoryEvent}
  alias MishkaCmsCore.Install.Extensions
  alias MishkaCmsCore.Runtime.Authoring.{Drafts, Tree}
  alias MishkaCmsCore.Runtime.Authoring.Tree.Serializer
  alias MishkaCmsCore.Runtime.Page

  @moduletag :capture_log
  @pages "admin:dashboard:runtime:page"
  @keys "admin:dashboard:automation:hub:keys"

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

  defp own_key!(user, site, read_only) do
    MishkaAutomation.HubClient
    |> Ash.Changeset.for_create(
      :issue,
      %{
        name: "agent-#{System.unique_integer([:positive])}",
        group: "content",
        read_only: read_only
      },
      actor: user,
      tenant: site.id
    )
    |> Ash.create!()
  end

  defp signed_in(site, key) do
    Plug.Test.conn(:post, "/mcp/content")
    |> Plug.Conn.assign(:current_site, site)
    |> Plug.Conn.put_req_header("authorization", "Bearer " <> key.__metadata__.token)
    |> Auth.caller("content")
  end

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
      assert Enum.any?(found, &String.starts_with?(&1.name, "runtime:page"))

      without =
        create_user_with_permissions!(["admin:dashboard:automation:workflow"],
          site_id: ctx.site.id
        )

      found = without |> caller(ctx.site.id) |> Catalog.find("content", "page")
      refute Enum.any?(found, &(&1.name in ~w(runtime:page:read runtime:page:create)))

      refute Enum.any?(
               found,
               &(String.starts_with?(&1.name, "runtime:page") and &1.risk != :read)
             )
    end
  end

  test "marking one's own notifications read is a change that runs alone, and a read-only key is refused",
       ctx do
    name = "notify:notification:mark_all_read"

    assert %Tool{risk: :change, default: :alone} =
             Enum.find(Catalog.tools(), &(&1.name == name))

    assert %{risk: :change, default: :alone} =
             Enum.find(Catalog.library(ctx.site.id), &(&1.name == name))

    for user <- [ctx.admin, ctx.master] do
      assert {:ok, %{"result" => true}} = Call.run(caller(user, ctx.site.id, "all"), name, %{})

      {:ok, read_only} =
        Caller.builder(%{user: user, site_id: ctx.site.id, group: "all", read_only: true})

      assert {:refused, :not_found} = Call.run(read_only, name, %{})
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

    test "a read answers a page's versions when fields names them, as describe_tool lists them",
         ctx do
      hub = caller(ctx.admin, ctx.site.id)
      {:ok, read} = Catalog.describe(hub, "content", "runtime:page:read")
      names = Tool.schema(read)["properties"]["fields"]["items"]["enum"]
      assert Enum.all?(~w(version_count latest_version recent_versions), &(&1 in names))

      assert {:ok, _changed} =
               Call.run(hub, "runtime:page:update", %{
                 "id" => ctx.page.id,
                 "input" => %{"title" => "Versioned"}
               })

      fields = ~w(title version_count latest_version)

      assert {:ok, %{"records" => records}} =
               Call.run(hub, "runtime:page:read", %{"fields" => fields})

      assert %{"title" => "Versioned", "version_count" => count, "latest_version" => latest} =
               Enum.find(records, &(&1["id"] == ctx.page.id))

      assert count >= 1
      assert %{"version_action_name" => "update", "changes" => %{"title" => "Versioned"}} = latest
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
      for %{name: "runtime:" <> _, risk: :read, derived: false} = tool <- Catalog.tools(),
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

  describe "every runtime write" do
    @runtime ~w(admin:dashboard:runtime:page admin:dashboard:runtime:layout
                admin:dashboard:runtime:component admin:dashboard:runtime:redirect)

    # The runtime's hand-written operations; its derived actions are the core's own plugin's
    # (`MishkaCmsCore.Agent.CoreActions`), tested in the core.
    defp writes,
      do:
        for(
          %{name: "runtime:" <> _, risk: risk, derived: false} = tool <- Catalog.tools(),
          risk != :read,
          do: tool.name
        )

    defp inputs(kind) do
      n = System.unique_integer([:positive])
      page = "<div><h1>Page #{n}</h1></div>"
      layout = "<html><head><title>T</title></head><body><%= @content %></body></html>"

      case kind do
        "page" ->
          %{
            "name" => "Page #{n}",
            "title" => "Page #{n}",
            "path" => "/hub-#{n}",
            "template" => page
          }

        "page_draft" ->
          %{
            "name" => "Draft #{n}",
            "title" => "Draft #{n}",
            "path" => "/draft-#{n}",
            "template" => page
          }

        "layout" ->
          %{"name" => "Layout #{n}", "path" => "/layout-#{n}", "template" => layout}

        "layout_draft" ->
          %{"name" => "Layout draft #{n}", "path" => "/ldraft-#{n}", "template" => layout}

        "component" ->
          %{"name" => "Component #{n}", "template" => "<div>Part #{n}</div>"}

        "redirect" ->
          %{"from_path" => "/old-#{n}", "to" => "/new-#{n}", "status" => 301}
      end
    end

    defp changed("redirect"), do: %{"to" => "/changed"}
    defp changed("component"), do: %{"description" => "Changed by an agent"}
    defp changed(_kind), do: %{"description" => "Changed by an agent"}

    defp kind(name), do: name |> String.split(":") |> Enum.at(1)

    # Each write of the catalogue, run through the door as `user` on `site_id`: every create,
    # then an update of what it made, then a publish of each draft, once a person approved it.
    # Answers the ids it made.
    defp wrote_all!(user, site_id) do
      hub = caller(user, site_id)
      names = writes()

      made =
        for name <- names, String.ends_with?(name, ":create"), into: %{} do
          kind = kind(name)

          assert {:ok, %{"id" => id}} = Call.run(hub, name, %{"input" => inputs(kind)}),
                 "#{name} did not run for #{user.email}"

          {kind, id}
        end

      for name <- names, String.ends_with?(name, ":update") do
        kind = kind(name)

        assert {:ok, %{"id" => _id}} =
                 Call.run(hub, name, %{"id" => made[kind], "input" => changed(kind)}),
               "#{name} did not run for #{user.email}"
      end

      # A draft's publish asks first, whatever the Library says (the core's rule on it, kept on
      # its hand-written operation, ADR 0026 point 2); approved, it runs.
      for name <- names, String.ends_with?(name, ":publish") do
        args = %{"id" => made[kind(name)]}
        assert {:asked, _card} = Call.run(hub, name, args), "#{name} did not ask first"

        assert {:ok, _published} = Call.run(hub, name, args, asked: true),
               "#{name} did not run for #{user.email}"
      end

      made
    end

    setup ctx do
      for name <- writes(), site_id <- [ctx.site.id, ctx.other.id], do: alone!(ctx, site_id, name)
      :ok
    end

    test "the catalogue holds the runtime's writes, each callable", _ctx do
      names = writes()

      for kind <- ~w(page page_draft layout layout_draft component redirect),
          action <- ~w(create update),
          do: assert("runtime:#{kind}:#{action}" in names)

      assert "runtime:page_draft:publish" in names and "runtime:layout_draft:publish" in names
      assert length(names) >= 13
    end

    test "a site admin and a master run each on the key's site", ctx do
      admin = create_user_with_permissions!(@runtime, site_id: ctx.site.id)

      for user <- [admin, ctx.master] do
        made = wrote_all!(user, ctx.site.id)
        assert map_size(made) == 6
      end
    end

    test "a user of another site changes nothing of this site, on its own key or on this site's",
         ctx do
      admin = create_user_with_permissions!(@runtime, site_id: ctx.site.id)
      made = wrote_all!(admin, ctx.site.id)
      stranger = create_user_with_permissions!(@runtime, site_id: ctx.other.id)

      for name <- writes(), not String.ends_with?(name, ":create") do
        kind = kind(name)
        args = %{"id" => made[kind], "input" => changed(kind)}
        args = if String.ends_with?(name, ":publish"), do: Map.delete(args, "input"), else: args

        # Approved, as a draft's publish asks first: the record is still out of reach, refused
        # before it runs when the tool asks first, else by the action.
        case Call.run(caller(stranger, ctx.other.id), name, args, asked: true) do
          {:failed, _sentence} -> :ok
          {:refused, {:check, _not_there}} -> :ok
          answer -> flunk("#{name} reached another site's record: #{inspect(answer)}")
        end

        assert {:refused, :not_found} = Call.run(caller(stranger, ctx.site.id), name, args)
      end
    end
  end

  describe "the builder" do
    # The builder refuses agents on a document until a person turns them on for it
    # (`MishkaCmsBuilder.AgentAccess`), as a person does in the editor's Assistant tab.
    setup ctx do
      for page <- [ctx.page, ctx.theirs],
          do: {:ok, _on} = AgentAccess.turn_on(:page, page, ctx.master)

      :ok
    end

    test "a document whose agents are off refuses the agent, and turned on it reads", ctx do
      hub = caller(ctx.admin, ctx.site.id)
      :ok = AgentAccess.turn_off(:page, ctx.page, ctx.master)

      assert {:failed, _forbidden} =
               Call.run(hub, "builder:document:read", %{
                 "input" => %{"source" => "page", "id" => ctx.page.id}
               })

      {:ok, _on} = AgentAccess.turn_on(:page, ctx.page, ctx.admin)
      assert %{"heex" => _heex} = read!(hub, ctx.page)
    end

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

    test "a site admin's own write key saves a template and edits their page; a read-only key does neither",
         ctx do
      alone!(ctx, ctx.site.id, "builder:template:create")
      alone!(ctx, ctx.site.id, "builder:document:apply")
      editor = create_user_with_permissions!([@pages, @keys], site_id: ctx.site.id)
      writer = own_key!(editor, ctx.site, false)
      reader = own_key!(editor, ctx.site, true)

      {:ok, hub} = signed_in(ctx.site, writer)
      refute hub.read_only

      assert {:ok, %{"id" => template_id}} =
               Call.run(hub, "builder:template:create", %{
                 "input" => %{
                   "name" => "Agent hero",
                   "heex" => "<section>Hi</section>",
                   "section" => "page"
                 }
               })

      assert Ash.get!(MishkaCmsBuilder.Snippet, template_id,
               authorize?: false,
               tenant: ctx.site.id
             ).site_id ==
               ctx.site.id

      assert {:ok, %{"draft_id" => draft_id}} =
               heading(hub, ctx.page, read!(hub, ctx.page), "By my agent")

      assert draft(draft_id, editor) =~ "By my agent"

      {:ok, read_only} = signed_in(ctx.site, reader)
      document = read!(read_only, ctx.page)

      assert {:refused, :not_found} =
               Call.run(read_only, "builder:template:create", %{
                 "input" => %{"name" => "Nope", "heex" => "<div>x</div>", "section" => "page"}
               })

      assert {:refused, :not_found} = heading(read_only, ctx.page, document, "Never")
    end

    test "a site admin's write key reaches no other site: not its page, and not its address",
         ctx do
      alone!(ctx, ctx.site.id, "builder:document:apply")
      editor = create_user_with_permissions!([@pages, @keys], site_id: ctx.site.id)
      writer = own_key!(editor, ctx.site, false)

      {:ok, hub} = signed_in(ctx.site, writer)
      document = read!(caller(ctx.stranger, ctx.other.id), ctx.theirs)
      assert {:failed, _sentence} = heading(hub, ctx.theirs, document, "Taken")
      assert {:error, :unauthorized} = signed_in(ctx.other, writer)

      assert Ash.get!(Page, ctx.theirs.id, action: :master_get, authorize?: false).template ==
               ctx.theirs.template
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
