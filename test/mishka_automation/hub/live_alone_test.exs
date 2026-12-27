# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0
defmodule MishkaAutomation.Hub.LiveAloneTest do
  @moduledoc """
  A tool's rule that says apart what a call sets and what the record is (`rule_when`, `rule_on`), and
  the one switch that lifts the second for a key (ADR 0098, `MishkaAutomation.HubClient
  :trust_live`): what a call makes live, a site's own choice, a person's tool and permissions stay.
  """
  # The test's tools are plugins on global events, and the built catalogue is the node's.
  use MishkaAutomation.Test.Case, async: false
  use MishkaAutomation.Test.HubToolCase

  import MishkaAutomation.Test.Hub, only: [hub_key!: 1, hub_mcp!: 1]

  alias MishkaAutomation.Hub.{Auth, Call, Catalog, Rule, Rules}
  alias MishkaAutomation.{HubClient, ToolChange, Tools}
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Test.Hooks.HubLedgerActions
  alias MishkaAutomation.Test.HubLedger.Entry
  alias MishkaAutomation.Tools.AsksWhen
  alias MishkaCmsCore.Agent.Actions
  alias MishkaCmsCore.Test.Factory

  defmodule ApartRule do
    @moduledoc "The ledger's rules as an extension declares them with `on:`, and a tool that runs alone."
    use MishkaInstaller.Event.Hook, event: "agent:actions"

    @impl true
    def call(%{actions: actions} = state),
      do: {:reply, %{state | actions: Enum.map(actions, &ruled/1)}}

    defp ruled(%{name: "hub_ledger:entry:update"} = map),
      do:
        Map.merge(map, %{
          rule: :ask,
          rule_when: %{status: ["final", "spam"]},
          rule_on: %{status: ["final"]}
        })

    defp ruled(%{name: "hub_ledger:entry:touch"} = map),
      do: Map.merge(map, %{rule: :ask, rule_when: nil, rule_on: %{status: ["final"]}})

    # The core has a tool of its own over the second.
    defp ruled(%{name: name} = map)
         when name in ~w(hub_ledger:entry:archive runtime:page_draft:update),
         do: Map.put(map, :alone, true)

    defp ruled(map), do: map
  end

  defmodule LiveRule do
    @moduledoc """
    The rules of an extension whose records are live by a status: `published` and `scheduled` as a post's,
    `active` as a collection's and a team's. A removal under `on:`, an action that sets the status itself
    and one whose rule names no `on:` beside them.
    """
    use MishkaInstaller.Event.Hook, event: "agent:actions"

    @live %{status: ["published", "scheduled", "active"]}
    @rules %{
      "hub_ledger:entry:update" => %{rule_when: @live, rule_on: @live},
      "hub_ledger:entry:touch" => %{rule_when: nil, rule_on: @live},
      "hub_ledger:entry:destroy" => %{rule_when: nil, rule_on: @live},
      "hub_ledger:entry:archive" => %{rule_when: nil, rule_on: @live}
    }

    @impl true
    def call(%{actions: actions} = state),
      do: {:reply, %{state | actions: Enum.map(actions, &ruled/1)}}

    defp ruled(%{name: name} = map) when is_map_key(@rules, name),
      do: map |> Map.merge(@rules[name]) |> Map.merge(%{rule: :ask, alone: false})

    defp ruled(map), do: map
  end

  defmodule LiveRuleOfOne do
    @moduledoc "The same extension's update with one list only: `when:` for both, or `on:` alone."
    use MishkaInstaller.Event.Hook, event: "agent:actions"

    @live %{status: ["published", "scheduled", "active"]}

    @impl true
    def call(%{actions: actions} = state),
      do: {:reply, %{state | actions: Enum.map(actions, &ruled/1)}}

    defp ruled(%{name: "hub_ledger:entry:update"} = map),
      do: Map.merge(map, %{rule: :ask, rule_when: @live, rule_on: nil})

    defp ruled(%{name: "hub_ledger:entry:touch"} = map),
      do: Map.merge(map, %{rule: :ask, rule_when: nil, rule_on: @live})

    defp ruled(map), do: map
  end

  @moduletag :capture_log
  @update "hub_ledger:entry:update"
  @touch "hub_ledger:entry:touch"
  @remove "hub_ledger:entry:destroy"

  setup do
    :ok = plug_in(Actions.event(), HubLedgerActions, %{priority: 10})
    :ok = plug_in(Actions.event(), ApartRule, %{priority: 90})
    people = people!(["admin:dashboard:automation:*"])

    Map.merge(people, %{
      draft: entry!(people.site.id, "draft"),
      final: entry!(people.site.id, "final"),
      spam: entry!(people.site.id, "spam"),
      theirs: entry!(people.other.id, "final")
    })
  end

  defp entry!(site_id, status),
    do:
      Entry
      |> Ash.Changeset.for_create(:create, %{title: "Old", status: status},
        tenant: site_id,
        authorize?: false
      )
      |> Ash.create!()

  defp conn(site, token) do
    %{Plug.Test.conn(:post, "/mcp/dev") | remote_ip: {10, 0, 0, 9}}
    |> Plug.Conn.assign(:current_site, site)
    |> Plug.Conn.put_req_header("authorization", "Bearer " <> token)
  end

  defp hub(user, site), do: caller(user, site.id, group: "dev", read_only: false)
  defp trusted(user, site), do: %{hub(user, site) | live_alone: true}
  defp change(entry, input), do: %{"id" => entry.id, "input" => input}
  defp reworded(entry), do: change(entry, %{"title" => "New"})

  defp key!(ctx, attrs \\ []),
    do:
      hub_key!(
        [name: "prices", group: "dev", read_only: false, actor: ctx.admin, tenant: ctx.site.id]
        |> Keyword.merge(attrs)
      )

  defp trust(client, actor, live?, why),
    do:
      client
      |> Ash.Changeset.for_update(:trust_live, %{live_alone: live?, why: why},
        actor: actor,
        tenant: client.site_id
      )
      |> Ash.update()

  defp scope(client, actor, input),
    do:
      client
      |> Ash.Changeset.for_update(:change_scope, Map.put(input, :why, "Another job"),
        actor: actor,
        tenant: client.site_id
      )
      |> Ash.update!()

  # An MCP the site made, and `on_mcp/3`, its Edit or its Pause.
  defp shop!(ctx, reads_only?),
    do:
      hub_mcp!(
        key: "shop",
        name: "Shop helper",
        tools: ["workflows.read", "workflows.draft"],
        reads_only: reads_only?,
        actor: ctx.admin,
        tenant: ctx.site.id
      )

  defp on_mcp(mcp, actor, action, input \\ %{}),
    do:
      mcp
      # A master's own action takes the row as All sites reads it, with no tenant.
      |> Ash.Resource.put_metadata(:tenant, actor.site_id)
      |> Ash.Changeset.for_update(action, input, actor: actor, tenant: actor.site_id)
      |> Ash.update!()

  defp trusted?(client),
    do: Ash.get!(HubClient, client.id, tenant: client.site_id, authorize?: false).live_alone

  defp said(site_id), do: site_id |> lines() |> Enum.map(&{&1.action, unmarked(&1.message)})

  defp lines(site_id) do
    %{site_id: site_id, limit: 20}
    |> MishkaCmsCore.Activity.Query.page()
    |> Enum.filter(&(&1.action in [:tool_live_alone, :tool_live_asks]))
  end

  describe "a rule that says apart what a call sets and what the record is" do
    test "a call that sets one of the first asks, a record that is one of the second asks, any other runs alone",
         ctx do
      for user <- [ctx.admin, ctx.master] do
        hub = hub(user, ctx.site)

        # Marking as spam asks, the words of what is spam already do not.
        assert {:asked, _card} = call_tool(hub, @update, change(ctx.draft, %{"status" => "spam"}))
        hub |> call_tool(@update, reworded(ctx.spam)) |> assert_allowed()
        hub |> call_tool(@update, reworded(ctx.draft)) |> assert_allowed()
        assert {:asked, _card} = call_tool(hub, @update, reworded(ctx.final))

        assert {:asked, _card} =
                 call_tool(hub, @update, change(ctx.final, %{"status" => "draft"}))
      end
    end

    test "an action that takes no such input is held by the record alone", ctx do
      hub = hub(ctx.admin, ctx.site)
      hub |> call_tool(@touch, %{"id" => ctx.draft.id}) |> assert_allowed()
      assert {:asked, _card} = call_tool(hub, @touch, %{"id" => ctx.final.id})

      assert {:ok,
              %{"rule" => %{"cap" => "ask", "on" => %{"status" => ["final"]}, "when" => nil}}} =
               Call.dry_run(hub, @touch, %{"id" => ctx.final.id})
    end

    test "a change declared to run alone does, though nothing takes it back, until the site asks",
         ctx do
      tool = Enum.find(Catalog.tools(), &(&1.name == "hub_ledger:entry:archive"))
      assert tool.default == :alone
      assert Tools.of(tool.name).undo == nil
      hub = hub(ctx.master, ctx.site)
      hub |> call_tool(tool.name, %{"id" => ctx.draft.id}) |> assert_allowed()

      {:ok, _set} = StandIns.set_tool_policy(ctx.admin, ctx.site.id, Tools.of(tool.name), :ask)
      assert {:asked, _card} = call_tool(hub, tool.name, %{"id" => ctx.final.id})
    end

    test "a tool the core wrote by hand over such an action runs alone too" do
      assert %{default: :alone, rule: nil} =
               Enum.find(Catalog.tools(), &(&1.name == "runtime:page_draft:update"))
    end

    test "the words say both" do
      text = &unmarked(AsksWhen.text(%{rule: &1, rule_when: &2, rule_on: &3}))
      assert text.(:ask, nil, %{status: ["live"]}) == "Asks first for one that is live"

      assert text.(:ask, %{status: ["live"]}, %{status: ["live"]}) ==
               "Asks first for one that is live"

      assert text.(:ask, %{status: ["live", "spam"]}, %{status: ["live"]}) ==
               "Asks first for one that is live, and to make one live or spam"

      assert text.(:ask, %{sandbox: [false]}, %{status: ["live"]}) ==
               "Asks first when status is live, and when a call says sandbox is false"

      assert unmarked(AsksWhen.text(Tools.of(@update))) ==
               "Asks first for one that is final, and to make one final or spam"
    end
  end

  describe "a key trusted with what is live" do
    test "changes a record that is live alone, and still asks to make one live", ctx do
      for user <- [ctx.admin, ctx.master] do
        hub = trusted(user, ctx.site)
        hub |> call_tool(@update, reworded(ctx.final)) |> assert_allowed()
        hub |> call_tool(@touch, %{"id" => ctx.final.id}) |> assert_allowed()

        assert {:asked, _card} =
                 call_tool(hub, @update, change(ctx.draft, %{"status" => "final"}))

        assert {:asked, _card} = call_tool(hub, @update, change(ctx.final, %{"status" => "spam"}))
      end
    end

    test "changes the words of what is live alone; to take it off the site asks", ctx do
      :ok = plug_in(Actions.event(), LiveRule, %{priority: 100})

      for user <- [ctx.admin, ctx.master], live <- ["published", "active"] do
        hub = trusted(user, ctx.site)
        entry = entry!(ctx.site.id, live)

        for status <- ["archived", "draft"],
            do:
              assert(
                {:asked, _card} = call_tool(hub, @update, change(entry, %{"status" => status}))
              )

        hub |> call_tool(@update, reworded(entry)) |> assert_allowed()

        # Nothing live is taken down by the change of a draft.
        draft = entry!(ctx.site.id, "draft")
        hub |> call_tool(@update, change(draft, %{"status" => "archived"})) |> assert_allowed()
      end
    end

    test "is asked whichever value is no live one, beside other changes too, and for a live one as before",
         ctx do
      :ok = plug_in(Actions.event(), LiveRule, %{priority: 100})
      hub = trusted(ctx.admin, ctx.site)

      cap = fn entry, input ->
        {:ok, %{"rule" => %{"cap" => cap}}} = Call.dry_run(hub, @update, change(entry, input))
        cap
      end

      for live <- ["published", "scheduled", "active"], entry = entry!(ctx.site.id, live) do
        assert cap.(entry, %{"title" => "New"}) == "alone"

        # The last two: what a call sets asks by itself, a live value again or another live one.
        for status <- ["archived", "draft", "inactive", nil, " archived ", live, "scheduled"],
            input <- [%{"status" => status}, %{"title" => "New", "status" => status}],
            do: assert(cap.(entry, input) == "ask", inspect({live, input}))
      end
    end

    test "a rule that names no record is read the same way", ctx do
      :ok = plug_in(Actions.event(), LiveRuleOfOne, %{priority: 100})
      hub = trusted(ctx.admin, ctx.site)
      entry = entry!(ctx.site.id, "published")

      hub |> call_tool(@update, reworded(entry)) |> assert_allowed()
      hub |> call_tool(@touch, %{"id" => entry.id}) |> assert_allowed()
      assert {:asked, _card} = call_tool(hub, @update, change(entry, %{"status" => "archived"}))
    end

    test "to remove what is live asks, and so does an action that takes it down by itself", ctx do
      :ok = plug_in(Actions.event(), LiveRule, %{priority: 100})
      entry = entry!(ctx.site.id, "published")

      for user <- [ctx.admin, ctx.master],
          do:
            assert(
              {:asked, _card} =
                user |> trusted(ctx.site) |> call_tool(@remove, %{"id" => entry.id})
            )

      hub = trusted(ctx.master, ctx.site)
      assert {:asked, _card} = call_tool(hub, "hub_ledger:entry:archive", %{"id" => entry.id})
    end

    test "a run's caller is trusted with nothing of it, a bot's too", ctx do
      :ok = plug_in(Actions.event(), LiveRule, %{priority: 100})
      entry = entry!(ctx.site.id, "published")
      tool = Enum.find(Catalog.tools(), &(&1.name == @update))
      key = trusted(ctx.admin, ctx.site)
      record = {entry.id, actor: ctx.admin, tenant: ctx.site.id}

      cap = fn asker ->
        Rules.called(
          %Rule{tool: @update, cap: :alone},
          tool,
          %{"title" => "X"},
          asker,
          [ctx.site.id],
          record
        ).cap
      end

      assert cap.(key) == :alone
      assert cap.(%{key | origin: %{}}) == :ask
      assert cap.({:workflow, ctx.admin}) == :ask
    end

    test "is asked wherever the site chose so, and never gets a person's tool or another right",
         ctx do
      hub = trusted(ctx.admin, ctx.site)
      assert {:refused, {:person, _line}} = call_tool(hub, @remove, %{"id" => ctx.draft.id})

      {:ok, _set} = StandIns.set_tool_policy(ctx.admin, ctx.site.id, Tools.of(@update), :ask)
      assert {:asked, _card} = call_tool(hub, @update, reworded(ctx.draft))
      {:ok, _set} = StandIns.set_tool_policy(ctx.admin, ctx.site.id, Tools.of(@update), :never)
      ctx.admin |> trusted(ctx.site) |> call_tool(@update, reworded(ctx.final)) |> assert_denied()

      reader =
        Factory.create_user_with_permissions!(["admin:dashboard:automation:hub:keys"],
          site_id: ctx.site.id
        )

      reader |> trusted(ctx.site) |> call_tool(@touch, %{"id" => ctx.final.id}) |> assert_denied()
    end

    test "is trusted on its own site only, a master's key too", ctx do
      hub = trusted(ctx.master, ctx.site)
      args = Map.put(reworded(ctx.theirs), "site", ctx.other.id)
      assert {:asked, _card} = call_tool(hub, @update, args)
    end
  end

  describe "the switch" do
    test "is off on a new key, takes a why to turn on, and reaches the caller at its next call",
         ctx do
      %{__metadata__: %{token: token}} = key = key!(ctx)
      refute key.live_alone
      assert {:error, error} = trust(key, ctx.admin, true, nil)
      assert Exception.message(error) =~ "say why"

      assert {:ok, %{live_alone: true} = key} = trust(key, ctx.admin, true, "It keeps our prices")
      signed_in = fn -> Auth.caller(conn(ctx.site, token), "dev") end
      assert {:ok, %{live_alone: true}} = signed_in.()

      assert {:error, _same} = trust(key, ctx.admin, true, "Again")
      assert {:ok, key} = trust(key, ctx.admin, false, nil)
      assert {:ok, %{live_alone: false}} = signed_in.()

      assert [
               %{action: :tool_live_asks, severity: :info},
               %{severity: :warn, badge_tone: :amber} = on
             ] =
               lines(ctx.site.id)

      assert unmarked(on.message) ==
               "The key prices may change what is live without asking. Why: It keeps our prices"

      assert on.link =~ key.id
      assert on.user_id == ctx.admin.id
    end

    test "is refused for a key that only reads, and a key made read only loses it", ctx do
      reads = key!(ctx, name: "reads", read_only: true)
      assert {:error, error} = trust(reads, ctx.admin, true, "Why not")
      assert Exception.message(error) =~ "only reads"

      {:ok, key} = ctx |> key!() |> trust(ctx.admin, true, "It keeps our prices")

      assert %{live_alone: false} =
               key
               |> Ash.Changeset.for_update(:change_scope, %{read_only: true, why: "A pause"},
                 actor: ctx.admin,
                 tenant: ctx.site.id
               )
               |> Ash.update!()
    end

    test "is refused for a key whose MCP only reads: one in code, and the site's own, paused too",
         ctx do
      mcp = shop!(ctx, true)
      own = key!(ctx, name: "own", group: "shop")

      for key <- [key!(ctx, name: "built", group: "read"), own] do
        assert {:error, error} = trust(key, ctx.admin, true, "Why not")
        assert Exception.message(error) =~ "only reads"
      end

      on_mcp(mcp, ctx.admin, :pause)
      assert {:error, _only_reads} = trust(own, ctx.admin, true, "Why not")
      refute trusted?(own)
      assert lines(ctx.site.id) == []
    end

    test "is lost, with a line that says why, by a key given an MCP that only reads, and does not come back",
         ctx do
      shop!(ctx, true)

      for {name, to} <- [{"built", "read"}, {"own", "shop"}] do
        {:ok, key} = ctx |> key!(name: name) |> trust(ctx.admin, true, "It keeps our prices")
        key = scope(key, ctx.admin, %{group: to})
        refute key.live_alone

        assert {:tool_live_asks, line} = ctx.site.id |> said() |> hd()
        assert line =~ name and line =~ "Another job"
        refute scope(key, ctx.admin, %{group: "dev"}).live_alone
      end

      assert length(lines(ctx.site.id)) == 4
    end

    test "is kept by a change that leaves the key what it may do, on a page loaded before it too",
         ctx do
      before = key!(ctx)
      {:ok, key} = trust(before, ctx.admin, true, "It keeps our prices")
      assert scope(key, ctx.admin, %{group: "content"}).live_alone
      assert length(lines(ctx.site.id)) == 1

      # The page that made this change was loaded before the key was trusted.
      scope(before, ctx.admin, %{group: "read"})
      refute trusted?(key)
    end

    test "is lost by every key of an MCP that is made to only read, and by no other", ctx do
      mcp = shop!(ctx, false)
      other = key!(ctx, name: "other")
      keys = for name <- ~w(first second), do: key!(ctx, name: name, group: "shop")
      for key <- [other | keys], do: {:ok, _} = trust(key, ctx.admin, true, "It keeps our prices")

      mcp = on_mcp(mcp, ctx.admin, :edit, %{name: "The shop"})
      assert Enum.all?(keys, &trusted?/1)

      mcp = on_mcp(mcp, ctx.master, :master_edit, %{reads_only: true})
      refute Enum.any?(keys, &trusted?/1)
      assert trusted?(other)

      assert [{:tool_live_asks, one}, {:tool_live_asks, two} | _on] = said(ctx.site.id)
      for line <- [one, two], do: assert(line =~ "Read only of its MCP was changed")

      on_mcp(mcp, ctx.admin, :edit, %{reads_only: false})
      refute Enum.any?(keys, &trusted?/1)
    end

    test "that was on already while its MCP only read goes as the MCP or the key may write again",
         ctx do
      mcp = shop!(ctx, true)
      [first, second] = for name <- ~w(first second), do: key!(ctx, name: name, group: "shop")
      for key <- [first, second], do: Ash.Seed.update!(key, %{live_alone: true})

      refute scope(first, ctx.admin, %{group: "dev"}).live_alone
      on_mcp(mcp, ctx.admin, :edit, %{reads_only: false})
      refute trusted?(second)
    end

    test "is not offered, and a list reads the site's MCPs once however many keys it shows",
         ctx do
      shop!(ctx, true)
      for n <- 1..3, do: key!(ctx, name: "shop-#{n}", group: "shop")
      key!(ctx, name: "writes")
      key!(ctx, name: "built", group: "read")

      {rows, asked} =
        queries(fn ->
          Ash.read!(HubClient, tenant: ctx.site.id, authorize?: false, load: [:only_reads])
        end)

      assert Map.new(rows, &{&1.name, &1.only_reads}) == %{
               "shop-1" => true,
               "shop-2" => true,
               "shop-3" => true,
               "writes" => false,
               "built" => true
             }

      assert [_clients, _mcps] = asked
    end

    test "is turned on only by staff who may give the key more than it has", ctx do
      manager =
        Factory.create_user_with_permissions!(
          ["admin:dashboard:automation:hub:manage", "admin:dashboard:automation:hub:keys"],
          site_id: ctx.site.id
        )

      key = key!(ctx)

      for {actor, _who} <- [
            {manager, "holds less than its person"},
            {ctx.stranger, "another site"}
          ],
          do: assert({:error, _refused} = trust(key, actor, true, "Please"))

      assert {:ok, key} = trust(key, ctx.master, true, "It keeps our prices")
      # Making it stricter takes the manage area alone.
      assert {:ok, %{live_alone: false}} = trust(key, manager, false, nil)
      assert length(lines(ctx.site.id)) == 2
    end

    test "keeps no line for a change that was refused", ctx do
      key = key!(ctx)
      assert {:error, _refused} = trust(key, ctx.stranger, true, "Please")
      assert {:ok, []} = Ash.read(ToolChange, tenant: ctx.site.id, authorize?: false)

      assert %{live_alone: false} =
               Ash.get!(HubClient, key.id, tenant: ctx.site.id, authorize?: false)
    end
  end
end
