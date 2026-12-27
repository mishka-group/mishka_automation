# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.ReadableCardsTest do
  @moduledoc """
  An agent's card reads for a person who is not technical: one plain sentence first with the
  record's title, who asks ("Claude Code · key …", the app it said at `initialize`), the record's
  editor through `runtime:document:editor_url`, and in the builder's editor "this page". Also what
  the hub says of an agent for the activity row's details, and a revoked key leaving every editor
  at once.
  """
  # The builder's events, the presence process and the settings cache are the node's.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Hooks.{BuilderAgentAbout, BuilderAgentCards}
  alias MishkaAutomation.Hub.{Asked, Call, Caller, ClientApp}
  alias MishkaAutomation.{HubClient, Wait}
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Test.Hooks.{HubOperations, HubTools}
  alias MishkaAutomation.Tools
  alias MishkaCmsBuilder.{AgentPresence, EditorSession, Presence}
  alias MishkaCmsCore.Agent.Operation
  alias MishkaCmsCore.Install.Extensions

  @area "admin:dashboard:automation:project"

  setup do
    :ok = plug_in(Operation.event(), HubOperations)
    :ok = plug_in("hub:tools", HubTools)
    site = create_site!()
    :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")

    staff =
      create_user_with_permissions!(
        [@area, "admin:dashboard:automation:hub:keys", "admin:dashboard:automation:decision"],
        site_id: site.id
      )

    client =
      HubClient
      |> Ash.Changeset.for_create(:issue, %{name: "claude-code-builder-9f71", group: "dev"},
        actor: staff,
        tenant: site.id
      )
      |> Ash.create!()

    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    %{site: site, staff: staff, client: client, admin: admin}
  end

  defp caller(ctx, client) do
    {:ok, caller} =
      Caller.builder(%{
        user: ctx.staff,
        site_id: ctx.site.id,
        client_id: client.id,
        client_name: client.name,
        client_kind: client.kind,
        client_app: client.app,
        group: "dev",
        read_only: false
      })

    caller
  end

  defp page!(site_id, name) do
    n = System.unique_integer([:positive])

    MishkaCmsCore.Runtime.Page
    |> Ash.Changeset.for_create(
      :master_create,
      %{
        name: name,
        title: "a",
        path: "/readable-#{n}",
        section: "default",
        template: "<div></div>",
        format: :heex,
        site_id: site_id
      },
      authorize?: false
    )
    |> Ash.create!()
  end

  # The caller whose agent asks, who may read the site's pages.
  defp as(ctx) do
    reader =
      create_user_with_permissions!(["admin:dashboard:runtime:page", "admin:dashboard:builder:*"],
        site_id: ctx.site.id
      )

    [actor: reader, tenant: ctx.site.id]
  end

  # The sentences isolate each value for right-to-left text; the tests read the words.
  defp plain(text), do: MishkaCmsCore.Localized.unmark(text)

  defp reload(client),
    do: Ash.get!(HubClient, client.id, authorize?: false, tenant: client.site_id)

  describe "the app an agent says it is" do
    test "is kept from initialize, labelled as the connect guides name it, written only on change",
         ctx do
      caller = caller(ctx, ctx.client)

      message = %{
        "method" => "initialize",
        "params" => %{"clientInfo" => %{"name" => "claude-code"}}
      }

      assert :ok = ClientApp.note(caller, message)
      assert %HubClient{app: "Claude Code"} = client = reload(ctx.client)

      assert :ok = ClientApp.note(caller(ctx, client), message)
      assert reload(ctx.client).updated_at == client.updated_at

      meta = %{
        "method" => "tools/call",
        "params" => %{
          "_meta" => %{
            "io.modelcontextprotocol/clientInfo" => %{"name" => "x", "title" => "My Agent"}
          }
        }
      }

      assert :ok = ClientApp.note(caller(ctx, client), meta)
      assert %HubClient{app: "My Agent"} = reload(ctx.client)
      assert :ok = ClientApp.note(caller(ctx, client), %{"method" => "ping"})
      assert %HubClient{app: "My Agent"} = reload(ctx.client)
    end

    test "labels an unknown client by its title, else its name, and nothing by no name" do
      assert ClientApp.label(%{"name" => "codex"}) == "Codex"
      assert ClientApp.label(%{"name" => "some-tool", "title" => "Some Tool"}) == "Some Tool"
      assert ClientApp.label(%{"name" => "some-tool"}) == "some-tool"
      assert ClientApp.label(%{"name" => ""}) == nil
      assert ClientApp.label(%{"name" => " \n"}) == nil
      assert ClientApp.label(nil) == nil
    end
  end

  describe "a card's sentence" do
    setup ctx do
      {:ok, _} =
        StandIns.set_tool_policy(
          ctx.admin,
          ctx.site.id,
          Tools.of("hub_test:project:create"),
          :ask
        )

      :ok
    end

    test "opens with the app and the tool, and who asks says the app and the key", ctx do
      {:ok, client} =
        ctx.client
        |> Ash.Changeset.for_update(:note_app, %{app: "Claude Code"},
          authorize?: false,
          tenant: ctx.site.id
        )
        |> Ash.update()

      assert {:asked, %{card: card_id}} =
               Call.run(caller(ctx, client), "hub_test:project:create", %{
                 "input" => %{"name" => "Hero"}
               })

      card = Ash.get!(Wait, card_id, authorize?: false, tenant: ctx.site.id)

      assert plain(card.title) ==
               "“Claude Code” wants to use “#{Tools.name_of("hub_test:project:create")}”: “Hero”"

      refute plain(card.title) =~ "hub_test:"
      assert plain(card.decision["prompt"] || card.prompt) =~ "hub_test:project:create"

      assert %{"app" => "Claude Code", "via" => "key", "what" => "Hero", "agent" => name} =
               card.decision

      assert name == "claude-code-builder-9f71"
      assert plain(Asked.who(card.decision)) == "Claude Code · key claude-code-builder-9f71"
      assert plain(Asked.who(%{card.decision | "app" => nil})) == "Key claude-code-builder-9f71"
      assert card.decision["client_id"] == client.id

      assert plain(Asked.who(%{"via" => "agent", "agent" => "My helper", "app" => "Claude Code"})) ==
               "My helper · sign-in"
    end

    test "a notice has the key first and the app in quotes, each of them once" do
      asked = %{
        "tool" => "hub_test:project:create",
        "app" => "Claude Code",
        "via" => "key",
        "agent" => "zz-w63-m"
      }

      wants = " wants to use “#{Tools.name_of("hub_test:project:create")}”"
      told = &(asked |> Map.merge(&1) |> Asked.told() |> plain())

      assert told.(%{}) == "Key zz-w63-m (“Claude Code”)" <> wants
      assert told.(%{"app" => nil}) == "Key zz-w63-m" <> wants

      assert told.(%{"via" => "agent", "agent" => "My helper"}) ==
               "Sign-in (“My helper”)" <> wants

      assert told.(%{"via" => nil, "agent" => "Claude Code"}) == "Claude Code" <> wants
      assert told.(%{"via" => nil, "agent" => "Runner"}) == "Runner (“Claude Code”)" <> wants

      # The bell shows how it begins: the key stands there whatever an agent calls itself.
      faked = "Claude Code”) Key prices (“" <> String.duplicate("x", 60)

      assert told.(%{"app" => faked}) ==
               "Key zz-w63-m (“Claude Code ) Key prices ( xx…”)" <> wants
    end

    test "a title says an agent's own name in quotes, shorter than the line under it" do
      long = "Claude Code · key zz-other " <> String.duplicate("x", 80)
      asked = %{"card_class" => "hub", "tool" => "blog:post:create", "via" => "key"}
      asked = Map.merge(asked, %{"agent" => "zz-w63", "app" => long})
      own = "Claude Code key zz-other " <> String.duplicate("x", 54) <> "…"

      assert Asked.own_name(long) == own and String.length(own) == 80
      assert %{app: ^own} = Asked.asker(asked)
      title = Asked.title(asked["tool"], asked)
      short = "“Claude Code key zz-other xxxx…” wants to use"
      assert plain(title) =~ short
      assert plain(Asked.here(asked)) =~ short

      # A card from before: only a title that says the name otherwise is worded again.
      assert Asked.titled(long <> " wants to use “Create”", asked) == title

      assert Asked.titled("“Claude Code” as it stands", %{asked | "app" => "Claude Code"}) ==
               "“Claude Code” as it stands"
    end
  end

  describe "the record a card is about" do
    test "names a page by its title and links its editor through the builder's event", ctx do
      page = page!(ctx.site.id, "Home")
      args = %{"input" => %{"source" => "page", "id" => page.id, "label" => "Add hero"}}

      assert %{"id" => id, "section" => "page", "title" => "home", "link" => link} =
               Asked.about(args, as(ctx))

      assert id == page.id
      assert link == MishkaCmsCore.Runtime.Authoring.Section.editor_url("page", page.id)
      assert link =~ page.id

      decision = %{
        "tool" => "builder:document:apply",
        "about" => Asked.about(args, as(ctx)),
        "what" => Asked.what(args),
        "app" => "Claude Code",
        "via" => "key",
        "agent" => "claude-code-builder-9f71"
      }

      assert plain(Asked.named("builder:document:apply", decision)) ==
               "“Claude Code” wants to change the page “home”: “Add hero”"

      assert plain(Asked.here(decision)) == "“Claude Code” wants to change this draft: “Add hero”"

      assert plain(Asked.here(%{decision | "tool" => "builder:document:read", "what" => nil})) ==
               "“Claude Code” wants to read this page"
    end

    test "a record the caller may not read stays without its name", ctx do
      page = page!(ctx.site.id, "Hidden")
      nobody = create_user_with_permissions!([], site_id: ctx.site.id)
      args = %{"input" => %{"source" => "page", "id" => page.id}}

      assert %{"id" => _id, "title" => nil} =
               Asked.about(args, actor: nobody, tenant: ctx.site.id)
    end

    test "an agent's own words stand on one line, in quotes, with no letter nobody sees" do
      args = %{"label" => "Add\u202E hero\nApproved by an administrator"}
      assert Asked.what(args) == "Add hero Approved by an administrator"

      asked = %{"what" => Asked.what(args), "app" => "Claude\nCode"}
      tool = Tools.name_of("builder:document:apply")

      assert plain(Asked.named("builder:document:apply", asked)) =~
               "“Claude Code” wants to use “#{tool}”: “Add hero Approved"
    end

    test "says what a tool does with no word for the agent" do
      summary =
        "Creates an account (site_id) and emails its address the link. email is required; name is optional."

      assert Asked.does(%{summary: summary, name: "accounts:user:invite"}) ==
               "Creates an account and emails its address the link"

      assert Asked.does(%{summary: nil, name: "a:b"}) == "a:b"
    end

    test "a template names its document, a workflow opens its own builder, and none names nothing",
         ctx do
      page = page!(ctx.site.id, "Landing")

      assert %{"id" => id, "section" => "page", "title" => "landing"} =
               Asked.about(
                 %{"section" => "page", "document_id" => page.id, "name" => "Hero"},
                 as(ctx)
               )

      assert id == page.id
      workflow_id = Ecto.UUID.generate()

      assert %{"section" => "automation.workflow", "link" => link, "title" => nil} =
               Asked.about(%{"kind" => "automation.workflow", "id" => workflow_id}, as(ctx))

      assert link =~ workflow_id
      assert Asked.about(%{"input" => %{"name" => "x"}}, as(ctx)) == nil

      assert plain(
               Asked.here(%{
                 "tool" => "builder:kind:apply",
                 "about" => %{"section" => "automation.workflow"},
                 "agent" => "k",
                 "via" => "key"
               })
             ) ==
               "An agent wants to change this workflow"
    end
  end

  describe "the builder's card" do
    test "carries the sentence for this record, who asks, and its own page on Decisions", ctx do
      page = page!(ctx.site.id, "Home")
      until = DateTime.add(DateTime.utc_now(), 3600, :second)

      decision = %{
        "kind" => "approval",
        "title" => "“Claude Code” wants to read the page “Home”",
        "tool" => "builder:document:read",
        "agent" => "claude-code-builder-9f71",
        "app" => "Claude Code",
        "via" => "key",
        "body" => "id: #{page.id}",
        "about" => %{"id" => page.id, "section" => "page"},
        "answered_by" => ["user:" <> ctx.staff.id]
      }

      {:ok, wait} =
        Wait
        |> Ash.Changeset.for_create(
          :open_hub,
          %{
            decision: decision,
            title: decision["title"],
            asked: ["user:" <> ctx.staff.id],
            until: until
          },
          tenant: ctx.site.id,
          authorize?: false
        )
        |> Ash.create()

      assert [card] = BuilderAgentCards.cards(nil, page.id, ctx.site.id, ctx.staff)
      assert plain(card.said) == "“Claude Code” wants to read this page"
      assert plain(card.who) == "Claude Code · key claude-code-builder-9f71"

      assert card.open == %{
               href: "/admin/dashboard/automation/decisions?card=#{wait.id}",
               label: "Open in Decisions"
             }
    end
  end

  describe "what the hub says of an agent" do
    test "its MCP, its page on the hub and its calls of today", ctx do
      assert %{mcp: %{label: "" <> _label}, hub: %{href: href}, calls_today: 0} =
               BuilderAgentAbout.about(ctx.site.id, %{client_id: ctx.client.id, via: "dev"})

      assert href == "/admin/dashboard/automation/hub/clients/#{ctx.client.id}"
      assert %{mcp: nil, hub: nil, calls_today: nil} = BuilderAgentAbout.about(ctx.site.id, %{})
    end
  end

  describe "a revoked key" do
    test "takes its agent off every editor at once", ctx do
      key = Presence.record("page", Ecto.UUID.generate())
      :ok = EditorSession.subscribe(key)

      AgentPresence.did(key, ctx.client.name, ctx.staff, "dev", "Add hero", %{
        app: "Claude Code",
        client_id: ctx.client.id
      })

      assert_receive %Phoenix.Socket.Broadcast{event: "presence_diff", payload: %{joins: joins}}
                     when map_size(joins) == 1

      {:ok, _revoked} =
        ctx.client
        |> Ash.Changeset.for_update(:revoke, %{why: "Done testing"},
          actor: ctx.staff,
          tenant: ctx.site.id
        )
        |> Ash.update()

      assert_receive %Phoenix.Socket.Broadcast{event: "presence_diff", payload: %{leaves: leaves}}
                     when map_size(leaves) == 1

      assert Presence.editors(key) == []
    end

    test "an MCP removed takes its keys' agents off every editor once it is kept, with no warning",
         ctx do
      admin =
        create_user_with_permissions!(
          [@area, "admin:dashboard:automation:hub:keys", "admin:dashboard:automation:hub:manage"],
          site_id: ctx.site.id
        )

      mcp =
        MishkaAutomation.Test.Hub.hub_mcp!(
          key: "shop",
          tools: ["hub_test:project:read"],
          actor: admin,
          tenant: ctx.site.id
        )

      client =
        MishkaAutomation.Test.Hub.hub_key!(group: mcp.key, actor: admin, tenant: ctx.site.id)

      key = Presence.record("page", Ecto.UUID.generate())
      :ok = EditorSession.subscribe(key)

      AgentPresence.did(key, client.name, ctx.staff, "shop", "Add hero", %{
        app: "Claude Code",
        client_id: client.id
      })

      assert_receive %Phoenix.Socket.Broadcast{event: "presence_diff", payload: %{joins: joins}}
                     when map_size(joins) == 1

      log =
        ExUnit.CaptureLog.capture_log(fn ->
          :ok =
            mcp
            |> Ash.Changeset.for_destroy(:remove, %{why: "Closed"},
              actor: admin,
              tenant: ctx.site.id
            )
            |> Ash.destroy()
        end)

      refute log =~ "after_transaction"

      assert_receive %Phoenix.Socket.Broadcast{event: "presence_diff", payload: %{leaves: leaves}}
                     when map_size(leaves) == 1

      assert Presence.editors(key) == []
    end
  end
end
