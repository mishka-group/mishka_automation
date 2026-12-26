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

  import MishkaAutomation.Test.Hub, only: [hub_key!: 1]

  alias MishkaAutomation.Hub.{Auth, Call, Catalog}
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

  @moduletag :capture_log
  @update "hub_ledger:entry:update"
  @touch "hub_ledger:entry:touch"
  @remove "hub_ledger:entry:destroy"

  setup do
    :ok = plug_in(Actions.event(), HubLedgerActions, %{priority: 10})
    :ok = plug_in(Actions.event(), ApartRule, %{priority: 100})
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
