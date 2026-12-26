# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.OpenMcpTest do
  @moduledoc """
  An MCP open to anyone (#188 stage 7, ADR 0024) behind the HTTP door: the catalogue gives nobody
  only the tools an extension opened, the rules never open one, the door reads only published
  records and only their open fields with `actor: nil`, an open MCP is made only as the plan's
  locks allow, and its calls are counted, not written one a call.
  """
  # The tools are plugins on global events, and the settings memory is the node's.
  use MishkaAutomation.Test.Case, async: false
  # The board's plugin opens four tools the hub drops, with a warning each time it builds.
  @moduletag :capture_log
  use ExUnitProperties
  use MishkaAutomation.Test.HubOpenCase

  import ExUnit.CaptureLog
  import MishkaAutomation.Test.Hub

  require Ash.Query

  alias MishkaAutomation.Hub.{
    Auth,
    Caller,
    Catalog,
    Numbers,
    Open,
    OpenLimits,
    OpenLog,
    Rule,
    Rules
  }

  alias MishkaAutomation.{HubCall, HubClient, ToolChange}
  alias MishkaAutomation.Resources.Changes.{HubMcpOpened, HubOpenIndex}
  alias MishkaAutomation.Resources.Validations.HubMcpOpen
  alias MishkaAutomation.Test.Hooks.{HubBoardTools, HubOpenGateShut, HubRefusingCheck}
  alias MishkaAutomation.Test.HubBoard.Notice
  alias MishkaAutomationWeb.Hub.Cells
  alias MishkaCmsCore.Install.Extensions

  defmodule RaisingGate do
    @moduledoc false
    use MishkaInstaller.Event.Hook, event: "hub:open_gate", initial: %{priority: 1}

    @impl true
    def call(_data), do: raise(ArgumentError, "an open gate's own bug")
  end

  @manage "admin:dashboard:automation:hub:manage"
  @keys "admin:dashboard:automation:hub:keys"
  @open ["board.notices", "board.notice"]

  setup do
    :ok = plug_in("hub:tools", HubBoardTools)
    site = create_site!()
    other = create_site!()

    for %{id: id} <- [site, other],
        do: :ok = Extensions.mark_installed!(id, :mishka_automation, "0.0.1")

    master = create_user_with_permissions!(["*"], [])
    admin = create_user_with_permissions!([@manage, @keys], site_id: site.id)

    mcp =
      hub_mcp!(
        key: "board",
        access: :open,
        tools: @open,
        why: "The board is public",
        actor: admin,
        tenant: site.id
      )

    %{site: site, other: other, master: master, admin: admin, mcp: mcp}
  end

  defp notice!(site_id, attrs \\ %{}) do
    n = System.unique_integer([:positive])

    Notice
    |> Ash.Changeset.for_create(
      :seed,
      Map.merge(
        %{
          site_id: site_id,
          title: "Notice #{n}",
          slug: "notice-#{n}",
          body: "Read me",
          secret: "the secret #{n}"
        },
        attrs
      ),
      tenant: site_id
    )
    |> Ash.create!(authorize?: false)
  end

  defp nobody(ctx), do: anyone(ctx.site.id, "board")

  defp open_made(user, mcp),
    do:
      MishkaCmsCore.Notify.Notification
      |> Ash.Query.filter(user_id == ^user.id and type == "automation:hub:open_made")
      |> Ash.read!(authorize?: false)
      |> Enum.filter(&(&1.metadata["hub_mcp_id"] == mcp.id))

  describe "the catalogue" do
    test "drops each tool opened that may not be, saying why" do
      handler = attach_dropped()
      :ok = Catalog.forget()

      log = capture_log(fn -> Catalog.tools() end)

      reasons = collect_dropped(handler)
      assert reasons["board.hide"] == :not_a_read
      assert reasons["board.mine"] == :needs_actor
      assert reasons["board.everything"] == :not_open_here
      assert reasons["board.no_fields"] == :no_fields
      assert reasons["board.unknown_field"] == {:field, :nope}
      assert reasons["board.plain"] == :no_policies
      assert reasons["board.members"] == :refuses_nobody
      assert log =~ "board.mine"
      assert log =~ "board.plain" and log =~ "board.members"

      names = Enum.map(Catalog.tools(), & &1.name)
      assert "board.notices" in names and "board.all_notices" in names
      refute "board.hide" in names or "board.mine" in names
      refute "board.plain" in names or "board.members" in names
    end

    test "a tool that needs a permission or is an outside server's is never open" do
      [notices] = Enum.filter(Catalog.tools(), &(&1.name == "board.notices"))

      assert MishkaAutomation.Hub.Tool.open_problem(%{notices | needs: ["admin:dashboard:x"]}) ==
               {:error, :needs}

      assert MishkaAutomation.Hub.Tool.open_problem(%{notices | server_id: Ecto.UUID.generate()}) ==
               {:error, :outside}

      assert MishkaAutomation.Hub.Tool.open_problem(notices) == :ok
    end

    test "nobody finds only the open tools, the three fixed ones beside them, and no query is made",
         ctx do
      nobody = nobody(ctx)
      {tools, read} = MishkaAutomation.Test.Case.queries(fn -> Catalog.for(nobody, "board") end)

      assert tools |> Enum.map(& &1.name) |> Enum.sort() == Enum.sort(@open)
      assert read == []
    end

    test "a staff tool, a change, the Ask and Lua tools are not found for nobody", ctx do
      nobody = nobody(ctx)

      for name <- ["board.all_notices", "board.hide", "decision_status", "lua_eval", "lua_docs"],
          do: refute_open(nobody, name)
    end

    test "a signed-in person never uses an open MCP, and nobody never uses any other", ctx do
      group = Catalog.group(ctx.site.id, "board")
      {:ok, admin} = Caller.builder(%{user: ctx.admin, site_id: ctx.site.id, group: "board"})

      refute Auth.may_use?(admin, group)
      assert Catalog.for(admin, "board") == []

      staff = hub_mcp!(key: "desk", tools: @open, actor: ctx.admin, tenant: ctx.site.id)
      desk = Catalog.group(ctx.site.id, staff.key)
      assert Catalog.for(Open.caller(ctx.site.id, desk), "desk") == []
    end

    test "nobody of another site reads only that site's notices, whatever group it holds", ctx do
      mine = notice!(ctx.site.id)
      theirs = notice!(ctx.other.id)
      group = Catalog.group(ctx.site.id, "board")
      elsewhere = Open.caller(ctx.other.id, group)

      ids = elsewhere |> assert_open_answers("board.notices") |> Enum.map(& &1["id"])
      assert theirs.id in ids
      refute mine.id in ids
    end

    test "the contract refuses a plugin that opens a change or a read of the actor's own" do
      assert_raise ExUnit.AssertionError, ~r/board.hide may not be open to anyone/, fn ->
        MishkaAutomation.Test.HubOpenCase.check!(HubBoardTools)
      end

      assert :ok =
               MishkaAutomation.Test.HubOpenCase.check!(MishkaAutomation.Test.Hooks.HubOpenOnly)
    end
  end

  describe "the rules" do
    test "a rule that asks or wants a person hides an open tool from nobody", ctx do
      nobody = nobody(ctx)
      tool = assert_open(nobody, "board.notices")
      group = Catalog.group(ctx.site.id, "board")

      for cap <- [:ask, :person, :never] do
        {:ok, rule} = Rule.builder(%{tool: "board.*", cap: cap, scope: %{who: :anyone}})
        set = %Rules{site_id: ctx.site.id, rules: [rule]}
        assert Rules.verdict(set, tool, nobody, group).cap == :never
      end
    end

    test "a rule scoped to anyone holds for nobody only", ctx do
      nobody = nobody(ctx)
      tool = assert_open(nobody, "board.notices")
      group = Catalog.group(ctx.site.id, "board")
      {:ok, rule} = Rule.builder(%{tool: "board.notices", cap: :never, scope: %{who: :anyone}})
      set = %Rules{site_id: ctx.site.id, rules: [rule]}
      {:ok, admin} = Caller.builder(%{user: ctx.admin, site_id: ctx.site.id, group: "board"})

      assert Rules.verdict(set, tool, nobody, group).cap == :never
      assert Rules.verdict(set, tool, admin, group).cap == :alone
    end

    property "no rule ever gives nobody a tool that is not open to anyone", ctx do
      nobody = nobody(ctx)
      group = Catalog.group(ctx.site.id, "board")
      closed = Enum.find(Catalog.tools(), &(&1.name == "board.all_notices"))

      check all(
              cap <- member_of([:alone, :ask, :person, :never, :read_only]),
              who <- member_of([:any, :staff, :site_user, :anyone]),
              pattern <- member_of(["*", "board.*", "board.all_notices"]),
              max_runs: 60
            ) do
        {:ok, rule} = Rule.builder(%{tool: pattern, cap: cap, scope: %{who: who}})
        set = %Rules{site_id: ctx.site.id, rules: [rule]}
        assert Rules.verdict(set, closed, nobody, group).cap == :never
      end
    end
  end

  describe "a call" do
    test "reads only published notices of its own site, only their open fields", ctx do
      shown = notice!(ctx.site.id)
      hidden = notice!(ctx.site.id, %{published: false})
      elsewhere = notice!(ctx.other.id)
      nobody = nobody(ctx)

      records = assert_open_answers(nobody, "board.notices")
      ids = Enum.map(records, & &1["id"])

      assert shown.id in ids
      refute hidden.id in ids or elsewhere.id in ids
      Enum.each(records, &assert_only_fields(&1, nobody, "board.notices"))
      refute Enum.any?(records, &Map.has_key?(&1, "secret"))
    end

    test "only the inputs it opened reach the action, and a limit stays at twenty", ctx do
      for _n <- 1..25, do: notice!(ctx.site.id)
      fr = notice!(ctx.site.id, %{language: "fr"})
      nobody = nobody(ctx)

      records = assert_open_answers(nobody, "board.notices", %{"limit" => 20})
      assert length(records) == 20

      for paging <- [%{"limit" => 500}, %{"limit" => -1}, %{"offset" => 501}, %{"limit" => "5"}] do
        assert {:refused, {:invalid, sentence, _table}} =
                 MishkaAutomation.Hub.Call.run(nobody, "board.notices", paging)

        assert sentence =~ paging |> Map.keys() |> hd()
      end

      [only] =
        assert_open_answers(nobody, "board.notices", %{"input" => %{"language" => "fr"}})

      assert only["id"] == fr.id

      # An input the tool does not take is refused before anything runs.
      assert {:refused, {:invalid, sentence, _table}} =
               MishkaAutomation.Hub.Call.run(nobody, "board.notices", %{
                 "input" => %{
                   "language" => "fr",
                   "published" => false,
                   "author_id" => ctx.admin.id
                 }
               })

      assert sentence =~ "does not take author_id, published"

      assert Open.arguments(assert_open(nobody, "board.notices"), %{
               "input" => %{"language" => "fr", "secret" => "x"},
               "filter" => %{"published" => false},
               "offset" => 9000
             }) == %{"input" => %{"language" => "fr"}, "limit" => 20, "offset" => 500}
    end

    test "a filter, a sort, a load or a result type is refused before it runs", ctx do
      hidden = notice!(ctx.site.id, %{published: false})
      nobody = nobody(ctx)

      for {key, value} <- [
            {"filter", %{"published" => false}},
            {"sort", [%{"field" => "secret", "direction" => "asc"}]},
            {"load", ["secret"]},
            {"result_type", "count"}
          ],
          args <- [%{key => value}, %{"input" => %{"language" => "en"}, key => value}] do
        assert {:refused, {:invalid, sentence, _table}} =
                 MishkaAutomation.Hub.Call.run(nobody, "board.notices", args)

        assert sentence =~ "does not take #{key}"
        assert sentence =~ "(limit, offset)"
      end

      # A read of one record takes no limit or offset either.
      assert {:refused, {:invalid, sentence, _table}} =
               MishkaAutomation.Hub.Call.run(nobody, "board.notice", %{
                 "input" => %{"slug" => hidden.slug},
                 "limit" => 5
               })

      assert sentence =~ "does not take limit"
    end

    test "the schema a stranger is shown names only what it may send", ctx do
      nobody = nobody(ctx)
      list = Open.schema(assert_open(nobody, "board.notices"))

      assert list["properties"] |> Map.keys() |> Enum.sort() == ~w(input limit offset)
      assert list["properties"]["limit"]["maximum"] == Open.limit()
      assert list["properties"]["offset"]["maximum"] == Open.deepest()
      assert Map.keys(list["properties"]["input"]["properties"]) == ["language"]
      assert list["additionalProperties"] == false

      one = Open.schema(assert_open(nobody, "board.notice"))
      assert Map.keys(one["properties"]) == ["input"]
      assert one["required"] == ["input"]

      for schema <- [list, one],
          do: refute(JSON.encode!(schema) =~ ~r/filter|sort|result_type|secret|author_id/)
    end

    test "one notice by its slug, never an unpublished one", ctx do
      shown = notice!(ctx.site.id)
      hidden = notice!(ctx.site.id, %{published: false})
      nobody = nobody(ctx)

      assert [%{"id" => id} = record] =
               assert_open_answers(nobody, "board.notice", %{"input" => %{"slug" => shown.slug}})

      assert id == shown.id
      assert_only_fields(record, nobody, "board.notice")

      assert {:failed, _sentence} =
               MishkaAutomation.Hub.Call.run(nobody, "board.notice", %{
                 "input" => %{"slug" => hidden.slug}
               })
    end

    test "a check that asks a person first is a refusal for nobody", ctx do
      :ok = plug_in("hub:checks", MishkaAutomation.Test.Hooks.HubAskingCheck)

      assert {:refused, {:check, _sentence}} =
               MishkaAutomation.Hub.Call.run(nobody(ctx), "board.notices", %{})
    end

    test "a refusing check refuses nobody too", ctx do
      :ok = plug_in("hub:checks", HubRefusingCheck)

      assert {:refused, {:check, _sentence}} =
               MishkaAutomation.Hub.Call.run(nobody(ctx), "board.notices", %{
                 "input" => %{"language" => "blocked"}
               })
    end
  end

  describe "open [...] in agent_rules" do
    test "forbids a stranger every other action, even one a bypass opens, when the hub is skipped",
         ctx do
      notice = notice!(ctx.site.id)
      open = %{shared: %{hub: Open.shared(nobody(ctx))}}

      assert {:ok, [_one]} =
               Ash.read(Notice, action: :everything, actor: nil, tenant: ctx.site.id)

      assert {:ok, []} =
               Ash.read(Notice,
                 action: :everything,
                 actor: nil,
                 tenant: ctx.site.id,
                 context: open
               )

      assert {:error, %Ash.Error.Forbidden{}} =
               Ash.read(Notice,
                 action: :everything,
                 actor: nil,
                 tenant: ctx.site.id,
                 context: open,
                 authorize_with: :error
               )

      assert {:ok, [found]} =
               Ash.read(Notice,
                 action: :public_list,
                 actor: nil,
                 tenant: ctx.site.id,
                 context: open
               )

      assert found.id == notice.id

      assert MishkaAutomation.Hub.AgentRules.Info.open(Notice) == [
               :public_list,
               :public_get,
               :members
             ]
    end
  end

  describe "making an open MCP" do
    test "a site admin and a master make one on a site no master touched", ctx do
      admin = create_user_with_permissions!([@manage], site_id: ctx.other.id)

      assert {:ok, %{access: :open}} =
               MishkaAutomation.HubMcp
               |> Ash.Changeset.for_create(
                 :add,
                 %{key: "mine", name: "Mine", tools: @open, access: :open, why: "Public"},
                 actor: admin,
                 tenant: ctx.other.id
               )
               |> Ash.create()

      assert {:ok, %{access: :open}} =
               MishkaAutomation.HubMcp
               |> Ash.Changeset.for_create(
                 :master_add,
                 %{
                   site_id: ctx.other.id,
                   key: "theirs",
                   name: "Theirs",
                   tools: @open,
                   access: :open,
                   why: "Public"
                 },
                 actor: ctx.master
               )
               |> Ash.create()
    end

    test "is refused on a site a master closed", ctx do
      admin = create_user_with_permissions!([@manage], site_id: ctx.other.id)
      close_site!(ctx.other.id, ctx.master)

      assert {:error, error} =
               MishkaAutomation.HubMcp
               |> Ash.Changeset.for_create(
                 :add,
                 %{key: "open", name: "Open", tools: @open, access: :open, why: "Public"},
                 actor: admin,
                 tenant: ctx.other.id
               )
               |> Ash.create()

      assert Exception.message(error) =~ "A master closed this site"
    end

    test "is refused with a tool not open to anyone, a change, people or no why", ctx do
      add = fn attrs ->
        MishkaAutomation.HubMcp
        |> Ash.Changeset.for_create(
          :add,
          Map.merge(
            %{
              key: "o#{System.unique_integer([:positive])}",
              name: "Open",
              access: :open,
              why: "Public",
              tools: @open
            },
            attrs
          ),
          actor: ctx.admin,
          tenant: ctx.site.id
        )
        |> Ash.create()
      end

      assert {:error, _staff_tool} = add.(%{tools: ["board.all_notices"]})
      assert {:error, _writes} = add.(%{reads_only: false})
      assert {:error, _people} = add.(%{people: [ctx.admin.id]})
      assert {:error, _no_why} = add.(%{why: nil})

      assert {:error, _over} =
               add.(%{calls_a_minute_each: OpenLimits.ceilings(ctx.site.id).each_most + 1})

      assert {:ok, _made} = add.(%{})
    end

    test "is refused with a tool the site set to Ask first or Never", ctx do
      for policy <- [:ask, :never] do
        {:ok, _} =
          MishkaAutomation.Settings.StandIns.set_tool_policy(
            ctx.master,
            ctx.site.id,
            MishkaAutomation.Tools.of("board.notices"),
            policy
          )

        assert {:error, _not_alone} =
                 MishkaAutomation.HubMcp
                 |> Ash.Changeset.for_create(
                   :add,
                   %{
                     key: "o#{System.unique_integer([:positive])}",
                     name: "Open",
                     access: :open,
                     why: "Public",
                     tools: ["board.notices"]
                   },
                   actor: ctx.admin,
                   tenant: ctx.site.id
                 )
                 |> Ash.create()
      end
    end

    test "opening one revokes its keys and keeps one line of who and why", ctx do
      staff = hub_mcp!(key: "desk", tools: @open, actor: ctx.admin, tenant: ctx.site.id)
      key = hub_key!(group: "desk", actor: ctx.admin, tenant: ctx.site.id)
      ref = :telemetry_test.attach_event_handlers(self(), [HubMcpOpened.event()])

      staff
      |> Ash.Changeset.for_update(:edit, %{access: :open, why: "Public notices"},
        actor: ctx.admin,
        tenant: ctx.site.id
      )
      |> Ash.update!()

      assert_receive {[:mishka_cms, :automation_hub, :open, :opened], ^ref, %{revoked: 1}, _meta}
      revoked = Ash.get!(HubClient, key.id, authorize?: false, tenant: ctx.site.id)
      assert revoked.revoked_at

      assert [%ToolChange{kind: :mcp_opened, reason: "Public notices"}] =
               ToolChange
               |> Ash.Query.filter(tool == "mcp:desk")
               |> Ash.read!(authorize?: false, tenant: ctx.site.id)
    end

    test "opening one tells every master but the one who did it, once; an Edit tells nobody",
         ctx do
      other_master = create_user_with_permissions!(["*"], [])

      mcp =
        hub_mcp!(
          key: "docs",
          name: "Docs",
          access: :open,
          tools: @open,
          why: "So agents read our docs",
          actor: ctx.admin,
          tenant: ctx.site.id
        )

      for master <- [ctx.master, other_master] do
        assert [told] = open_made(master, mcp)
        assert told.link =~ "/automation/hub/mcps/docs"
        assert told.body =~ "Docs" and told.body =~ "So agents read our docs"
      end

      assert open_made(ctx.admin, mcp) == []

      mcp
      |> Ash.Changeset.for_update(:edit, %{name: "Our docs"},
        actor: ctx.admin,
        tenant: ctx.site.id
      )
      |> Ash.update!()

      assert length(open_made(ctx.master, mcp)) == 1

      mine =
        hub_mcp!(
          key: "mine",
          access: :open,
          tools: @open,
          why: "Mine",
          actor: ctx.master,
          tenant: ctx.site.id
        )

      assert open_made(ctx.master, mine) == []
      assert [_told] = open_made(other_master, mine)
    end

    test "a plugin on hub:open_gate that raises before a refusing one refuses the save, naming it",
         ctx do
      :persistent_term.put({HubOpenGateShut, :test}, self())
      on_exit(fn -> :persistent_term.erase({HubOpenGateShut, :test}) end)
      :ok = plug_in("hub:open_gate", RaisingGate, %{priority: 1})
      :ok = plug_in("hub:open_gate", HubOpenGateShut, %{priority: 50})

      {result, log} =
        with_log(fn ->
          MishkaAutomation.HubMcp
          |> Ash.Changeset.for_create(
            :add,
            %{key: "gated", name: "Gated", access: :open, why: "Public", tools: @open},
            actor: ctx.admin,
            tenant: ctx.site.id
          )
          |> Ash.create()
        end)

      assert {:error, error} = result
      assert Exception.message(error) =~ inspect(RaisingGate)
      refute Exception.message(error) =~ HubOpenGateShut.sentence()
      assert log =~ inspect(RaisingGate)
      refute log =~ "an open gate's own bug"
      refute_received {:open_gate, _seen}

      assert [] ==
               MishkaAutomation.HubMcp
               |> Ash.Query.filter(key == "gated")
               |> Ash.read!(tenant: ctx.site.id, authorize?: false)
    end

    test "a plugin on hub:open_gate refuses a save with its own sentence", ctx do
      :persistent_term.put({HubOpenGateShut, :test}, self())
      on_exit(fn -> :persistent_term.erase({HubOpenGateShut, :test}) end)
      :ok = plug_in("hub:open_gate", HubOpenGateShut)
      ref = :telemetry_test.attach_event_handlers(self(), [HubMcpOpen.gate_refused_event()])

      assert {:error, error} =
               MishkaAutomation.HubMcp
               |> Ash.Changeset.for_create(
                 :add,
                 %{key: "gated", name: "Gated", access: :open, why: "Public", tools: @open},
                 actor: ctx.admin,
                 tenant: ctx.site.id
               )
               |> Ash.create()

      assert Exception.message(error) =~ HubOpenGateShut.sentence()
      site_id = ctx.site.id
      admin_id = ctx.admin.id

      assert_received {:open_gate,
                       %{site_id: ^site_id, key: "gated", actor: %{id: ^admin_id}, tools: tools}}

      assert Enum.sort(tools) == Enum.sort(@open)
      assert_received {_event, ^ref, %{count: 1}, %{site_id: ^site_id, key: "gated"}}

      assert {:ok, _staff} =
               MishkaAutomation.HubMcp
               |> Ash.Changeset.for_create(:add, %{key: "desk", name: "Desk", tools: @open},
                 actor: ctx.admin,
                 tenant: ctx.site.id
               )
               |> Ash.create()
    end

    test "takes no key", ctx do
      assert_raise Ash.Error.Invalid, ~r/takes no key/, fn ->
        hub_key!(group: "board", actor: ctx.admin, tenant: ctx.site.id)
      end
    end

    test "the open index follows the rows: a pause takes it out at once", ctx do
      assert Map.keys(MishkaCmsCore.Settings.get_own(HubOpenIndex.key(), %{}, ctx.site.id)) == [
               "board"
             ]

      assert {:ok, index} = HubOpenIndex.index(ctx.site.id)
      assert Map.keys(index) == ["board"]

      ctx.mcp
      |> Ash.Changeset.for_update(:pause, %{}, actor: ctx.admin, tenant: ctx.site.id)
      |> Ash.update!()

      assert MishkaCmsCore.Settings.get_own(HubOpenIndex.key(), %{}, ctx.site.id) == %{}
      assert Catalog.group(ctx.site.id, "board") == nil
    end

    test "a stranger's call reads no row of the MCP", ctx do
      {group, read} =
        MishkaAutomation.Test.Case.queries(fn -> Catalog.group(ctx.site.id, "board") end)

      assert group.access == :open
      refute "mishka_automation_hub_mcps" in read
    end
  end

  describe "the offer" do
    test "holds a tool the site turned off or set to Ask first, saying why", ctx do
      {offered, []} = Open.offer(ctx.site.id)
      assert offered |> Enum.map(& &1.name) |> Enum.sort() == Enum.sort(@open)

      {:ok, _} =
        MishkaAutomation.Settings.StandIns.set_tool_policy(
          ctx.master,
          ctx.site.id,
          MishkaAutomation.Tools.of("board.notices"),
          :ask
        )

      {:ok, _} =
        MishkaAutomation.Settings.StandIns.set_tool(
          ctx.master,
          ctx.site.id,
          MishkaAutomation.Tools.of("board.notice"),
          false
        )

      {offered, held} = Open.offer(ctx.site.id)
      assert offered == []

      assert held |> Map.new(fn {tool, why} -> {tool.name, why} end) == %{
               "board.notices" => :ask,
               "board.notice" => :off
             }

      assert {[], []} = Open.offer(nil)
    end

    property "is exactly what the save takes", ctx do
      tools = Enum.filter(Catalog.tools(), &(&1.open_to == :anyone))

      check all(
              policies <- list_of(member_of([nil, :alone, :ask, :never]), length: length(tools)),
              max_runs: 8
            ) do
        for {tool, policy} <- Enum.zip(tools, policies) do
          {:ok, _} =
            MishkaAutomation.Settings.StandIns.set_tool_policy(
              ctx.master,
              ctx.site.id,
              MishkaAutomation.Tools.of(tool.name),
              policy
            )
        end

        {offered, _held} = Open.offer(ctx.site.id)

        taken =
          for tool <- tools,
              MishkaAutomation.HubMcp
              |> Ash.Changeset.for_create(
                :add,
                %{key: "o", name: "Open", access: :open, why: "Public", tools: [tool.name]},
                actor: ctx.admin,
                tenant: ctx.site.id
              )
              |> Map.fetch!(:valid?),
              do: tool.name

        assert Enum.sort(taken) == offered |> Enum.map(& &1.name) |> Enum.sort()
      end
    end

    test "a refusal names the held tools and how many", ctx do
      assert {:error, error} =
               MishkaAutomation.HubMcp
               |> Ash.Changeset.for_create(
                 :add,
                 %{
                   key: "o",
                   name: "Open",
                   access: :open,
                   why: "Public",
                   tools: ["board.all_notices", "board.hide", "board.my_notices", "x.y"]
                 },
                 actor: ctx.admin,
                 tenant: ctx.site.id
               )
               |> Ash.create()

      message = error |> Exception.message() |> plain()
      assert message =~ "4 tools are not open to anyone here"
      assert message =~ "board.all_notices, board.hide, board.my_notices among them"
    end
  end

  describe "the master's switch" do
    test "only a master closes or opens a site again, each change one line of the activity log",
         ctx do
      on_exit(fn -> MishkaCmsCore.Settings.put(Open.closed_key(), []) end)

      assert {:error, %Ash.Error.Forbidden{}} =
               MishkaAutomation.close_hub_sites([ctx.site.id], nil, actor: ctx.admin)

      assert Open.allowed?(ctx.site.id)

      assert {:ok, closed} =
               MishkaAutomation.close_hub_sites([ctx.site.id, ctx.other.id], nil,
                 actor: ctx.master
               )

      assert closed.kind == :closed_sites and Open.closed?(ctx.other.id)
      refute Open.allowed?(ctx.site.id)
      assert MishkaAutomation.Activity.ToolChanges.entry_from_row(row(closed)).severity != :warn

      assert {:error, _no_why} =
               MishkaAutomation.close_hub_sites([ctx.site.id], nil, actor: ctx.master)

      assert Open.closed?(ctx.other.id)

      assert {:ok, opened} =
               MishkaAutomation.close_hub_sites([ctx.site.id], "Its docs are public",
                 actor: ctx.master
               )

      assert Open.allowed?(ctx.other.id) and Open.closed?(ctx.site.id)

      entry = MishkaAutomation.Activity.ToolChanges.entry_from_row(row(opened))

      assert entry.severity == :warn
      assert entry.message =~ "without sign-in"
    end

    test "only a master sets the ceilings, each within its most", ctx do
      assert {:error, %Ash.Error.Forbidden{}} =
               MishkaAutomation.set_hub_open_limits(%{each_most: 10}, "Less", actor: ctx.admin)

      assert {:error, _too_big} =
               MishkaAutomation.set_hub_open_limits(%{each_most: 10_000_000}, "More",
                 actor: ctx.master
               )

      assert {:ok, _line} =
               MishkaAutomation.set_hub_open_limits(%{each_most: 10}, "Less", actor: ctx.master)

      assert OpenLimits.ceilings(ctx.site.id).each_most == 10

      assert {:ok, _line} = MishkaAutomation.set_hub_open_limits(%{}, "Back", actor: ctx.master)
      assert OpenLimits.ceilings(ctx.site.id).each_most == OpenLimits.shipped().each_most
    end
  end

  defp row(line),
    do: %{
      "action" => "tool_" <> Atom.to_string(line.kind),
      "event_id" => line.id,
      "source_id" => line.tool,
      "payload" => %{
        "tool" => line.tool,
        "from" => line.from,
        "to" => line.to,
        "reason" => line.reason
      }
    }

  describe "the log" do
    test "five hundred calls in a minute are one row, with their counts", ctx do
      mcp = %{site_id: ctx.site.id, group: "board", mcp_id: ctx.mcp.id}
      minute = OpenLog.minute()

      for _n <- 1..500, do: OpenLog.note(mcp, :ok, %{}, at: minute)
      assert Ash.read!(HubCall, authorize?: false, tenant: ctx.site.id) == []

      ref = :telemetry_test.attach_event_handlers(self(), [OpenLog.flushed_event()])
      OpenLog.note(mcp, :ok, %{}, at: minute + 1)
      assert_receive {_event, ^ref, _measurements, _meta}

      assert [%HubCall{tool: "open", client_id: nil, user_id: nil, args: args}] =
               Ash.read!(HubCall, authorize?: false, tenant: ctx.site.id)

      assert args["ok"] == 500
    end

    test "a quiet MCP's last minute is written by the minute's job, reading no row", ctx do
      mcp = %{site_id: ctx.site.id, group: "board", mcp_id: ctx.mcp.id}
      for _n <- 1..3, do: OpenLog.note(mcp, :ok, %{}, at: OpenLog.minute() - 1)

      {result, read} =
        MishkaAutomation.Test.Case.queries(fn ->
          MishkaAutomation.HubCall
          |> Ash.ActionInput.for_action(:flush_open, %{})
          |> Ash.run_action(authorize?: false)
        end)

      assert {:ok, looked} = result
      assert looked >= 1
      refute "mishka_automation_hub_mcps" in read

      assert [%HubCall{tool: "open", args: %{"ok" => 3}}] =
               Ash.read!(HubCall, authorize?: false, tenant: ctx.site.id)
    end

    test "a refused call writes its own row once a minute, with no address", ctx do
      mcp = %{site_id: ctx.site.id, group: "board", mcp_id: ctx.mcp.id}
      minute = OpenLog.minute()

      for _n <- 1..30,
          do: OpenLog.note(mcp, :refused, %{tool: "board.hide", reason: "not_found"}, at: minute)

      assert [%HubCall{outcome: :refused} = row] =
               Ash.read!(HubCall, authorize?: false, tenant: ctx.site.id)

      refute inspect(row) =~ "127.0.0.1"
    end

    test "a minute's row counts every call, answered and refused, and the day sums the calls",
         ctx do
      mcp = %{site_id: ctx.site.id, group: "board", mcp_id: ctx.mcp.id}
      minute = OpenLog.minute()

      for _n <- 1..3, do: OpenLog.note(mcp, :ok, %{tool: "board.notices"}, at: minute)

      for _n <- 1..2,
          do: OpenLog.note(mcp, :refused, %{tool: "board.hide", reason: "not_found"}, at: minute)

      ref = :telemetry_test.attach_event_handlers(self(), [OpenLog.flushed_event()])
      OpenLog.note(mcp, :ok, %{tool: "board.notices"}, at: minute + 1)
      assert_receive {_event, ^ref, %{ok: 3, refused: 2}, _meta}

      rows = Ash.read!(HubCall, authorize?: false, tenant: ctx.site.id)
      assert [counted] = Enum.filter(rows, &(&1.reason == "minute"))
      assert [refused] = Enum.filter(rows, &(&1.reason == "not_found"))

      assert counted.outcome == :refused

      assert plain(Cells.line_text(counted)) ==
               "Anyone (no sign-in) · 5 calls: 3 answered, 2 refused"

      assert plain(Cells.line_text(refused)) ==
               "Anyone (no sign-in) · board.hide · refused: not a tool it may use"

      # Five calls written in the minute's row and one of this minute in memory: six, not two rows.
      assert {:ok, %{"board" => %{calls: 6}}} = Numbers.by_group(ctx.site.id, ["board"])
      assert {:ok, %{calls: 6, answered: 4, refused: 2}} = Numbers.of(ctx.site.id)
    end

    test "an address's hash is another the next day" do
      today = Date.utc_today()
      hash = OpenLimits.address_hash("203.0.113.9", today)

      assert hash == OpenLimits.address_hash("203.0.113.9", today)
      refute hash == OpenLimits.address_hash("203.0.113.9", Date.add(today, 1))
      refute hash =~ "203"
    end
  end

  defp plain(text), do: String.replace(text, ["\u2068", "\u2069"], "")

  defp attach_dropped do
    ref = make_ref()
    me = self()

    :telemetry.attach(
      {__MODULE__, ref},
      Catalog.dropped_event(),
      fn _event, _measurements, meta, _config -> send(me, {:dropped, ref, meta}) end,
      nil
    )

    ref
  end

  defp collect_dropped(ref, found \\ %{}) do
    receive do
      {:dropped, ^ref, %{tool: tool, reason: reason}} ->
        collect_dropped(ref, Map.put(found, tool, reason))
    after
      0 ->
        :telemetry.detach({__MODULE__, ref})
        found
    end
  end
end
