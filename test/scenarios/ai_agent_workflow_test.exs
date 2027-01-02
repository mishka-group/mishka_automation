# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Scenarios.AIAgentWorkflowTest do
  @moduledoc """
  Agent (`ai.agent`, #260) in workflows the real engine runs, against the
  stand-in provider (`MishkaAutomation.Test.AI`) and the MCP hub's test tools:

    * a read runs alone and a write the Library asks first waits on a Tool review card; the
      job ends, the person approves, the same conversation goes on, the write runs once as the
      person, and each round's prompt starts with the round before it;
    * the same with the engine stopped and started again between the card and its answer;
    * a rejection is told to the model, which ends: `stopped`;
    * a model that never stops is `capped` after its rounds, with a usage row for each round;
      a cap on tool calls stops it the same way;
    * a person of another site cannot answer the card;
    * at level 2 a tool that reaches outside asks, and a read runs alone;
    * a plugin of `"automation:ai:tool:before_call"` refuses a call, and the model is told;
    * a tool the site never allows (#300) is not offered and never runs: at every level, for a
      master too, in the sandbox, in a workflow another one runs, and for a rule added while the
      card waits, while the fence decides or after the engine stopped;
    * a tool the step names and its model is not given (#304) is told in the log with why, once a
      step run; with none left the step ends `no_tools` before its model is asked;
    * a tool the model makes up is told unknown, and the loop goes on;
    * a turn the job's fallback answers on another wire keeps the message that wire builds, both
      ways round;
    * the engine stopped after a tool acted and before the turn was saved, in the tool, or before
      it: the tool never runs twice (#273), and the run says when a call's end is not known;
    * the engine stopped while the model was asked (#417): it is asked again, the turn and the log say so, and
      the call that was cut off has one usage row of its own;
    * a skill's file is read as a loop tool: counted under the cap, three in the whole step, each
      once and only by its exact path, with one use row for the step.

  The engine's jobs are drained in the test (`MishkaAutomation.Test.Engine.drain/1`).
  """
  # The step types, the hub's test tools and the stand-in's provider are plugins on global events.
  use MishkaAutomation.Test.Case, async: false

  import ExUnit.CaptureLog, only: [with_log: 1]
  import MishkaCmsCore.Test.Text, only: [unmarked: 1]

  require Ash.Query

  alias MishkaAutomation.{
    AgentTurn,
    Events,
    HubCall,
    KnowledgeNote,
    ModelJob,
    Project,
    Run,
    SkillUse,
    Usage
  }

  alias MishkaAutomation.AI.StepType.Agent.Asked
  alias MishkaAutomation.Settings.{Installed, Pipeline, SiteLimits, StandIns}
  alias MishkaAutomation.Spend
  alias MishkaAutomation.Spend.Cut
  alias MishkaAutomation.Test.{AI, Knowledge, Memory, OutsideServer}
  alias MishkaAutomation.Test.Hooks.{HubLedgerActions, HubOperations}
  alias MishkaAutomation.Test.HubLedger.Entry
  alias MishkaAutomation.Tools
  alias MishkaAutomation.Tools.Use
  alias MishkaAutomationWeb.Run.Page, as: RunPage
  alias MishkaCmsCore.Agent.{Actions, Operation}
  alias MishkaCmsCore.Install.Extensions

  @read "hub_test:project:read"
  @create "hub_test:project:create"
  @mail "agent_test.send_mail"
  @ledger "hub_ledger:entry:read"

  defmodule OutsideTools do
    @moduledoc "A test `\"hub:tools\"` plugin: a tool that reaches outside the site."
    use MishkaInstaller.Event.Hook, event: "hub:tools", initial: %{priority: 50}

    @impl true
    def call(%{tools: tools} = data),
      do:
        {:reply,
         %{
           data
           | tools:
               tools ++
                 [
                   %{
                     name: "agent_test.send_mail",
                     resource: MishkaAutomation.Project,
                     action: :create,
                     risk: :outside,
                     default: :alone,
                     open_to: :staff,
                     needs: ["admin:dashboard:automation:project"],
                     group: "content",
                     summary: "Send a mail"
                   }
                 ]
         }}
  end

  defmodule NoMail do
    @moduledoc "A test plugin that refuses every agent call of the mail tool."
    use MishkaInstaller.Event.Hook,
      event: "automation:ai:tool:before_call",
      initial: %{priority: 50}

    @impl true
    def call(%{tool: "agent_test.send_mail"} = data),
      do: {:reply, %{data | decision: {:refuse, "Mail is off for agents here."}}}

    def call(data), do: {:reply, data}
  end

  defmodule Raises do
    @moduledoc "A test plugin that raises on every agent tool call."
    use MishkaInstaller.Event.Hook,
      event: "automation:ai:tool:before_call",
      initial: %{priority: 10}

    @impl true
    def call(_data), do: raise(ArgumentError, "a fence plugin's own bug")
  end

  defmodule NoCreate do
    @moduledoc "A test plugin that refuses every agent call of the project create tool."
    use MishkaInstaller.Event.Hook,
      event: "automation:ai:tool:before_call",
      initial: %{priority: 50}

    @impl true
    def call(%{tool: "hub_test:project:create"} = data),
      do: {:reply, %{data | decision: {:refuse, "No new projects by agents."}}}

    def call(data), do: {:reply, data}
  end

  defmodule AsksEach do
    @moduledoc "A test plugin that has a person asked before every agent tool call."
    use MishkaInstaller.Event.Hook,
      event: "automation:ai:tool:before_call",
      initial: %{priority: 50}

    @impl true
    def call(data), do: {:reply, %{data | decision: :ask}}
  end

  defmodule BareRefuse do
    @moduledoc "A test plugin that refuses every agent tool call with no sentence."
    use MishkaInstaller.Event.Hook,
      event: "automation:ai:tool:before_call",
      initial: %{priority: 50}

    @impl true
    def call(data), do: {:reply, %{data | decision: {:refuse, :no}}}
  end

  defmodule AsksForMore do
    @moduledoc "A test plugin that has a model name its source before the step ends."
    use MishkaInstaller.Event.Hook,
      event: "automation:ai:agent:before_end",
      initial: %{priority: 50}

    @impl true
    def call(%{times: 0, text: text} = data) do
      case text =~ "Source:" do
        true -> {:reply, data}
        false -> {:reply, %{data | more: "Name your source."}}
      end
    end

    def call(data), do: {:reply, data}
  end

  defmodule RaisesAtTheEnd do
    @moduledoc "A test plugin that raises on the last answer of every agent step."
    use MishkaInstaller.Event.Hook,
      event: "automation:ai:agent:before_end",
      initial: %{priority: 50}

    @impl true
    def call(_data), do: raise(ArgumentError, "an end plugin's own bug")
  end

  defmodule StopsAfterTool do
    @moduledoc """
    A test plugin that holds the first create call right after its tool ran and its row was
    written, and tells the test its process: the engine stops there.
    """
    use MishkaInstaller.Event.Hook, event: "hub:call_sinks", initial: %{priority: 50}

    @impl true
    def call(%{call: %{tool: "hub_test:project:create"}} = data) do
      test = :persistent_term.get(__MODULE__, nil)

      if test && :persistent_term.erase(__MODULE__) do
        send(test, {:tool_ran, self()})
        Process.sleep(:infinity)
      end

      {:reply, data}
    end

    def call(data), do: {:reply, data}
  end

  defmodule DiesBeforeTool do
    @moduledoc "A test plugin of the tool fence that kills the step's process on its first create call."
    use MishkaInstaller.Event.Hook,
      event: "automation:ai:tool:before_call",
      initial: %{priority: 50}

    @impl true
    def call(%{tool: "hub_test:project:create"} = data) do
      if :persistent_term.erase(__MODULE__), do: Process.exit(self(), :kill)
      {:reply, data}
    end

    def call(data), do: {:reply, data}
  end

  defmodule BlocksNow do
    @moduledoc "A test plugin that adds the site's rule while the fence decides the call."
    use MishkaInstaller.Event.Hook,
      event: "automation:ai:tool:before_call",
      initial: %{priority: 50}

    @impl true
    def call(data) do
      :persistent_term.get(__MODULE__).()
      {:reply, data}
    end
  end

  setup :automation_site

  setup ctx do
    :ok = plug_in(Operation.event(), HubOperations)
    :ok = Extensions.mark_installed!(ctx.site.id, :mishka_automation, "0.0.1")
    policy!(ctx, @read, :alone)
    policy!(ctx, @create, :ask)

    stand_in = AI.stand_in!()
    AI.provider!(stand_in, actor: ctx.admin, tenant: ctx.site.id)
    %{stand_in: stand_in}
  end

  defp policy!(ctx, name, policy),
    do: {:ok, _} = StandIns.set_tool_policy(ctx.admin, ctx.site.id, Tools.of(name), policy)

  defp agent(settings),
    do: %{
      "id" => "agent",
      "type" => "ai.agent",
      "name" => "Agent",
      "settings" =>
        Map.merge(
          %{
            "prompt" => "Make a project named {{input.name}} if there is none.",
            "tools" => [@read, @create],
            "max_tokens" => 128
          },
          settings
        )
    }

  @pipes [
    %{"from" => "agent", "to" => "done"},
    %{"from" => "agent", "to" => "done", "on" => "stopped"},
    %{"from" => "agent", "to" => "done", "on" => "capped"}
  ]

  defp workflow!(ctx, settings \\ %{}, level \\ 4, pipes \\ @pipes, sandbox \\ nil, checks \\ []) do
    draft = %{
      "meta" => %{"name" => "Agent desk"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "agent", "name" => "agent"}, %{"key" => "done", "name" => "done"}],
      "steps" => [
        settings
        |> agent()
        |> Map.merge(%{"group" => "agent", "sandbox" => sandbox, "checks" => checks}),
        %{
          "id" => "done",
          "group" => "done",
          "type" => "flow.log",
          "name" => "done",
          "settings" => %{"message" => "Agent: {{steps.agent.output.text}}"}
        }
      ],
      "pipes" => pipes
    }

    %{project_id: ctx.project.id, draft: draft}
    |> published_workflow!(opts(ctx))
    |> at_level!(level)
  end

  defp run!(ctx, workflow) do
    run = start_run!(%{workflow_id: workflow.id, input: %{"name" => "Launch"}}, opts(ctx))
    drain()
    reload(ctx, run)
  end

  defp reload(ctx, run), do: Ash.get!(Run, run.id, tenant: ctx.site.id, authorize?: false)

  defp cards(ctx, run) do
    ctx
    |> opts()
    |> MishkaAutomation.list_waits!()
    |> Enum.filter(&(&1.run_id == run.id and &1.kind == :decision and &1.state == :open))
  end

  defp answer!(ctx, card, answer, note \\ "Checked.") do
    MishkaAutomation.answer_wait!(card, %{"answer" => answer, "note" => note}, opts(ctx))
    drain()
  end

  defp turns(ctx, run) do
    AgentTurn
    |> Ash.Query.filter(run_id == ^run.id)
    |> Ash.Query.sort(turn: :asc)
    |> Ash.read!(tenant: ctx.site.id, authorize?: false)
  end

  defp usages(ctx, run) do
    Usage
    |> Ash.Query.filter(run_id == ^run.id)
    |> Ash.Query.sort(inserted_at: :asc)
    |> Ash.read!(tenant: ctx.site.id, authorize?: false)
  end

  defp projects(ctx, name) do
    Project
    |> Ash.Query.filter(name == ^name)
    |> Ash.read!(tenant: ctx.site.id, authorize?: false)
  end

  defp read_and_create(ctx) do
    AI.expect_call(
      ctx.stand_in,
      {:tool_calls,
       [
         {:text, "Let me look first."},
         {"hub_test-project-read", %{}},
         {"hub_test-project-create", %{"input" => %{"name" => "Launch"}}}
       ]}
    )
  end

  defp tool_results(body) do
    for %{"role" => "user", "content" => content} when is_list(content) <- body["messages"],
        %{"type" => "tool_result"} = result <- content,
        do: result
  end

  test "an agent that can change something is asked for again for each fix round, which says why",
       ctx do
    short = %{"check" => "rule.length", "options" => %{"path" => "output.text", "most" => 10}}
    AI.expect_call(ctx.stand_in, {:text, "There is a project already."})
    run = run!(ctx, workflow!(ctx, %{}, 1, @pipes, nil, [short]))

    assert [first] = cards(ctx, run)
    refute first.decision["body"] =~ "The rule is at most 10."
    answer!(ctx, first, "approved")

    assert [second] = cards(ctx, run)
    assert second.purpose == :level_gate
    assert unmarked(second.decision["title"]) == ~s(Let "Agent" run again? Fix round 1)
    assert unmarked(second.decision["body"]) =~ "Its checks sent it back for this:"
    assert unmarked(second.decision["body"]) =~ "The rule is at most 10."
  end

  describe "a write the Library asks first" do
    test "waits on a card, the job ends, and once approved the same conversation goes on",
         ctx do
      read_and_create(ctx)
      run = run!(ctx, workflow!(ctx))

      _first = AI.assert_asked(ctx.stand_in)
      assert run.state == :waiting
      assert [card] = cards(ctx, run)
      assert card.card_class == "tool_review"
      assert card.decision["on_reject"] == "told"
      assert card.decision["title"] == ~s(Let the agent use "Create a project"?)
      assert card.decision["body"] =~ "Name: Launch"
      assert card.decision["look"]["code"] =~ @create

      assert [%{"text" => "Create a project", "effect" => "change"} | _next] =
               card.decision["next"]

      assert projects(ctx, "Launch") == []

      assert [%{state: :asking, turn: 1, calls: calls}] = turns(ctx, run)
      assert %{@read => "ran", @create => "asked"} == Map.new(calls, &{&1["tool"], &1["state"]})

      AI.expect_call(ctx.stand_in, {:text, "Made the project Launch."})
      answer!(ctx, card, "approved")

      _second = AI.assert_asked(ctx.stand_in)
      run = reload(ctx, run)
      assert run.state == :succeeded
      assert run.data["steps"]["agent"]["outcome"] == "ok"
      assert run.data["steps"]["agent"]["output"]["text"] == "Made the project Launch."
      assert run.data["steps"]["agent"]["output"]["turns"] == 2

      # The write ran once, as the person who started the run, through the hub's door.
      assert [_one] = projects(ctx, "Launch")

      assert [%HubCall{tool: @create, outcome: :ok} = call] =
               HubCall
               |> Ash.Query.filter(tool == @create)
               |> Ash.read!(tenant: ctx.site.id, authorize?: false)

      assert call.user_id == ctx.admin.id
    end

    test "each round's prompt starts with the round before, with a usage row and a model line each",
         ctx do
      read_and_create(ctx)
      run = run!(ctx, workflow!(ctx))
      %{body: first} = AI.assert_asked(ctx.stand_in)
      assert [card] = cards(ctx, run)

      AI.expect_call(ctx.stand_in, {:text, "Made the project Launch."})
      answer!(ctx, card, "approved")
      %{body: second} = AI.assert_asked(ctx.stand_in)

      assert List.starts_with?(second["messages"], first["messages"])
      assert second["system"] == first["system"]
      assert [read, created] = tool_results(second)
      refute read["is_error"]
      assert created["content"] =~ "Launch"

      assert ["#{run.id}:agent:1:1:1:0", "#{run.id}:resume:s1:agent:1:1:2:0"] ==
               ctx |> usages(run) |> Enum.map(& &1.key)

      assert [%{state: :tools}, %{state: :answered}] = turns(ctx, run)

      assert 2 ==
               MishkaAutomation.RunEvent
               |> Ash.Query.filter(run_id == ^run.id and kind == "model_call")
               |> Ash.count!(tenant: ctx.site.id, authorize?: false)
    end

    test "survives the engine stopping and starting between the card and its answer", ctx do
      read_and_create(ctx)
      run = run!(ctx, workflow!(ctx))
      _first = AI.assert_asked(ctx.stand_in)
      assert [card] = cards(ctx, run)

      stop_engine!()

      AI.expect_call(ctx.stand_in, {:text, "Done."})
      answer!(ctx, card, "approved")

      _second = AI.assert_asked(ctx.stand_in)
      run = reload(ctx, run)
      assert run.state == :succeeded
      assert [_one] = projects(ctx, "Launch")
      assert length(usages(ctx, run)) == 2
    end

    test "a rejection is told to the model, which ends: the step is stopped", ctx do
      read_and_create(ctx)
      run = run!(ctx, workflow!(ctx))
      _first = AI.assert_asked(ctx.stand_in)
      assert [card] = cards(ctx, run)

      AI.expect_call(ctx.stand_in, {:text, "I did not make it."})
      answer!(ctx, card, "rejected", "Not this week.")

      %{body: second} = AI.assert_asked(ctx.stand_in)
      assert [_read, denied] = tool_results(second)
      assert inspect(denied["content"]) =~ "Not this week."

      run = reload(ctx, run)
      assert run.state == :succeeded
      assert run.data["steps"]["agent"]["outcome"] == "stopped"
      assert projects(ctx, "Launch") == []

      assert Enum.any?(
               List.last(turns(ctx, run)).calls ++ hd(turns(ctx, run)).calls,
               &(&1["state"] == "denied")
             )
    end

    test "a call an outside server's tool does not take is told to the model, and no card opens",
         ctx do
      schema = %{
        "type" => "object",
        "properties" => %{"number" => %{"type" => "integer"}},
        "required" => ["number"]
      }

      outside = OutsideServer.start!(tools: [OutsideServer.tool("close", schema: schema)])

      MishkaAutomation.HubServer
      |> Ash.Changeset.for_create(
        :add,
        %{name: "Issues", url: outside.url, auth: "none", prefix: "issues"},
        opts(ctx)
      )
      |> Ash.create!()

      drain()
      workflow = workflow!(ctx, %{"tools" => ["outside:issues:close"]})
      AI.expect_call(ctx.stand_in, {:tool_calls, [{"outside-issues-close", %{"id" => 7}}]})
      AI.expect_call(ctx.stand_in, {:text, "I need its number."})
      run = run!(ctx, workflow)

      _asked = AI.assert_asked(ctx.stand_in)
      %{body: told} = AI.assert_asked(ctx.stand_in)
      assert [result] = tool_results(told)
      assert unmarked(inspect(result["content"])) =~ "number is required"
      assert cards(ctx, run) == []
      assert reload(ctx, run).state == :succeeded
      refute_received {:outside_server, _port, %{method: "tools/call"}}
    end

    test "a card for a removed server's tools ends and the model is told; one for others too stays",
         ctx do
      outside = OutsideServer.start!(tools: [OutsideServer.tool("close")])

      server =
        MishkaAutomation.HubServer
        |> Ash.Changeset.for_create(
          :add,
          %{name: "Issues", url: outside.url, auth: "none", prefix: "issues"},
          opts(ctx)
        )
        |> Ash.create!()

      drain()
      close = {"outside-issues-close", %{}}
      make = {"hub_test-project-create", %{"input" => %{"name" => "Launch"}}}
      workflow = workflow!(ctx, %{"tools" => [@create, "outside:issues:close"]})

      AI.expect_call(ctx.stand_in, {:tool_calls, [close]})
      alone = run!(ctx, workflow)
      _asked = AI.assert_asked(ctx.stand_in)
      AI.expect_call(ctx.stand_in, {:tool_calls, [close, make]})
      both = run!(ctx, workflow)
      _asked = AI.assert_asked(ctx.stand_in)
      assert [card] = cards(ctx, alone)
      assert [mixed] = cards(ctx, both)

      AI.expect_call(ctx.stand_in, {:text, "I could not close it."})
      server |> Ash.Changeset.for_update(:remove, %{why: "Not used"}, opts(ctx)) |> Ash.update!()
      drain()

      assert Ash.reload!(card, opts(ctx)).state == :cancelled
      %{body: told} = AI.assert_asked(ctx.stand_in)
      assert [result] = tool_results(told)
      assert unmarked(inspect(result["content"])) =~ "was removed"
      assert reload(ctx, alone).state == :succeeded
      assert [%{calls: [%{"state" => "refused"}]} | _last] = turns(ctx, alone)

      # The yes to the other card makes the project and closes nothing.
      assert [%{id: id}] = cards(ctx, both)
      assert id == mixed.id
      AI.expect_call(ctx.stand_in, {:text, "Made it, closed nothing."})
      answer!(ctx, mixed, "approved")
      _asked = AI.assert_asked(ctx.stand_in)
      assert [_one] = projects(ctx, "Launch")
      refute_received {:outside_server, _port, %{method: "tools/call"}}

      assert ["server_removed"] =
               HubCall
               |> Ash.Query.filter(run_id == ^alone.id)
               |> Ash.read!(tenant: ctx.site.id, authorize?: false)
               |> Enum.map(& &1.reason)
    end

    test "a second card in the same step waits again and goes on once answered", ctx do
      read_and_create(ctx)
      run = run!(ctx, workflow!(ctx))
      _first = AI.assert_asked(ctx.stand_in)
      assert [card] = cards(ctx, run)

      AI.expect_call(
        ctx.stand_in,
        {:tool_call, "hub_test-project-create", %{"input" => %{"name" => "Launch two"}}}
      )

      answer!(ctx, card, "approved")
      _second = AI.assert_asked(ctx.stand_in)
      run = reload(ctx, run)
      assert run.state == :waiting
      assert [again] = cards(ctx, run)
      assert again.id != card.id

      AI.expect_call(ctx.stand_in, {:text, "Made both."})
      answer!(ctx, again, "approved")
      _third = AI.assert_asked(ctx.stand_in)

      run = reload(ctx, run)
      assert run.state == :succeeded
      assert [_one] = projects(ctx, "Launch")
      assert [_two] = projects(ctx, "Launch two")
      assert length(usages(ctx, run)) == 3
    end

    test "a run acting for a master, or for a site's admin, changes its own site's note", ctx do
      old = "automation:knowledge_note:make_old"
      policy!(ctx, old, :ask)
      other = create_site!()
      memory = Knowledge.memory!(ctx.site)
      theirs = other |> Knowledge.memory!() |> Knowledge.note!(authorize?: false)
      workflow = workflow!(ctx, %{"tools" => [old]})
      wire = MishkaAutomation.AI.StepType.Agent.Tools.wire_name(old, %{})

      for person <- [create_user_with_permissions!(["*"], []), ctx.admin] do
        note = Knowledge.note!(memory, authorize?: false)

        AI.expect_call(
          ctx.stand_in,
          {:tool_calls,
           for(%{id: id} <- [note, theirs], do: {wire, %{"id" => id, "input" => %{"why" => "x"}}})}
        )

        run =
          start_run!(%{workflow_id: workflow.id, input: %{"name" => "Launch"}},
            actor: person,
            tenant: ctx.site.id
          )

        {_answered, log} =
          with_log(fn ->
            drain()
            _first = AI.assert_asked(ctx.stand_in)
            AI.expect_call(ctx.stand_in, {:text, "Marked it old."})
            Enum.each(cards(ctx, run), &answer!(ctx, &1, "approved"))
          end)

        %{body: second} = AI.assert_asked(ctx.stand_in)
        said = second |> tool_results() |> Enum.map(&inspect(&1["content"])) |> Enum.sort()
        assert [_, _] = said
        assert Enum.count(said, &(&1 =~ "No record of this id is here")) == 1
        assert Enum.count(said, &(&1 =~ note.id)) == 1
        assert reload(ctx, run).state == :succeeded
        refute log =~ "TenantRequired"

        assert Ash.get!(KnowledgeNote, note.id, tenant: ctx.site.id, authorize?: false).state ==
                 :old
      end

      assert Ash.get!(KnowledgeNote, theirs.id, tenant: other.id, authorize?: false).state != :old
    end

    test "a call its action would refuse asks nobody, whoever asks first, and the model is told",
         ctx do
      long = String.duplicate("x", 61)

      for {policy, settings} <- [{:ask, %{}}, {:alone, %{"ask_before" => [@create]}}] do
        policy!(ctx, @create, policy)

        AI.expect_call(
          ctx.stand_in,
          {:tool_calls, [{"hub_test-project-create", %{"input" => %{"name" => long}}}]}
        )

        AI.expect_call(ctx.stand_in, {:text, "The name is too long."})
        run = run!(ctx, workflow!(ctx, settings))

        assert cards(ctx, run) == []
        assert run.state == :succeeded
        _first = AI.assert_asked(ctx.stand_in)
        %{body: second} = AI.assert_asked(ctx.stand_in)
        assert [told] = tool_results(second)
        assert inspect(told["content"]) =~ "60"

        assert [%{calls: [%{"state" => "refused"}]} | _last] = turns(ctx, run)
      end

      assert projects(ctx, long) == []
    end

    test "a tool that fails in its own code is told in a plain sentence, to the model and on the turn",
         ctx do
      :ok = plug_in(Actions.event(), HubLedgerActions)
      policy!(ctx, @ledger, :alone)

      Ash.create!(Ash.Changeset.for_create(Entry, :create, %{title: "Kept"}, tenant: ctx.site.id),
        authorize?: false
      )

      wire = MishkaAutomation.AI.StepType.Agent.Tools.wire_name(@ledger, %{})
      AI.expect_call(ctx.stand_in, {:tool_calls, [{wire, %{"fields" => ["title", "broken"]}}]})
      AI.expect_call(ctx.stand_in, {:text, "It did not work."})

      {run, _log} = with_log(fn -> run!(ctx, workflow!(ctx, %{"tools" => [@ledger]})) end)

      _first = AI.assert_asked(ctx.stand_in)
      %{body: second} = AI.assert_asked(ctx.stand_in)
      assert [failed] = tool_results(second)
      kept = ctx |> turns(run) |> Enum.flat_map(& &1.calls) |> inspect()

      for said <- [inspect(failed["content"]), kept] do
        assert said =~ "The tool failed with an error in its own code"
        refute said =~ "unexpected error"
        refute said =~ "s3cr3t"
      end
    end

    test "a person of another site cannot answer the card", ctx do
      read_and_create(ctx)
      run = run!(ctx, workflow!(ctx))
      _first = AI.assert_asked(ctx.stand_in)
      assert [card] = cards(ctx, run)

      other_site = create_site!()

      stranger =
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other_site.id)

      assert {:error, _refused} =
               MishkaAutomation.answer_wait(card, %{"answer" => "approved"},
                 actor: stranger,
                 tenant: ctx.site.id
               )

      assert [_still_open] = cards(ctx, run)
      assert projects(ctx, "Launch") == []
    end
  end

  describe "in the Library, a call of an agent step" do
    @make "hub_test:project:create"
    @look "hub_test:project:read"

    test "is one of the tool's calls today, asked or refused as it was, with its run", ctx do
      workflow = workflow!(ctx)

      for {answer, text} <- [{"approved", "Done."}, {"rejected", "I stop."}] do
        read_and_create(ctx)
        run = run!(ctx, workflow)
        assert {:ok, waiting} = Use.numbers(@make, ctx.site.id)
        AI.expect_call(ctx.stand_in, {:text, text})
        [card] = cards(ctx, run)
        answer!(ctx, card, answer)
        assert {:ok, %{calls: calls}} = Use.numbers(@make, ctx.site.id)
        # A call counts once it is decided, and once.
        assert calls == waiting.calls + 1
      end

      assert {:ok, made} = Use.numbers(@make, ctx.site.id)
      assert %{calls: 2, asked: 2, refused: 1} = made
      assert Enum.sum(made.bars) == 2

      assert {:ok, %{calls: 2, asked: 0, refused: 0}} = Use.numbers(@look, ctx.site.id)

      assert %{@make => %{calls: 2, workflows: 1}, @look => %{calls: 2, workflows: 1}} =
               Use.library([@make, @look], ctx.site.id)

      assert {:ok, %{workflows: [%{calls: 2, steps: [_ask]}], ai_steps: 1, tool_steps: 0}} =
               Use.used_by(@make, ctx.site.id)

      assert {:ok, [no, yes]} = Use.hub_calls(@make, ctx.site.id)
      assert %{result: :refused, asked?: true, via: :run, workflow_name: "Agent desk"} = no
      assert %{result: :answered, asked?: true, workflow_id: id} = yes
      assert id == workflow.id
      assert is_integer(yes.run_number) and yes.run_id != no.run_id
    end

    test "one a rule or a plugin refuses is refused, with nobody asked", ctx do
      {:ok, _rule} = MishkaAutomation.block_step(@make, "A person does it.", opts(ctx))
      read_and_create(ctx)
      AI.expect_call(ctx.stand_in, {:text, "I cannot."})
      run!(ctx, workflow!(ctx))

      assert {:ok, %{calls: 1, asked: 0, refused: 1}} = Use.numbers(@make, ctx.site.id)
    end
  end

  describe "caps" do
    test "a model that never stops is capped after its rounds, with a usage row each", ctx do
      for _round <- 1..3,
          do: AI.expect_call(ctx.stand_in, {:tool_call, "hub_test-project-read", %{}})

      run = run!(ctx, workflow!(ctx, %{"rounds" => 3}))

      assert run.state == :succeeded
      assert run.data["steps"]["agent"]["outcome"] == "capped"
      assert run.data["steps"]["agent"]["output"]["capped"] == "rounds"
      assert run.data["steps"]["agent"]["output"]["turns"] == 3
      assert length(usages(ctx, run)) == 3
      assert length(turns(ctx, run)) == 3
      for _round <- 1..3, do: AI.assert_asked(ctx.stand_in)
      refute_received {:ai_stand_in, _port, _seen}
    end

    test "the site's own limit on rounds stops it first, whoever starts it, and the run says so",
         ctx do
      rows = SiteLimits.rows(ctx.site.id)
      {:ok, _} = SiteLimits.save(ctx.admin, ctx.site.id, rows, %{"agent_rounds" => 2})
      workflow = workflow!(ctx, %{"rounds" => 5})

      for person <- [ctx.admin, create_user_with_permissions!(["*"], [])] do
        for _round <- 1..2,
            do: AI.expect_call(ctx.stand_in, {:tool_call, "hub_test-project-read", %{}})

        started = [actor: person, tenant: ctx.site.id]
        run = start_run!(%{workflow_id: workflow.id, input: %{"name" => "Launch"}}, started)
        drain()
        run = reload(ctx, run)

        assert %{"outcome" => "capped", "output" => output} = run.data["steps"]["agent"]
        assert %{"capped" => "site_rounds", "turns" => 2} = output

        assert ctx |> log_lines(run) |> Enum.any?(&(&1 =~ "the site's limit on rounds"))
      end

      # The limit is in memory with the site's others: a turn asks no query for it.
      assert {2, []} = Memory.queries_anywhere(fn -> SiteLimits.agent_rounds(ctx.site.id) end)
    end

    test "a call past the cap on tool calls is refused, and the step is capped", ctx do
      AI.expect_call(
        ctx.stand_in,
        {:tool_calls,
         [{"hub_test-project-read", %{}}, {"hub_test-project-read", %{"limit" => 1}}]}
      )

      run = run!(ctx, workflow!(ctx, %{"max_tool_calls" => 1}))

      assert run.data["steps"]["agent"]["outcome"] == "capped"
      assert run.data["steps"]["agent"]["output"]["capped"] == "tool_calls"
      assert [%{calls: [%{"state" => "ran"}, %{"state" => "capped"}]}] = turns(ctx, run)
    end
  end

  describe "what a card says comes next" do
    test "the calls surely run; the steps after the agent only if it finishes", ctx do
      read_and_create(ctx)
      run = run!(ctx, workflow!(ctx))
      _asked = AI.assert_asked(ctx.stand_in)
      assert [%{decision: decision}] = cards(ctx, run)

      assert decision["then"] == "Then, if the agent finishes"

      assert [%{"text" => "Create a project"} = sure, %{"text" => "done", "later" => true}] =
               decision["next"]

      refute sure["later"]
    end

    test "on the last round the agent has, it stops there: only what its cap leads to follows",
         ctx do
      for pipes <- [
            [%{"from" => "agent", "to" => "done"}],
            [%{"from" => "agent", "to" => "done", "on" => "capped"}]
          ] do
        read_and_create(ctx)
        run = run!(ctx, workflow!(ctx, %{"rounds" => 1}, 4, pipes))
        _asked = AI.assert_asked(ctx.stand_in)
        assert [%{decision: decision}] = cards(ctx, run)

        assert decision["then"] == "Then the agent stops: this was the last round it has."
        assert [%{"text" => "Create a project"} | later] = decision["next"]
        reached = for %{"on" => "capped"} <- pipes, do: "done"
        assert Enum.map(later, & &1["text"]) == reached
      end
    end

    test "a step that asks before it runs is said to do what its widest tool does", ctx do
      for {tools, effect} <- [{[@read], "model"}, {[@read, @create], "change"}] do
        run = run!(ctx, workflow!(ctx, %{"tools" => tools}, 1))
        assert [%{decision: decision}] = cards(ctx, run)
        assert decision["level_gate"]
        assert [%{"id" => "agent", "effect" => ^effect}] = decision["next"]
      end
    end
  end

  describe "the level and the plugins" do
    setup do
      :ok = plug_in("hub:tools", OutsideTools)
      MishkaAutomation.Hub.Catalog.forget()
      on_exit(&MishkaAutomation.Hub.Catalog.forget/0)
      :ok
    end

    test "at level 2 a tool that reaches outside asks, and a read runs alone", ctx do
      AI.expect_call(
        ctx.stand_in,
        {:tool_calls,
         [
           {"hub_test-project-read", %{}},
           {"agent_test-send_mail", %{"input" => %{"name" => "Mail"}}}
         ]}
      )

      run = run!(ctx, workflow!(ctx, %{"tools" => [@read, @mail]}, 2))
      _first = AI.assert_asked(ctx.stand_in)

      assert run.state == :waiting
      assert [card] = cards(ctx, run)
      assert card.decision["look"]["code"] =~ ~s("tool": "#{@mail}")
      refute card.decision["look"]["code"] =~ @read
      assert [%{calls: calls}] = turns(ctx, run)
      assert %{@read => "ran", @mail => "asked"} == Map.new(calls, &{&1["tool"], &1["state"]})
    end

    test "a plugin refuses a call, and the model is told", ctx do
      :ok = plug_in(Events.ai_tool_before_call(), NoMail)

      AI.expect_call(
        ctx.stand_in,
        {:tool_call, "agent_test-send_mail", %{"input" => %{"name" => "Mail"}}}
      )

      AI.expect_call(ctx.stand_in, {:text, "Mail is off, so I stopped."})
      run = run!(ctx, workflow!(ctx, %{"tools" => [@mail]}))

      _first = AI.assert_asked(ctx.stand_in)
      %{body: second} = AI.assert_asked(ctx.stand_in)
      assert [refused] = tool_results(second)
      assert inspect(refused["content"]) =~ "Mail is off for agents here."
      assert run.data["steps"]["agent"]["outcome"] == "ok"
      assert projects(ctx, "Mail") == []
    end
  end

  describe "a plugin that reads the last answer" do
    test "has the model look at one more thing, as a turn of its own", ctx do
      :ok = plug_in(Events.ai_agent_before_end(), AsksForMore)
      AI.expect_call(ctx.stand_in, {:text, "It opens at nine."})
      AI.expect_call(ctx.stand_in, {:text, "It opens at nine. Source: the shop's page."})

      run = run!(ctx, workflow!(ctx))

      %{body: first} = AI.assert_asked(ctx.stand_in)
      %{body: second} = AI.assert_asked(ctx.stand_in)
      refute inspect(first["messages"]) =~ "Name your source."

      assert [%{"role" => "user"} = more, %{"role" => "assistant"} = said | _earlier] =
               Enum.reverse(second["messages"])

      assert inspect(said) =~ "It opens at nine."
      assert inspect(more) =~ "Name your source."
      assert [%{state: :tools}, %{state: :answered}] = turns(ctx, run)
      assert run.data["steps"]["agent"]["output"]["text"] =~ "Source: the shop's page."
    end

    test "is not asked once the step has no round left", ctx do
      :ok = plug_in(Events.ai_agent_before_end(), AsksForMore)
      AI.expect_call(ctx.stand_in, {:text, "It opens at nine."})
      run = run!(ctx, workflow!(ctx, %{"rounds" => 1}))

      assert run.data["steps"]["agent"]["outcome"] == "ok"
      assert run.data["steps"]["agent"]["output"]["text"] == "It opens at nine."
    end

    test "ends the step with the answer it has when it raises", ctx do
      :ok = plug_in(Events.ai_agent_before_end(), RaisesAtTheEnd)
      AI.expect_call(ctx.stand_in, {:text, "It opens at nine."})
      {run, log} = with_log(fn -> run!(ctx, workflow!(ctx)) end)

      assert run.data["steps"]["agent"]["output"]["text"] == "It opens at nine."
      assert log =~ inspect(RaisesAtTheEnd)
      refute log =~ "an end plugin's own bug"
    end
  end

  describe "a plugin of the tool fence that fails" do
    defp create_called(ctx) do
      AI.expect_call(
        ctx.stand_in,
        {:tool_call, "hub_test-project-create", %{"input" => %{"name" => "Launch"}}}
      )

      AI.expect_call(ctx.stand_in, {:text, "I could not make it."})
    end

    defp told(ctx, run) do
      _first = AI.assert_asked(ctx.stand_in)
      %{body: second} = AI.assert_asked(ctx.stand_in)
      assert [result] = tool_results(second)
      assert [%{calls: [%{"tool" => @create, "state" => "refused"}]} | _rest] = turns(ctx, run)
      assert cards(ctx, run) == []
      assert projects(ctx, "Launch") == []

      # The tool never ran: its one row in the hub's log is the refusal.
      assert [%{outcome: :refused, reason: "check", asked_first: false, ms: nil}] =
               HubCall
               |> Ash.Query.filter(tool == @create)
               |> Ash.read!(tenant: ctx.site.id, authorize?: false)

      inspect(result["content"])
    end

    test "raising before a refusing plugin refuses the call with its name, and writes nothing",
         ctx do
      policy!(ctx, @create, :alone)
      :ok = plug_in(Events.ai_tool_before_call(), Raises, %{priority: 10})
      :ok = plug_in(Events.ai_tool_before_call(), NoCreate, %{priority: 50})
      create_called(ctx)

      {run, log} = with_log(fn -> run!(ctx, workflow!(ctx)) end)

      told = told(ctx, run)
      assert told =~ inspect(Raises)
      refute told =~ "No new projects by agents."
      assert log =~ inspect(Raises)
      refute log =~ "a fence plugin's own bug"
      assert run.state == :succeeded
    end

    test "a call that would ask is refused, not asked, when a plugin raises", ctx do
      :ok = plug_in(Events.ai_tool_before_call(), Raises)
      create_called(ctx)

      {run, _log} = with_log(fn -> run!(ctx, workflow!(ctx)) end)

      assert told(ctx, run) =~ inspect(Raises)
      assert run.state == :succeeded
    end

    test "a refusal with no sentence still refuses, with a plain one", ctx do
      policy!(ctx, @create, :alone)
      :ok = plug_in(Events.ai_tool_before_call(), BareRefuse)
      create_called(ctx)

      run = run!(ctx, workflow!(ctx))

      assert told(ctx, run) =~ "A plugin refused this tool call."
    end

    test "a plugin whose package the site switched off is skipped on that site", ctx do
      policy!(ctx, @create, :alone)
      :ok = plug_in(Events.ai_tool_before_call(), NoCreate, %{extension: :fence_test})
      {:ok, _off} = Installed.set(ctx.admin, ctx.site.id, "fence_test", false, "Not now")
      refute NoCreate in Pipeline.chain(Events.ai_tool_before_call(), ctx.site.id)
      create_called(ctx)

      run = run!(ctx, workflow!(ctx))

      _first = AI.assert_asked(ctx.stand_in)
      %{body: second} = AI.assert_asked(ctx.stand_in)
      assert [result] = tool_results(second)
      refute inspect(result["content"]) =~ "No new projects by agents."
      assert [_made] = projects(ctx, "Launch")
      assert run.state == :succeeded
    end
  end

  test "a slow-down between rounds parks the run, and the wake bills no round again", ctx do
    AI.expect_call(ctx.stand_in, {:tool_call, "hub_test-project-read", %{}})
    AI.expect_call(ctx.stand_in, {:status, 429, [{"retry-after", "7"}]})
    AI.expect_call(ctx.stand_in, {:text, "Read them after the wait."})

    run = run!(ctx, workflow!(ctx))
    %{body: first} = AI.assert_asked(ctx.stand_in)
    _slowed = AI.assert_asked(ctx.stand_in)
    assert run.state == :waiting
    assert [%{turn: 1, state: :tools}] = turns(ctx, run)
    assert [_round_one] = usages(ctx, run)

    wait =
      Enum.find(
        Ash.read!(MishkaAutomation.Wait, tenant: ctx.site.id, authorize?: false),
        &(&1.run_id == run.id and &1.state == :open)
      )

    assert wait.kind == :timer

    MishkaAutomation.Repo.query!(
      "UPDATE mishka_automation_waits SET until = now() WHERE id = $1",
      [Ecto.UUID.dump!(wait.id)]
    )

    drain(scheduled: true)

    %{body: after_wait} = AI.assert_asked(ctx.stand_in)
    assert List.starts_with?(after_wait["messages"], first["messages"])
    refute_received {:ai_stand_in, _port, _seen}

    run = reload(ctx, run)
    assert run.state == :succeeded
    assert run.data["steps"]["agent"]["output"]["text"] == "Read them after the wait."

    assert ["#{run.id}:agent:1:1:1:0", "#{run.id}:resume:agent:1:1:2:0"] ==
             ctx |> usages(run) |> Enum.map(& &1.key)
  end

  test "a live skill's SKILL.md ends the agent's system prompt, and a skill not live fails it",
       ctx do
    {:ok, skill} =
      MishkaAutomation.create_skill(
        %{
          title: "House style",
          category: "writing",
          files: [
            %{
              "path" => "SKILL.md",
              "text" =>
                "---\nname: house-style\ndescription: Names a project.\n---\nName projects in one word.\n"
            }
          ]
        },
        opts(ctx)
      )

    AI.expect_call(ctx.stand_in, {:text, "Done."})
    run = run!(ctx, workflow!(ctx, %{"skills" => ["house-style"]}))
    assert run.state == :failed
    assert [%{attempt: 1, state: :failed}] = step_runs(run, opts(ctx))
    refute_received {:ai_stand_in, _port, _seen}

    MishkaAutomation.skill_go_live!(skill, 1, %{unchecked: true}, opts(ctx))
    run = run!(ctx, workflow!(ctx, %{"skills" => ["house-style"]}))

    %{body: body} = AI.assert_asked(ctx.stand_in)
    assert inspect(body["system"]) =~ "Name projects in one word."
    refute Enum.any?(body["tools"] || [], &(&1["name"] == "read_skill_file"))
    assert run.data["steps"]["agent"]["outcome"] == "ok"
  end

  describe "a skill's files" do
    @file_tool "read_skill_file"

    defp skill!(ctx) do
      names = Enum.map(1..4, &"notes/#{&1}.md")

      files =
        [
          %{
            "path" => "SKILL.md",
            "text" =>
              "---\nname: house-style\ndescription: Names a project.\n---\nRead #{Enum.join(names, ", ")}.\n"
          },
          %{"path" => "notes/secret.md", "text" => "Not named by SKILL.md."}
        ] ++ Enum.map(names, &%{"path" => &1, "text" => "The text of #{&1}"})

      %{title: "House style", category: "writing", files: files}
      |> MishkaAutomation.create_skill!(opts(ctx))
      |> MishkaAutomation.skill_go_live!(1, %{unchecked: true}, opts(ctx))
    end

    defp read(path), do: {@file_tool, %{"skill" => "house-style", "path" => path}}

    defp uses(ctx, run) do
      SkillUse
      |> Ash.Query.filter(run_id == ^run.id)
      |> Ash.read!(tenant: ctx.site.id, authorize?: false)
    end

    defp with_skill(ctx, extra \\ %{}),
      do: workflow!(ctx, Map.merge(%{"skills" => ["house-style"]}, extra))

    test "are read as a loop tool, fenced, with one use row that names what was read", ctx do
      skill!(ctx)
      loaded = watch_telemetry([MishkaAutomation.Skills.Uses.loaded_event()])
      AI.expect_call(ctx.stand_in, {:tool_calls, [read("notes/1.md")]})
      AI.expect_call(ctx.stand_in, {:tool_call, "hub_test-project-read", %{}})
      AI.expect_call(ctx.stand_in, {:text, "Named it."})

      workflow = with_skill(ctx)
      {run, queries} = Memory.queries_anywhere(fn -> run!(ctx, workflow) end)

      # One read of the live skills a model call, and one write for the whole step.
      assert %{"mishka_automation_skill_files" => 3, "mishka_automation_skill_uses" => 1} =
               Enum.frequencies(queries)

      %{body: first} = AI.assert_asked(ctx.stand_in)
      assert Enum.any?(first["tools"], &(&1["name"] == @file_tool))
      %{body: second} = AI.assert_asked(ctx.stand_in)
      assert [%{"content" => told}] = tool_results(second)
      assert inspect(told) =~ "<<<skill\\nThe text of notes/1.md\\nskill>>>"
      %{body: third} = AI.assert_asked(ctx.stand_in)
      assert third["tools"] == first["tools"]
      assert List.starts_with?(third["messages"], second["messages"])

      step = run.data["steps"]["agent"]
      assert step["outcome"] == "ok"
      assert step["output"]["tool_calls"] == 2

      assert [%{calls: [%{"tool" => @file_tool, "state" => "ran"}]} | _rest] = turns(ctx, run)

      assert [%{skill_slug: "house-style", state: :loaded, files_read: ["notes/1.md"]}] =
               uses(ctx, run)

      # Only the turn that first sent it kept the use: a turn that read nothing writes no row.
      event = MishkaAutomation.Skills.Uses.loaded_event()
      assert_receive {^event, ^loaded, _tokens, %{files_read: 1}}
      refute_received {^event, ^loaded, _tokens, _again}
    end

    test "are three in the whole step, each once, by the exact path SKILL.md names", ctx do
      skill!(ctx)

      AI.expect_call(
        ctx.stand_in,
        {:tool_calls, [read("notes/1.md"), read("notes/secret.md"), read("notes/../notes/2.md")]}
      )

      AI.expect_call(
        ctx.stand_in,
        {:tool_calls,
         [read("notes/1.md"), read("notes/2.md"), read("notes/3.md"), read("notes/4.md")]}
      )

      AI.expect_call(ctx.stand_in, {:text, "Named it."})
      run = run!(ctx, with_skill(ctx))

      _first = AI.assert_asked(ctx.stand_in)
      _second = AI.assert_asked(ctx.stand_in)
      %{body: third} = AI.assert_asked(ctx.stand_in)

      assert [sent, unnamed, walked, again, two, three, limit] =
               third |> tool_results() |> Enum.map(&inspect(&1["content"]))

      assert sent =~ "The text of notes/1.md"
      assert unnamed =~ "cannot be read"
      refute unnamed =~ "Not named by SKILL.md."
      assert walked =~ "cannot be read"
      assert again =~ "was sent above"
      assert two =~ "The text of notes/2.md"
      assert three =~ "The text of notes/3.md"
      assert limit =~ "limit of 3 skill files"

      assert [~w(ran refused refused), ~w(refused ran ran refused), []] ==
               ctx |> turns(run) |> Enum.map(fn turn -> Enum.map(turn.calls, & &1["state"]) end)

      assert [%{files_read: ["notes/1.md", "notes/2.md", "notes/3.md"]}] = uses(ctx, run)
    end

    test "count toward the step's cap on tool calls", ctx do
      skill!(ctx)
      AI.expect_call(ctx.stand_in, {:tool_calls, [read("notes/1.md"), read("notes/2.md")]})

      run = run!(ctx, with_skill(ctx, %{"max_tool_calls" => 1}))

      assert run.data["steps"]["agent"]["output"]["capped"] == "tool_calls"
      assert [%{calls: [%{"state" => "ran"}, %{"state" => "capped"}]}] = turns(ctx, run)
      assert [%{files_read: ["notes/1.md"]}] = uses(ctx, run)
    end
  end

  describe "a fallback on another wire" do
    # The job's model refuses each round, and its fallback, a model of a second provider on `wire`,
    # answers.
    defp fallback!(ctx, wire, job) do
      other = AI.stand_in!()

      %{models: %{"other-model" => model}} =
        AI.provider!(other,
          actor: ctx.admin,
          tenant: ctx.site.id,
          wire: wire,
          models: ["other-model"],
          job: "writing",
          fallback: false
        )

      ModelJob
      |> Ash.Query.filter(job == ^job)
      |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)
      |> Ash.Seed.update!(%{fallback_id: model.id})

      for _round <- 1..2, do: AI.expect_call(ctx.stand_in, :refusal)
      other
    end

    defp assistant(body), do: Enum.find(body["messages"], &(&1["role"] == "assistant"))

    test "keeps the blocks of an Anthropic fallback of an OpenAI job in their order, the thinking signed",
         ctx do
      openai = AI.stand_in!()

      AI.provider!(openai,
        actor: ctx.admin,
        tenant: ctx.site.id,
        wire: :openai_chat,
        job: "hardest"
      )

      ctx = %{ctx | stand_in: openai}
      other = fallback!(ctx, :anthropic, "hardest")

      AI.expect_call(
        other,
        {:tool_calls,
         [{:text, "Looking."}, {:thinking, "Look first."}, {"hub_test-project-read", %{}}]}
      )

      AI.expect_call(other, {:text, "There is none."})
      run = run!(ctx, workflow!(ctx, %{"job" => "hardest"}))

      _first = AI.assert_asked(other)
      %{body: second} = AI.assert_asked(other)

      assert [
               %{"type" => "text", "text" => "Looking."},
               %{"type" => "thinking", "thinking" => "Look first.", "signature" => "stand-in"},
               %{"type" => "tool_use", "id" => id}
             ] = assistant(second)["content"]

      assert [%{"tool_use_id" => ^id}] = tool_results(second)
      assert run.data["steps"]["agent"]["output"]["text"] == "There is none."
      assert ["other-model", "other-model"] == ctx |> turns(run) |> Enum.map(& &1.model)

      # Each turn keeps why its fallback answered, and the step says it as every AI step does.
      assert [%{"from" => from, "why" => "refusal"} = kept, kept] =
               ctx |> turns(run) |> Enum.map(& &1.fell_back)

      assert %{"from" => ^from, "why" => "refusal"} =
               run.data["steps"]["agent"]["output"]["fell_back"]

      lines =
        MishkaAutomation.RunEvent
        |> Ash.Query.filter(run_id == ^run.id and kind == "model_call")
        |> Ash.read!(tenant: ctx.site.id, authorize?: false)

      assert [from, from] == Enum.map(lines, & &1.meta["fell_back"])
    end

    test "keeps the calls of an OpenAI fallback of an Anthropic job, a card between them", ctx do
      other = fallback!(ctx, :openai_chat, "default")

      AI.expect_call(
        other,
        {:tool_call, "hub_test-project-create", %{"input" => %{"name" => "Launch"}}}
      )

      run = run!(ctx, workflow!(ctx))
      assert [card] = cards(ctx, run)
      assert [%{parts: parts, model: "other-model"}] = turns(ctx, run)
      # The Anthropic builder would add an empty text here.
      assert ["step", "tool_call"] == Enum.map(parts, & &1["type"])

      AI.expect_call(other, {:text, "Made it."})
      answer!(ctx, card, "approved")

      _first = AI.assert_asked(other)
      %{body: second} = AI.assert_asked(other)
      assert %{"tool_calls" => [%{"id" => id}]} = assistant(second)
      assert %{"tool_call_id" => ^id} = List.last(second["messages"])
      assert reload(ctx, run).data["steps"]["agent"]["output"]["text"] == "Made it."
      assert [_one] = projects(ctx, "Launch")
    end
  end

  test "a tool the model makes up is told unknown, and the loop goes on", ctx do
    AI.expect_call(ctx.stand_in, {:tool_call, "delete_everything", %{}})
    AI.expect_call(ctx.stand_in, {:text, "I cannot do that."})

    run = run!(ctx, workflow!(ctx))

    _first = AI.assert_asked(ctx.stand_in)
    %{body: second} = AI.assert_asked(ctx.stand_in)
    assert [unknown] = tool_results(second)
    assert inspect(unknown["content"]) =~ "Unknown tool"
    assert run.state == :succeeded
    assert run.data["steps"]["agent"]["outcome"] == "ok"
  end

  describe "what the site never allows, at any level" do
    setup ctx do
      policy!(ctx, @create, :alone)
      :ok
    end

    defp block!(ctx, pattern),
      do: {:ok, _rule} = MishkaAutomation.block_step(pattern, "A person does it.", opts(ctx))

    defp asks_to_create(ctx, name \\ "Launch") do
      AI.expect_call(
        ctx.stand_in,
        {:tool_call, "hub_test-project-create", %{"input" => %{"name" => name}}}
      )
    end

    defp offered(%{body: body}), do: Enum.map(body["tools"] || [], & &1["name"])

    defp log_lines(ctx, run) do
      MishkaAutomation.RunEvent
      |> Ash.Query.filter(run_id == ^run.id)
      |> Ash.read!(tenant: ctx.site.id, authorize?: false)
      |> Enum.map(& &1.message)
    end

    test "is not offered, and a call of it is refused with the rule's sentence at every level, with no card",
         ctx do
      block!(ctx, "hub_test:*:create")

      for level <- 1..4, person <- [ctx.admin, create_user_with_permissions!(["*"], [])] do
        asks_to_create(ctx)
        AI.expect_call(ctx.stand_in, {:text, "Then I leave it."})

        workflow = workflow!(ctx, %{"tools" => [@read, @create]}, level)

        run =
          start_run!(%{workflow_id: workflow.id, input: %{"name" => "Launch"}},
            actor: person,
            tenant: ctx.site.id
          )

        drain()

        # At level 1 a person lets the step itself start, never its tool.
        for card <- cards(ctx, run) do
          assert card.purpose == :level_gate
          MishkaAutomation.answer_wait!(card, %{"answer" => "approved"}, opts(ctx, person))
          drain()
        end

        first = AI.assert_asked(ctx.stand_in)
        assert offered(first) == ["hub_test-project-read"]
        %{body: second} = AI.assert_asked(ctx.stand_in)
        assert [told] = tool_results(second)
        assert told["content"] =~ "never allows a workflow to use #{@create}"
        assert told["content"] =~ "A person does it."

        assert reload(ctx, run).state == :succeeded
        assert cards(ctx, run) == []

        assert [%{calls: [%{"tool" => @create, "state" => "blocked", "result" => result}]}, _last] =
                 turns(ctx, run)

        assert result =~ "hub_test:*:create"

        assert Enum.any?(
                 log_lines(ctx, run),
                 &(&1 =~ "never allows a workflow to use #{@create}")
               )
      end

      assert projects(ctx, "Launch") == []

      assert HubCall
             |> Ash.Query.filter(tool == @create)
             |> Ash.read!(tenant: ctx.site.id, authorize?: false)
             |> Enum.map(&{&1.outcome, &1.reason})
             |> Enum.uniq() == [{:refused, "rule:blocked"}]
    end

    test "added while the card waits, holds after the person approved", ctx do
      policy!(ctx, @create, :ask)
      asks_to_create(ctx)
      run = run!(ctx, workflow!(ctx, %{"tools" => [@create]}))
      first = AI.assert_asked(ctx.stand_in)
      assert offered(first) == ["hub_test-project-create"]
      assert [card] = cards(ctx, run)

      block!(ctx, @create)
      AI.expect_call(ctx.stand_in, {:text, "Then I leave it."})
      answer!(ctx, card, "approved")

      # The tool stays known to the provider, whose conversation holds its call.
      second = AI.assert_asked(ctx.stand_in)
      assert offered(second) == ["hub_test-project-create"]
      assert [told] = tool_results(second.body)
      assert told["content"] =~ "never allows a workflow to use #{@create}"

      assert projects(ctx, "Launch") == []
      assert reload(ctx, run).state == :succeeded
      assert [%{calls: [%{"state" => "blocked"}]}, _last] = turns(ctx, run)
    end

    test "added while the model thinks, holds for the calls it then asks for", ctx do
      asks_to_create(ctx)
      AI.expect_call(ctx.stand_in, {:text, "Then I leave it."})
      :ok = plug_in("automation:ai:tool:before_call", BlocksNow)
      :persistent_term.put(BlocksNow, fn -> block!(ctx, @create) end)
      on_exit(fn -> :persistent_term.erase(BlocksNow) end)

      # The rule comes after the fence let the call go and before it runs.
      run = run!(ctx, workflow!(ctx, %{"tools" => [@create]}))
      assert run.state == :succeeded
      assert projects(ctx, "Launch") == []
      assert [%{calls: [%{"state" => "blocked"}]}, _last] = turns(ctx, run)
    end

    test "stops a read in a sandbox try that runs the agent for real, and the agent as a step",
         ctx do
      block!(ctx, @read)
      AI.expect_call(ctx.stand_in, {:tool_call, "hub_test-project-read", %{}})
      AI.expect_call(ctx.stand_in, {:text, "Then I leave it."})

      workflow = workflow!(ctx, %{"tools" => [@read, @create]}, 4, @pipes, %{"mode" => "run"})
      input = %{workflow_id: workflow.id, input: %{"name" => "Launch"}, sandbox: true}
      run = start_run!(input, opts(ctx))
      drain()

      assert reload(ctx, run).state == :succeeded
      assert [%{calls: [%{"tool" => @read, "state" => "blocked"}]}, _last] = turns(ctx, run)
      for _turn <- 1..2, do: AI.assert_asked(ctx.stand_in)

      block!(ctx, "ai.*")
      run = start_run!(input, opts(ctx))
      drain()
      assert reload(ctx, run).state == :cancelled
      port = ctx.stand_in.port
      refute_received {:ai_stand_in, ^port, _more}
    end

    for {plugins, words} <- [{[], "only reads run"}, {[AsksEach], "nobody is asked"}] do
      test "a call a sandbox try refuses since #{words} has one line in the run's log", ctx do
        for plugin <- unquote(plugins), do: :ok = plug_in(Events.ai_tool_before_call(), plugin)
        asks_to_create(ctx)
        AI.expect_call(ctx.stand_in, {:text, "Then I leave it."})
        workflow = workflow!(ctx, %{"tools" => [@create]}, 4, @pipes, %{"mode" => "run"})
        input = %{workflow_id: workflow.id, input: %{"name" => "Launch"}, sandbox: true}
        run = start_run!(input, opts(ctx))
        drain()

        assert reload(ctx, run).state == :succeeded
        assert projects(ctx, "Launch") == []

        assert [line] =
                 MishkaAutomation.RunEvent
                 |> Ash.Query.filter(run_id == ^run.id and kind == "tool_refused")
                 |> Ash.read!(tenant: ctx.site.id, authorize?: false)

        assert unmarked(line.message) =~ "#{@create} was refused: In a sandbox try "
        assert line.message =~ unquote(words)
        assert %{"tool" => @create, "server" => _named} = line.meta
        refute inspect(line) =~ "Launch"
      end
    end

    @tag :capture_log
    test "added after the engine stopped before the tool, holds when the call is run again",
         ctx do
      asks_to_create(ctx)
      AI.expect_call(ctx.stand_in, {:text, "Then I leave it."})
      :ok = plug_in("automation:ai:tool:before_call", DiesBeforeTool)
      :persistent_term.put(DiesBeforeTool, true)
      on_exit(fn -> :persistent_term.erase(DiesBeforeTool) end)

      run = run!(ctx, workflow!(ctx, %{"tools" => [@create]}))
      assert run.state == :waiting

      block!(ctx, @create)
      run = retry!(ctx, run) && reload(ctx, run)
      assert run.state == :succeeded, inspect(run.error)
      assert projects(ctx, "Launch") == []
      assert [%{calls: [%{"state" => "blocked"}]}, _last] = turns(ctx, run)
    end

    test "holds for the agent of a workflow that another one runs", ctx do
      block!(ctx, @create)
      asks_to_create(ctx)
      AI.expect_call(ctx.stand_in, {:text, "Then I leave it."})
      child = workflow!(ctx, %{"tools" => [@read, @create]})

      parent =
        %{
          project_id: ctx.project.id,
          draft: %{
            "meta" => %{"name" => "Parent"},
            "triggers" => [%{"type" => "manual"}],
            "groups" => [%{"key" => "main", "name" => "Main"}],
            "steps" => [
              %{
                "id" => "sub",
                "group" => "main",
                "name" => "Run the agent",
                "type" => "flow.subflow",
                "settings" => %{"workflow_id" => child.id, "input" => %{"name" => "Launch"}}
              }
            ]
          }
        }
        |> published_workflow!(opts(ctx))
        |> at_level!(4)

      run = run!(ctx, parent)
      assert run.state == :succeeded, inspect(run.error)
      assert projects(ctx, "Launch") == []
      for _turn <- 1..2, do: AI.assert_asked(ctx.stand_in)
    end
  end

  describe "tools its model is not given" do
    defp left_out(ctx, run),
      do:
        ctx
        |> log_lines(run)
        |> Enum.filter(&(&1 =~ "of the step's tools"))

    defp by(ctx, person, workflow) do
      run =
        start_run!(%{workflow_id: workflow.id, input: %{"name" => "Launch"}},
          actor: person,
          tenant: ctx.site.id
        )

      drain()
      ended(ctx, run)
    end

    defp ended(ctx, run), do: ctx |> reload(run) |> Ash.load!([:ended_on], authorize?: false)

    # Runs workflows and holds no right to the projects the tools are about.
    defp person!(ctx, extra \\ []) do
      person =
        create_user_with_permissions!(
          ["admin:dashboard:automation:workflow", "admin:dashboard:automation:run" | extra],
          site_id: ctx.site.id
        )

      MishkaAutomation.add_member!(
        %{project_id: ctx.project.id, user_id: person.id, role: :editor},
        opts(ctx)
      )

      person
    end

    defp not_asked(ctx) do
      port = ctx.stand_in.port
      refute_received {:ai_stand_in, ^port, _call}
    end

    test "with none left, end the step before its model is asked: the run finishes with a warning",
         ctx do
      run = by(ctx, person!(ctx), workflow!(ctx))

      not_asked(ctx)
      assert {run.state, run.ended_on} == {:succeeded, "no_tools"}
      assert %{"outcome" => "no_tools"} = run.data["steps"]["agent"]
      assert turns(ctx, run) == []
      assert usages(ctx, run) == []

      assert [line] = left_out(ctx, run)

      assert line =~
               "None of the step's tools may be used in this run, so its model was not asked."

      assert line =~ "The person this run acts as may not use #{@read}, #{@create}."

      assert RunPage.ended_on(Ash.load!(run, [:step_runs, :current_step_name], authorize?: false)) =~
               "may not use"
    end

    test "with none left, follow the workflow's path for it", ctx do
      pipes = [
        %{"from" => "agent", "to" => "done"},
        %{"from" => "agent", "to" => "done", "on" => "no_tools"}
      ]

      run = by(ctx, person!(ctx), workflow!(ctx, %{}, 4, pipes))
      not_asked(ctx)
      assert {run.state, run.ended_on} == {:succeeded, nil}
      assert Enum.any?(log_lines(ctx, run), &(&1 =~ "done: done"))
    end

    test "are told in the log once a step run, each reason with its tools, and the step goes on",
         ctx do
      block!(ctx, "hub_test:*:update")

      {:ok, _} =
        StandIns.set_tool(ctx.admin, ctx.site.id, Tools.of("hub_test:project:destroy"), false)

      tools = [
        @read,
        @create,
        "hub_test:project:update",
        "hub_test:project:destroy",
        "no_such:tool:read"
      ]

      AI.expect_call(ctx.stand_in, {:tool_call, "hub_test-project-read", %{}})
      AI.expect_call(ctx.stand_in, {:text, "Nothing to do."})
      run = ended(ctx, run!(ctx, workflow!(ctx, %{"tools" => tools})))

      assert {run.state, run.ended_on} == {:succeeded, nil}
      assert length(turns(ctx, run)) == 2
      assert [line] = left_out(ctx, run)
      assert line =~ "Its model works without some of the step's tools."

      assert line =~
               "The rule hub_test:*:update of this site never allows a workflow to use hub_test:project:update. Its reason: A person does it."

      assert line =~ "Turned off in the Library: hub_test:project:destroy."
      assert line =~ "Not on this site now: no_such:tool:read."
      refute line =~ @read
      refute line =~ @create
    end

    test "are told when a person has a part of the rights, and nothing is said with all of them",
         ctx do
      workflow = workflow!(ctx, %{"tools" => [@read, "knowledge.search"]})

      AI.expect_call(ctx.stand_in, {:text, "Nothing to do."})
      run = by(ctx, person!(ctx, ["admin:dashboard:automation:project"]), workflow)
      assert offered(AI.assert_asked(ctx.stand_in)) == ["hub_test-project-read"]
      assert [line] = left_out(ctx, run)
      assert line =~ "The person this run acts as may not use knowledge.search."
      refute line =~ @read

      AI.expect_call(ctx.stand_in, {:text, "Nothing to do."})
      assert left_out(ctx, run!(ctx, workflow)) == []
    end

    test "are told on the first turn alone, also when that turn waits for a person", ctx do
      policy!(ctx, @create, :ask)
      block!(ctx, @read)
      asks_to_create(ctx)
      run = run!(ctx, workflow!(ctx))
      assert [card] = cards(ctx, run)
      assert [_line] = left_out(ctx, run)

      AI.expect_call(ctx.stand_in, {:text, "Made it."})
      answer!(ctx, card, "approved")
      assert reload(ctx, run).state == :succeeded
      assert [_line] = left_out(ctx, run)
    end
  end

  describe "the engine stopped around a tool" do
    setup ctx do
      policy!(ctx, @create, :alone)
      read_and_create(ctx)
      AI.expect_call(ctx.stand_in, {:text, "Made the project Launch."})
      :ok
    end

    defp create_calls(ctx) do
      HubCall
      |> Ash.Query.filter(tool == @create)
      |> Ash.Query.sort(inserted_at: :asc)
      |> Ash.read!(tenant: ctx.site.id, authorize?: false)
      |> Enum.map(&{&1.outcome, &1.reason})
    end

    defp states(ctx, run) do
      [first | _rest] = turns(ctx, run)
      Map.new(first.calls, &{&1["tool"], &1["state"]})
    end

    # The next attempt's backoff is a wait: its end wakes the run now.
    defp retry!(ctx, run) do
      wait =
        ctx
        |> opts()
        |> MishkaAutomation.list_waits!()
        |> Enum.find(&(&1.run_id == run.id and &1.state == :open))

      assert wait.purpose == :retry

      wait
      |> Ash.Changeset.for_update(:expire, %{},
        tenant: ctx.site.id,
        context: %{private: %{ash_oban?: true}},
        authorize?: false
      )
      |> Ash.update!()

      drain()
    end

    test "after it acted and before the turn was saved: the turn goes on with its answer, one project",
         ctx do
      :ok = plug_in(Events.hub_call_sinks(), StopsAfterTool)
      :persistent_term.put(StopsAfterTool, self())
      on_exit(fn -> :persistent_term.erase(StopsAfterTool) end)
      workflow = workflow!(ctx)
      run = start_run!(%{workflow_id: workflow.id, input: %{"name" => "Launch"}}, opts(ctx))

      {:ok, job} =
        Task.Supervisor.start_child(MishkaAutomation.Engine.Steps, fn ->
          MishkaAutomation.Engine.Advance.run(run, ctx.admin)
        end)

      assert_receive {:tool_ran, step}

      # Saved before the tool ran: the turn is there, its call started.
      assert %{@create => "started"} = states(ctx, run)

      watched = for pid <- Enum.uniq([job, step]), do: {Process.monitor(pid), pid}
      for {_ref, pid} <- watched, do: Process.exit(pid, :kill)
      for {ref, pid} <- watched, do: assert_receive({:DOWN, ^ref, :process, ^pid, _reason})
      stop_engine!()

      drain(scheduled: true)
      run = reload(ctx, run)
      assert run.state == :succeeded, inspect(run.error)

      assert [_one] = projects(ctx, "Launch")
      assert [{:ok, nil}, {:ok, "same_key"}] = create_calls(ctx)
      assert %{@read => "ran", @create => "ran"} == states(ctx, run)

      # The model was asked once for each turn, and the second one read what the tool answered.
      _first = AI.assert_asked(ctx.stand_in)
      %{body: second} = AI.assert_asked(ctx.stand_in)
      assert [_read, created] = tool_results(second)
      assert created["content"] =~ "Launch"
      assert length(usages(ctx, run)) == 2
    end

    @tag :capture_log
    test "in the tool: it is not run again, the model is told, and the run says it may have run",
         ctx do
      test = self()
      handler = "dies-in-tool-#{inspect(test)}"
      once = :atomics.new(1, [])

      # The project is written, and nothing of the call after it.
      :ok =
        :telemetry.attach(
          handler,
          [:ash, :mishka_automation, :create, :stop],
          &__MODULE__.die_once/4,
          {test, once}
        )

      on_exit(fn -> :telemetry.detach(handler) end)

      run = run!(ctx, workflow!(ctx))
      assert run.state == :waiting
      assert %{@create => "started"} = states(ctx, run)

      run = retry!(ctx, run) && reload(ctx, run)
      assert run.state == :succeeded, inspect(run.error)
      assert [_one] = projects(ctx, "Launch")
      assert [{:refused, "uncertain"}] = create_calls(ctx)
      assert %{@read => "ran", @create => "uncertain"} == states(ctx, run)

      _first = AI.assert_asked(ctx.stand_in)
      %{body: second} = AI.assert_asked(ctx.stand_in)
      assert [_read, told] = tool_results(second)
      assert told["content"] =~ "may have run"

      sentence = MishkaAutomation.AI.StepType.Agent.Turn.uncertain_text(@create)

      assert MishkaAutomation.RunEvent
             |> Ash.Query.filter(run_id == ^run.id)
             |> Ash.read!(tenant: ctx.site.id, authorize?: false)
             |> Enum.count(&(&1.message == "Agent: " <> sentence)) == 1
    end

    @tag :capture_log
    test "before the tool ran: it runs once, and the model is not asked again for the turn",
         ctx do
      :ok = plug_in("automation:ai:tool:before_call", DiesBeforeTool)
      :persistent_term.put(DiesBeforeTool, true)
      on_exit(fn -> :persistent_term.erase(DiesBeforeTool) end)

      run = run!(ctx, workflow!(ctx))
      assert run.state == :waiting
      assert projects(ctx, "Launch") == []

      run = retry!(ctx, run) && reload(ctx, run)
      assert run.state == :succeeded, inspect(run.error)
      assert [_one] = projects(ctx, "Launch")
      assert [{:ok, nil}] = create_calls(ctx)
      assert %{@read => "ran", @create => "ran"} == states(ctx, run)

      for _turn <- 1..2, do: AI.assert_asked(ctx.stand_in)
      port = ctx.stand_in.port
      refute_received {:ai_stand_in, ^port, _more}
      assert length(usages(ctx, run)) == 2
    end
  end

  describe "the engine stopped while its model was asked" do
    setup ctx do
      AI.expect_call(ctx.stand_in, {:hold, {:text, "Never kept."}})
      AI.expect_call(ctx.stand_in, {:text, "Here they are."})
      Map.put(ctx, :heard, watch_telemetry([Asked.again_event(), Spend.recorded_event()]))
    end

    defp asks!(ctx) do
      run = start_run!(%{workflow_id: workflow!(ctx).id, input: %{"name" => "x"}}, opts(ctx))
      steps = MishkaAutomation.Engine.Steps

      {:ok, _job} =
        Task.Supervisor.start_child(steps, fn ->
          MishkaAutomation.Engine.Advance.run(run, ctx.admin)
        end)

      assert_receive {:ai_stand_in_held, _port, _call}
      assert [%{turn: 1, state: :calling, model: "stand-in-small"}] = turns(ctx, run)
      run
    end

    defp end_all!(supervisor) do
      watched = for pid <- Task.Supervisor.children(supervisor), do: {Process.monitor(pid), pid}
      for {_ref, pid} <- watched, do: Process.exit(pid, :kill)
      for {ref, pid} <- watched, do: assert_receive({:DOWN, ^ref, :process, ^pid, _reason})
    end

    defp goes_on!(%{heard: heard} = ctx, run) do
      stop_engine!()
      drain(scheduled: true)
      assert %{state: :succeeded} = reload(ctx, run)

      again = Asked.again_event()
      assert_receive {^again, ^heard, %{count: 1}, %{turn: 1, run_id: id}} when id == run.id

      # The turn is one, asked twice, and its log says so once.
      assert [%{turn: 1, state: :answered, cut: 1, text: "Here they are."}] = turns(ctx, run)
      line = "Agent: " <> unmarked(Asked.text(1))

      assert MishkaAutomation.RunEvent
             |> Ash.Query.filter(run_id == ^run.id)
             |> Ash.read!(tenant: ctx.site.id, authorize?: false)
             |> Enum.count(&(unmarked(&1.message) == line)) == 1

      # The answered call is paid as ever, and the one cut off has one row that says its cost is not known.
      rows = Enum.sort_by(usages(ctx, run), &(&1.key =~ Cut.suffix()))

      assert [
               %{tokens_in: read},
               %{tokens_in: 0, cost_from: :none, model: "stand-in-small"} = cut
             ] = rows

      assert read > 0
      assert {cut.run_id, cut.turn} == {run.id, 1}
      assert cut.key =~ Cut.suffix()
    end

    test "with its whole server: the next one asks again, and keeps the row nobody was left to keep",
         ctx do
      run = asks!(ctx)
      end_all!(Cut.tasks())
      end_all!(MishkaAutomation.Engine.Steps)
      assert usages(ctx, run) == []
      goes_on!(ctx, run)
    end

    test "by a deploy: the row its call left is the only one", %{heard: heard} = ctx do
      run = asks!(ctx)
      end_all!(MishkaAutomation.Engine.Steps)
      recorded = Spend.recorded_event()
      assert_receive {^recorded, ^heard, %{tokens_in: 0}, %{cost_from: :none}}
      goes_on!(ctx, run)
    end
  end

  @doc false
  def die_once(_event, _took, %{resource_short_name: :project}, {test, once})
      when self() != test do
    if :atomics.add_get(once, 1, 1) == 1, do: Process.exit(self(), :kill)
  end

  def die_once(_event, _took, _meta, _config), do: :ok

  defp stop_engine! do
    for {_id, pid, _type, _modules} <-
          DynamicSupervisor.which_children(MishkaAutomation.Engine.Instances),
        is_pid(pid) do
      ref = Process.monitor(pid)
      :ok = DynamicSupervisor.terminate_child(MishkaAutomation.Engine.Instances, pid)
      assert_receive {:DOWN, ^ref, :process, ^pid, _reason}
    end
  end
end
