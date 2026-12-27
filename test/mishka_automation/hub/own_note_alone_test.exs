# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.OwnNoteAloneTest do
  @moduledoc """
  An agent keeps a note in its own person's notebook without asking while only the tool's own
  default asks (#381, `MishkaAutomation.Hub.AloneWhen`). Every rule, a shared memory and a run ask as
  before; one yes is enough; and who has nobody to say yes for them is told so.
  """
  # The hub's tools are plugins on global events, and the settings cache is the node's.
  use MishkaAutomation.Test.Case, async: false
  use MishkaAutomation.Test.HubToolCase, module: MishkaAutomation.Hooks.HubTools

  import MishkaAutomation.Test.Knowledge, only: [note!: 2, index!: 1, reader: 2, share_request: 1]

  require Ash.Query

  alias MishkaAutomation.Hub.{Call, Catalog, Rule, Rules}
  alias MishkaAutomation.Hub.Page.{Agent, Facts}
  alias MishkaAutomation.{Knowledge, KnowledgeNote, Scope, Tools, Wait}
  alias MishkaAutomation.Knowledge.KeptNotice
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomationWeb.Library.Page
  alias MishkaCmsCore.Notify.Notification

  @save "knowledge.save"
  @title "Orders ship on Monday"
  @beside "Runs alone for a note in the person's own notebook"

  @writer [
    "admin:dashboard:automation:knowledge",
    "admin:dashboard:automation:knowledge:write"
  ]
  @decision "admin:dashboard:automation:decision"
  @share "admin:dashboard:automation:knowledge:share"

  defmodule AskCheck do
    @moduledoc false
    use MishkaInstaller.Event.Hook, event: "hub:checks", initial: %{priority: 10}

    @impl true
    def call(data), do: {:reply, %{data | ask: true}}
  end

  setup do
    people = people!([@share, @decision | @writer])
    {:ok, memory} = Knowledge.site_memory(people.site.id)

    Map.merge(people, %{
      memory: memory,
      owner: reader(people.site, permissions: [@decision | @writer]),
      # May write Knowledge, and cannot open Decisions.
      quiet: reader(people.site, permissions: @writer)
    })
  end

  defp hub(user, ctx, opts \\ []) do
    user
    |> caller(
      ctx.site.id,
      Keyword.merge([read_only: false, client_name: "claude-code"], opts)
    )
    |> Map.merge(%{client_app: "Claude Code", client_kind: :key})
  end

  defp save(caller, more \\ %{}),
    do:
      call_tool(caller, @save, %{
        "input" => Map.merge(%{"title" => @title, "text" => "Ordered by Friday."}, more)
      })

  defp cards(ctx), do: Ash.read!(Wait, tenant: ctx.site.id, authorize?: false)
  defp notes(ctx), do: Ash.read!(KnowledgeNote, tenant: ctx.site.id, authorize?: false)
  defp kept(ctx, id), do: Ash.get!(KnowledgeNote, id, tenant: ctx.site.id, authorize?: false)

  defp bells(ctx, person),
    do:
      Notification
      |> Ash.Query.filter(user_id == ^person.id)
      |> Ash.read!(tenant: ctx.site.id, authorize?: false)

  defp policy!(ctx, policy),
    do: {:ok, _set} = StandIns.set_tool_policy(ctx.master, ctx.site.id, Tools.of(@save), policy)

  defp rule!(ctx, cap),
    do: {:ok, _rule} = Rules.add(ctx.master, ctx.site.id, %{tool: @save, cap: cap, line: "Ours"})

  defp approve!(card, person),
    do:
      {:ok, _answered} = Scope.update(card, :answer, %{answer: %{"answer" => "approved"}}, person)

  defp found(ctx, person) do
    index!(ctx.site)

    %{"hits" => hits} =
      person
      |> hub(ctx)
      |> call_tool("knowledge.search", %{"query" => "orders"})
      |> assert_allowed()

    Enum.map(hits, & &1["title"])
  end

  describe "with only the tool's own default" do
    test "a note for the person's own notebook is kept with no card, names its agent and key, and waits for one look of theirs",
         ctx do
      for person <- [ctx.owner, ctx.quiet, ctx.master] do
        assert %{"id" => id, "scope" => "personal", "memory_name" => "My notebook"} =
                 answer = person |> hub(ctx) |> save() |> assert_allowed()

        assert answer["state"] == "needs_approval"
        assert answer["said"] =~ "Kept for your person alone"
        assert answer["said"] =~ "search does not find it"

        assert %{scope: :personal, added_through: :agent, inserted_at: %DateTime{}} =
                 note = kept(ctx, id)

        assert note.owner_id == person.id
        assert note.added_by_agent == "Claude Code (access key claude-code)"

        assert cards(ctx) == []
        assert share_request(note) == nil

        assert [%{link: link}] =
                 Enum.filter(bells(ctx, person), &(&1.type == KeptNotice.notice()))

        assert link =~ id
      end
    end

    test "search finds it only once its person looked at it", ctx do
      %{"id" => id} = ctx.owner |> hub(ctx) |> save() |> assert_allowed()
      assert found(ctx, ctx.owner) == []

      {:ok, _mine} = ctx |> kept(id) |> Scope.update(:keep_mine, %{}, ctx.owner)
      assert found(ctx, ctx.owner) == [@title]
      assert found(ctx, ctx.admin) == []
    end

    test "so is one in a memory of their own, and a wish for the site by who may not share",
         ctx do
      %{memory_id: notebook} = note!(nil, actor: ctx.owner)

      for more <- [
            %{"memory_id" => notebook},
            %{"memory_id" => ctx.memory.id, "scope" => "personal"},
            %{"memory_id" => ctx.memory.id, "scope" => "site"},
            %{"memory_id" => ctx.memory.id}
          ] do
        assert %{"id" => id, "scope" => "personal"} =
                 ctx.owner |> hub(ctx) |> save(more) |> assert_allowed()

        assert %{owner_id: owner_id} = note = kept(ctx, id)
        assert owner_id == ctx.owner.id
        assert share_request(note) == nil
        assert Enum.any?(bells(ctx, ctx.owner), &(&1.link =~ id))
      end

      assert cards(ctx) == []
    end

    test "a shared memory asks: by who may share, for a scope others read, another person's too",
         ctx do
      %{memory_id: theirs} = note!(nil, actor: ctx.owner)
      input = %{"title" => @title, "text" => "Ordered by Friday."}

      assert {:asked, %{card: _card}} =
               ctx.admin |> hub(ctx) |> save(%{"memory_id" => ctx.memory.id})

      for more <- [
            %{"memory_id" => ctx.memory.id, "scope" => "project"},
            %{"memory_id" => ctx.memory.id, "scope" => "personal", "reach" => "project"},
            %{"memory_id" => theirs},
            %{"memory_id" => Ash.UUID.generate()}
          ] do
        assert {:ask_or_refused, _why} =
                 ctx.admin
                 |> hub(ctx)
                 |> Call.verdict(@save, %{"input" => Map.merge(input, more)})
                 |> not_alone()
      end

      assert notes(ctx) |> Enum.map(& &1.title) |> Enum.reject(&(&1 != @title)) == []
    end

    defp not_alone({:alone, _tool}), do: :alone
    defp not_alone({_ask_or_refused, why}), do: {:ask_or_refused, why}

    test "a workflow's run asks as before", ctx do
      origin = %{workflow_id: Ash.UUID.generate(), run_id: Ash.UUID.generate(), depth: 0}
      args = %{"input" => %{"title" => @title, "text" => "Ordered by Friday."}}

      assert {:alone, _tool} = ctx.owner |> hub(ctx) |> Call.verdict(@save, args)
      assert {:ask, _tool} = ctx.owner |> hub(ctx, origin: origin) |> Call.verdict(@save, args)
    end
  end

  describe "a choice or a rule of the site still wins" do
    test "the Library's Ask first, a rule of the site, of an MCP and of a key, and a check of the hub ask",
         ctx do
      {:ok, ask} = Rule.builder(%{tool: @save, cap: :ask})

      ways = [
        library: fn -> policy!(ctx, :ask) end,
        site: fn -> rule!(ctx, :ask) end,
        check: fn -> :ok = plug_in("hub:checks", AskCheck) end
      ]

      assert {:asked, %{card: id}} = ctx.owner |> hub(ctx, rules: [ask]) |> save()
      assert %{decision: %{"own" => true}} = Enum.find(cards(ctx), &(&1.id == id))

      {mcp, _caller} =
        sections_mcp!(ctx.master,
          site_id: ctx.site.id,
          apps: [:mishka_automation],
          reads_only: false
        )

      {:ok, _rules} = Rules.Row.add(ctx.master, {:mcp, mcp.id}, [%{tool: @save, cap: :ask}])
      assert {:asked, _card} = ctx.owner |> hub(ctx, group: mcp.key) |> save(%{"title" => "Mcp"})

      for {way, set} <- ways do
        assert %{"state" => _kept} =
                 ctx.owner |> hub(ctx) |> save(%{"title" => "Before #{way}"}) |> assert_allowed()

        set.()

        assert {:asked, _card} = ctx.owner |> hub(ctx) |> save(%{"title" => "After #{way}"}),
               "#{way} does not ask"

        unset(ctx, way)
      end
    end

    defp unset(ctx, :library), do: policy!(ctx, nil)

    defp unset(ctx, :site) do
      [%{id: id}] = Enum.filter(Rules.of(ctx.site.id).rules, &(&1.source == :site))
      :ok = Rules.remove(ctx.master, ctx.site.id, id, "Tried")
    end

    defp unset(_ctx, :check), do: :ok

    test "Never and a key that only reads refuse it", ctx do
      ctx.owner |> hub(ctx, read_only: true) |> save() |> assert_denied()
      policy!(ctx, :never)
      ctx.owner |> hub(ctx) |> save() |> assert_denied()
      assert notes(ctx) == []
    end
  end

  describe "a note asked about" do
    setup ctx do
      policy!(ctx, :ask)
      :ok
    end

    test "is kept at once by its person's yes, whatever its memory says of an agent's notes",
         ctx do
      for more <- [%{}, %{"memory_id" => ctx.memory.id, "scope" => "site", "title" => "Orders"}] do
        hub = hub(ctx.owner, ctx)
        assert {:asked, %{call: call, card: id}} = save(hub, more)
        Wait |> Ash.get!(id, tenant: ctx.site.id, authorize?: false) |> approve!(ctx.owner)

        assert {:ok, %{"state" => "fresh", "scope" => "personal", "said" => said}} =
                 Call.status(hub, call)

        assert said == "Kept. Search finds it."
      end

      assert Enum.sort(found(ctx, ctx.owner)) == ["Orders", @title]
      assert found(ctx, ctx.admin) == []
    end

    test "for a shared memory it waits there still, since others would read it", ctx do
      hub = hub(ctx.admin, ctx)
      assert {:asked, %{call: call, card: id}} = save(hub, %{"memory_id" => ctx.memory.id})
      Wait |> Ash.get!(id, tenant: ctx.site.id, authorize?: false) |> approve!(ctx.admin)
      assert {:ok, %{"state" => "needs_approval", "scope" => "site"}} = Call.status(hub, call)
    end

    test "has nobody to say yes when its person cannot open Decisions: no card, no bell, and the agent is told what an admin can change",
         ctx do
      assert {:refused, {:check, said}} = ctx.quiet |> hub(ctx) |> save()

      assert said =~ "asks first for #{@save}"
      assert said =~ "they cannot open Decisions"
      assert said =~ "an admin can let them open Decisions, or change what asks first"

      assert cards(ctx) == []
      assert bells(ctx, ctx.quiet) == []
      assert notes(ctx) == []

      assert [%{outcome: :refused, tool: @save}] =
               MishkaAutomation.HubCall
               |> Ash.Query.filter(tool == ^@save)
               |> Ash.read!(tenant: ctx.site.id, authorize?: false)
    end
  end

  test "the hub's pages and the Library say it beside Asks first, and only while the default asks",
       ctx do
    tool = Enum.find(Catalog.tools(), &(&1.name == @save))
    beside = fn -> Facts.tool_beside(tool, Facts.tool_choices(ctx.site.id)) end

    agent = fn ->
      %{change: change} = Agent.of(ctx.site.id, [tool])
      change |> hd() |> Map.take([:asks?, :asks_when])
    end

    chosen = fn ->
      ctx.site.id |> Page.tools(ctx.master) |> Enum.find(&(&1.name == @save)) |> Map.get(:chosen?)
    end

    assert beside.() == @beside
    assert Facts.tool_beside(tool, Facts.tool_choices(nil)) == @beside
    assert agent.() == %{asks?: true, asks_when: @beside}
    refute chosen.()

    policy!(ctx, :ask)
    assert beside.() == nil
    assert agent.() == %{asks?: true, asks_when: nil}
    assert chosen.()
  end
end
