# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepTypes.ToolCallTest do
  @moduledoc """
  "Use a CMS tool" (`cms.tool_call`, #156): a step calls a Library tool's Ash action as the run's
  person on the run's site, carrying the run's origin; it obeys the site's choices in the Library:
  a start whose tool is turned off, set to Never or gone waits for it (#348, all of it in
  `MishkaAutomation.Engine.NeedsTest`), "Ask first" opens a card and calls it only once approved.
  """
  # The test's tools are a plugin on a global event; the job queue is every test's.
  use MishkaAutomation.Test.Case, async: false

  require Ash.Query

  import ExUnit.CaptureLog, only: [with_log: 1]
  import MishkaCmsCore.Test.Text, only: [unmarked: 1]

  alias MishkaAutomation.Engine.Needs
  alias MishkaAutomation.Hub.{Catalog, Error}
  alias MishkaAutomation.{Plugins, Project, Run}
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.StepType.ToolCall
  alias MishkaAutomation.Tools
  alias MishkaAutomationWeb.Knowledge.Words
  alias MishkaAutomationWeb.Trust.Rules
  alias MishkaCmsCore.Agent.Operation
  alias MishkaCmsCore.Install.Extensions
  alias MishkaCmsCore.Test.Installer

  @create "automation_test:project:create"
  @read "automation_test:project:read"

  setup :automation_site

  setup do
    Installer.register!(MishkaAutomation.Test.Hooks.Tools, Operation.event())
    :ok
  end

  defp run!(ctx, tool, args, more \\ %{}, level \\ 4, input \\ %{"name" => "From a run"}),
    do: ctx |> live!(tool, args, more) |> at_level!(level) |> go!(ctx, input)

  # What stops a tool also holds a publish, so `change` comes once the workflow is live.
  defp run_after!(ctx, tool, args, change) do
    workflow = ctx |> live!(tool, args) |> at_level!(4)
    change.()
    go!(workflow, ctx, %{"name" => "From a run"})
  end

  defp live!(ctx, tool, args, more \\ %{}) do
    draft = %{
      "meta" => %{"name" => "Use a tool"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "g", "name" => "g"}],
      "steps" => [
        %{
          "id" => "use",
          "group" => "g",
          "type" => "cms.tool_call",
          "name" => "Use",
          "retry" => %{"max_attempts" => 1},
          "settings" => Map.merge(%{"tool" => tool, "args" => args}, more)
        }
      ]
    }

    published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))
  end

  defp go!(workflow, ctx, input) do
    run = start_run!(%{workflow_id: workflow.id, input: input}, opts(ctx))
    drain()
    Ash.get!(Run, run.id, opts(ctx))
  end

  defp policy!(ctx, name, policy),
    do:
      {:ok, _} =
        StandIns.set_tool_policy(ctx.admin, ctx.site.id, Tools.of(name, ctx.site.id), policy)

  defp projects(ctx, name) do
    Project
    |> Ash.Query.filter(name == ^name)
    |> Ash.read!(opts(ctx))
  end

  test "is a core step type that says which resource it may write" do
    assert {:ok, ToolCall} = Plugins.fetch(:step_types, "cms.tool_call")
    assert %{kind: :tool, effect: :undoable, repeat: :unsafe} = Plugins.values(ToolCall)
    assert ToolCall.writes_for(%{tool: @create}) == ["automation_test:project"]
    assert ToolCall.writes_for(%{tool: @read}) == []
  end

  test "at level 1 its card says what its tool does: a read reads, a change changes", ctx do
    for {tool, args, effect} <- [{@read, %{}, "read"}, {@create, %{"name" => "Asked"}, "change"}] do
      run = run!(ctx, tool, args, %{}, 1)
      assert run.state == :waiting

      [card] =
        ctx |> opts() |> MishkaAutomation.list_waits!() |> Enum.filter(&(&1.run_id == run.id))

      assert card.decision["level_gate"]
      assert [%{"text" => "Use", "effect" => ^effect}] = card.decision["next"]
    end
  end

  test "an allowed tool runs as the run's person and says what it made", ctx do
    policy!(ctx, @create, :alone)
    run = run!(ctx, @create, %{"name" => "{{input.name}}"})

    assert run.state == :succeeded
    output = run.data["steps"]["use"]["output"]
    assert [%{id: id}] = projects(ctx, "From a run")
    assert output["id"] == id
    assert [%{"text" => "The tool " <> _rest, "detail" => detail}] = output["made"]
    assert detail =~ id
  end

  describe "a refusal of the tool's action" do
    @describetag :capture_log
    @internals ~r/Bread Crumbs|\*\* \(|Elixir\.|Ash\.|\.ex\b|lib\/|Value:/

    # The reason the step keeps, which the run keeps under the step's name, and what the log got.
    defp refused!(ctx, tool, args, input \\ %{"name" => "From a run"}) do
      policy!(ctx, tool, :alone)
      {run, log} = with_log(fn -> run!(ctx, tool, args, %{}, 4, input) end)
      assert run.state == :failed

      [%{error: error}] =
        MishkaAutomation.StepRun
        |> Ash.Query.filter(run_id == ^run.id and step_id == "use")
        |> Ash.read!(opts(ctx))

      assert run.error =~ error
      refute run.error =~ @internals
      {unmarked(error), log}
    end

    test "names the field a value is missing for, and the log the tool", ctx do
      {error, log} = refused!(ctx, @create, %{"name" => "{{input.gone}}"})

      assert error == "Name is required."
      assert log =~ @create
      assert log =~ "Ash.Error.Changes.Required name"
      refute log =~ "Bread Crumbs"
    end

    test "says a value that does not fit without writing it to the log", ctx do
      long = %{"name" => String.duplicate("kept-private ", 40)}
      {error, log} = refused!(ctx, @create, %{"name" => "{{input.name}}"}, long)

      assert error =~ ~r/^Name length must be less than or equal to \d+\.$/
      refute log =~ "kept-private"
    end

    test "says a record that is not there as one", ctx do
      id = Ash.UUID.generate()
      {error, _log} = refused!(ctx, "automation_test:project:destroy", %{"id" => id})

      assert error == unmarked(Error.not_there())
    end
  end

  test "a read hands on its records", ctx do
    policy!(ctx, @read, :alone)
    run = run!(ctx, @read, %{})

    assert run.state == :succeeded
    assert [%{"id" => _id} | _rest] = run.data["steps"]["use"]["output"]["records"]
  end

  describe "a read is bounded" do
    setup ctx do
      policy!(ctx, @read, :alone)
      for n <- 1..3, do: MishkaAutomation.create_project!(%{name: "Many #{n}"}, opts(ctx))
      all = ctx |> opts() |> then(&Ash.count!(Project, &1))
      %{all: all}
    end

    test "it hands on at most its limit, and counts the rest", ctx do
      output = run!(ctx, @read, %{}, %{"limit" => 2}).data["steps"]["use"]["output"]

      assert length(output["records"]) == 2
      assert output["count"] == ctx.all
      assert output["more"] == ctx.all - 2
    end

    test "under its limit it counts what it read, with none more", ctx do
      output = run!(ctx, @read, %{}).data["steps"]["use"]["output"]

      assert length(output["records"]) == ctx.all
      assert %{"count" => count, "more" => 0} = output
      assert count == ctx.all
    end

    test "since reads only the records made after that time", ctx do
      later = DateTime.add(DateTime.utc_now(), 1, :hour) |> DateTime.to_iso8601()
      output = run!(ctx, @read, %{}, %{"since" => later}).data["steps"]["use"]["output"]

      assert %{"records" => [], "count" => 0, "more" => 0} =
               Map.take(output, ["records", "count", "more"])

      earlier = DateTime.add(DateTime.utc_now(), -1, :hour) |> DateTime.to_iso8601()
      output = run!(ctx, @read, %{}, %{"since" => earlier}).data["steps"]["use"]["output"]
      assert output["count"] == ctx.all
    end

    test "order and age go by the time it names, over the tool's own order", ctx do
      names = fn bounds ->
        output = run!(ctx, @read, %{}, bounds).data["steps"]["use"]["output"]
        Enum.map(output["records"], & &1["name"])
      end

      old = DateTime.add(DateTime.utc_now(), -40, :day)

      Project
      |> Ash.Query.filter(name == "Many 2")
      |> Ash.read_one!(opts(ctx))
      |> Ash.Seed.update!(%{updated_at: old})

      assert names.(%{"by" => "updated_at", "order" => "oldest", "limit" => 1}) == ["Many 2"]
      refute names.(%{"by" => "updated_at", "order" => "newest", "limit" => 1}) == ["Many 2"]
      assert names.(%{"by" => "updated_at", "older_than_days" => 30}) == ["Many 2"]
      assert names.(%{"older_than_days" => 30}) == []
    end

    test "a record left out is read again once it changed after that moment", ctx do
      opts = opts(ctx)
      [one | rest] = Ash.read!(Project, opts)
      tool = Tools.of(@read)

      ids = fn at ->
        {:ok, {:read, records, count}} =
          Tools.Run.call(tool, %{}, opts, %{without: [%{id: one.id, at: at}]})

        assert count == length(records)
        records |> Enum.map(& &1.id) |> Enum.sort()
      end

      assert ids.(DateTime.add(one.updated_at, 1, :hour)) ==
               rest |> Enum.map(& &1.id) |> Enum.sort()

      assert one.id in ids.(DateTime.add(one.updated_at, -1, :hour))
    end

    @tag :capture_log
    test "a time its records do not keep, or may not be read, fails the step", ctx do
      for by <- ["gone_at", "name"] do
        run = run!(ctx, @read, %{}, %{"by" => by, "order" => "oldest"})
        assert run.state == :failed
        assert unmarked(run.error) =~ "This tool's records keep no time #{by}"
      end
    end

    @tag :capture_log
    test "a since that is no time fails the step with a sentence", ctx do
      run = run!(ctx, @read, %{}, %{"since" => "yesterday-ish"})

      assert run.state == :failed
      assert run.error =~ "Since is not a time"
    end
  end

  # Nothing of it ran: the start waits for what `said` names.
  defp waits!(ctx, run, said) do
    assert %{state: :held, held_for: :needs, needs: [_one]} = run
    assert run.needs |> Needs.missing(ctx.site.id) |> Needs.note() |> unmarked() =~ said
    assert step_runs(run, opts(ctx)) == []
  end

  test "a start waits while its tool is turned off, and changes nothing", ctx do
    policy!(ctx, @create, :alone)

    run =
      run_after!(ctx, @create, %{"name" => "Off"}, fn ->
        {:ok, _} = StandIns.set_tool(ctx.admin, ctx.site.id, Tools.of(@create), false)
      end)

    waits!(ctx, run, ~s("Create a project" is off))
    assert projects(ctx, "Off") == []
  end

  test "a start waits while its tool is set to Never", ctx do
    run =
      run_after!(ctx, @create, %{"name" => "Never"}, fn -> policy!(ctx, @create, :never) end)

    waits!(ctx, run, ~s("Create a project" never runs from a workflow here))
    assert projects(ctx, "Never") == []
  end

  test "a start waits for a tool the site never allows", ctx do
    run =
      run_after!(ctx, @create, %{"name" => "x"}, fn ->
        {:ok, _rule} =
          MishkaAutomation.block_step("automation_test:*", "A person does it.", opts(ctx))
      end)

    waits!(ctx, run, "Create a project")
  end

  @tag :capture_log
  test "a tool never allowed since stops a run under way, naming the step, the tool and the reason",
       ctx do
    policy!(ctx, @create, :ask)
    asked = run!(ctx, @create, %{"name" => "x"})
    [card] = Ash.read!(MishkaAutomation.Wait, opts(ctx))

    {:ok, _rule} =
      MishkaAutomation.block_step("automation_test:*", "A person does it.", opts(ctx))

    MishkaAutomation.answer_wait!(card, %{"answer" => "approved"}, opts(ctx))
    drain()
    run = Ash.get!(Run, asked.id, opts(ctx))
    assert run.state == :cancelled

    assert %{error: error} = run |> step_runs(opts(ctx)) |> List.last()

    assert error ==
             ~s("Use" uses the tool "#{MishkaAutomation.Tools.name_of(@create)}", which is blocked on this site: A person does it)

    assert projects(ctx, "x") == []
  end

  test "a start waits while a hub rule caps its tool; one for agents outside does not", ctx do
    policy!(ctx, @create, :alone)

    run =
      run_after!(ctx, @create, %{"name" => "Capped"}, fn ->
        Installer.register!(MishkaAutomation.Test.Hooks.HubWorkflowRules, "hub:rules")
      end)

    waits!(ctx, run, "never runs from a workflow")
    assert projects(ctx, "Capped") == []
  end

  test "a start waits while a hub rule keeps its tool for a person", ctx do
    policy!(ctx, @read, :alone)

    run =
      run_after!(ctx, @read, %{}, fn ->
        Installer.register!(MishkaAutomation.Test.Hooks.HubWorkflowRules, "hub:rules")
      end)

    waits!(ctx, run, ~s(only a person may do "))
  end

  test "a tool turned off right before the call makes the step wait for it, with no card", ctx do
    policy!(ctx, @create, :alone)
    {:ok, _} = StandIns.set_tool(ctx.admin, ctx.site.id, Tools.of(@create), false)
    {:ok, settings} = ToolCall.Settings.builder(%{tool: @create, args: %{"name" => "Late"}})
    context = %{site_id: ctx.site.id, actor: ctx.admin, data: %{}}
    step = %{settings: settings, input: %{}}

    assert ToolCall.run(step, context) == {:ok, %{wait: %{needs: ["tool:" <> @create]}}}
    assert {:error, %{message: said}} = ToolCall.run(step, Map.put(context, :sandbox, true))
    assert said =~ "This tool is off."
    assert projects(ctx, "Late") == []
  end

  test "a tool no extension declares holds the step, and a publish before that", ctx do
    gone = "automation_test:project:nothing"
    {:ok, settings} = ToolCall.Settings.builder(%{tool: gone})
    context = %{site_id: ctx.site.id, actor: ctx.admin, data: %{}}
    step = %{settings: settings, input: %{}}
    assert ToolCall.run(step, context) == {:ok, %{wait: %{needs: ["tool:" <> gone]}}}

    error = assert_raise Ash.Error.Invalid, fn -> live!(ctx, gone, %{}) end
    assert Exception.message(error) =~ "No installed extension has its tool"
  end

  describe "a tool only the MCP hub declares" do
    setup ctx, do: Extensions.mark_installed!(ctx.site.id, :mishka_automation, "0.0.1")

    test "is taken by the step, as every tool the Library offers", ctx do
      names = ctx.site.id |> Catalog.site_library() |> Enum.map(& &1.name)
      assert "knowledge.save" in names

      refused =
        Enum.reject(names, &match?({:ok, %{tool: ^&1}}, ToolCall.Settings.builder(%{tool: &1})))

      assert refused == []
      assert {:error, _errors} = ToolCall.Settings.builder(%{tool: "knowledge"})
      assert {:error, _errors} = ToolCall.Settings.builder(%{tool: "knowledge..save"})
    end

    test "runs through the hub's door as the run's person, counted once", ctx do
      policy!(ctx, "knowledge.save", :alone)
      args = %{"title" => "{{input.name}}", "text" => "Orders ship on Monday."}
      run = run!(ctx, "knowledge.save", args)
      assert run.state == :succeeded, inspect(run.error)

      output = run.data["steps"]["use"]["output"]
      assert %{"id" => id, "title" => "From a run"} = output["result"]
      assert [%{"text" => "The tool " <> _rest}] = output["made"]

      note =
        Ash.get!(MishkaAutomation.KnowledgeNote, id, tenant: ctx.site.id, authorize?: false)

      assert {note.owner_id, note.scope, note.workflow_id} == {nil, :workflow, run.workflow_id}

      assert [%{tool: "knowledge.save", outcome: :ok, tool_step: true, run_id: run_id}] =
               Ash.read!(MishkaAutomation.HubCall, authorize?: false, tenant: ctx.site.id)

      assert run_id == run.id

      assert {:ok, %{calls: 1}} =
               MishkaAutomation.Tools.Use.numbers("knowledge.save", ctx.site.id)
    end

    test "fills what is nested in what it hands the tool, and never the text of a visitor", ctx do
      policy!(ctx, "knowledge.save", :alone)

      args = %{
        "input" => %{
          "title" => "Check note {{input.name}}",
          "text" => "{{input.said}}",
          "tags" => ["{{input.name}}", "orders"]
        }
      }

      said = "They wrote {{input.name}} to us."

      run =
        run!(ctx, "knowledge.save", args, %{}, 4, %{"name" => "From a run", "said" => said})

      assert run.state == :succeeded, inspect(run.error)
      id = run.data["steps"]["use"]["output"]["result"]["id"]

      note =
        Ash.get!(MishkaAutomation.KnowledgeNote, id,
          tenant: ctx.site.id,
          authorize?: false,
          load: [:versions]
        )

      assert {note.title, note.tags, hd(note.versions).text} ==
               {"Check note From a run", ["From a run", "orders"], said}

      assert {note.added_through, note.added_in_run_id} == {:workflow, run.id}
      assert Words.source(note) == "Kept by a workflow's step"
    end

    test "keeps what the tool fixes: a try of a draft never starts a real run", ctx do
      policy!(ctx, "workflows.dry_run", :alone)
      target = run!(ctx, @read, %{}).workflow_id
      run = run!(ctx, "workflows.dry_run", %{"workflow_id" => target})
      assert run.state == :succeeded, inspect(run.error)

      assert [true, false] =
               Run
               |> Ash.Query.filter(workflow_id == ^target)
               |> Ash.Query.sort(inserted_at: :desc)
               |> Ash.read!(opts(ctx))
               |> Enum.map(& &1.sandbox)
    end

    test "fails the step with the door's sentence when the action refuses", ctx do
      policy!(ctx, "knowledge.save", :alone)
      run = run!(ctx, "knowledge.save", %{"title" => "{{input.gone}}", "text" => "No title."})
      assert run.state == :failed
      assert run.error =~ "Title is required."
    end
  end

  test "Ask first opens a card and calls the tool once it is approved", ctx do
    policy!(ctx, @create, :ask)
    run = run!(ctx, @create, %{"name" => "Asked"})

    assert run.state == :waiting
    assert projects(ctx, "Asked") == []

    assert [card] =
             opts(ctx)
             |> MishkaAutomation.list_waits!()
             |> Enum.filter(&(&1.run_id == run.id and &1.kind == :decision))

    assert card.decision["answered_by"] == ["user:" <> ctx.admin.id]
    MishkaAutomation.answer_wait!(card, %{"answer" => "approved"}, opts(ctx))
    drain()

    assert Ash.get!(Run, run.id, opts(ctx)).state == :succeeded
    assert [_made] = projects(ctx, "Asked")
  end

  test "a rule added while its card waits refuses the approved call, and the rule counts it",
       ctx do
    policy!(ctx, @create, :ask)
    run = run!(ctx, @create, %{"name" => "Too late"})
    {:ok, rule} = MishkaAutomation.block_step(@create, "A person does it.", opts(ctx))

    [card] = Enum.filter(MishkaAutomation.list_waits!(opts(ctx)), &(&1.run_id == run.id))
    MishkaAutomation.answer_wait!(card, %{"answer" => "approved"}, opts(ctx))
    drain()

    assert Ash.get!(Run, run.id, opts(ctx)).state == :cancelled
    assert projects(ctx, "Too late") == []
    assert [{title, _run}] = Rules.last_hits(rule)
    assert unmarked(title) =~ ~s("Use")
  end

  test "Ask first, refused, ends the step rejected and calls nothing", ctx do
    policy!(ctx, @create, :ask)
    run = run!(ctx, @create, %{"name" => "Refused"})
    [card] = Enum.filter(MishkaAutomation.list_waits!(opts(ctx)), &(&1.run_id == run.id))

    MishkaAutomation.answer_wait!(
      card,
      %{"answer" => "rejected", "note" => "Not now."},
      opts(ctx)
    )

    drain()

    run = Ash.get!(Run, run.id, opts(ctx))
    assert run.data["steps"]["use"]["outcome"] == "rejected"
    assert projects(ctx, "Refused") == []
  end

  describe "a tool of an outside server" do
    setup ctx do
      :ok =
        MishkaCmsCore.Install.Extensions.mark_installed!(ctx.site.id, :mishka_automation, "0.0.1")

      outside =
        MishkaAutomation.Test.OutsideServer.start!(
          tools: [MishkaAutomation.Test.OutsideServer.tool("Close Issue")],
          answer: fn "Close Issue", %{"number" => n}, _headers -> {:ok, "closed #{n}"} end
        )

      server = issues!(outside, opts(ctx))
      drain()
      %{outside: outside, server: server}
    end

    defp issues!(outside, opts) do
      MishkaAutomation.HubServer
      |> Ash.Changeset.for_create(
        :add,
        %{name: "Issues", url: outside.url, auth: "none", prefix: "issues"},
        opts
      )
      |> Ash.create!()
    end

    defp the_card(ctx, run),
      do: ctx |> opts() |> MishkaAutomation.list_waits!() |> Enum.find(&(&1.run_id == run.id))

    test "is in the site's Library as its own source", ctx do
      assert %Tools{source: "Outside: Issues", default: :ask, missing?: false} =
               Tools.of("outside:issues:close_issue", ctx.site.id)

      assert Enum.any?(Tools.all(ctx.site.id), &(&1.name == "outside:issues:close_issue"))
      refute Enum.any?(Tools.all(), &(&1.name == "outside:issues:close_issue"))
      assert Tools.of("outside:issues:close_issue", nil).missing?
    end

    test "asks first, then runs through the hub's door once approved", ctx do
      run = run!(ctx, "outside:issues:close_issue", %{"number" => "{{input.name}}"})
      assert run.state == :waiting
      refute_received {:outside_server, _port, %{method: "tools/call"}}

      [card] = Ash.read!(MishkaAutomation.Wait, opts(ctx))

      {:ok, _answered} =
        MishkaAutomation.Scope.update(
          card,
          :answer,
          %{answer: %{"answer" => "approved"}},
          ctx.admin
        )

      drain()
      run = Ash.get!(Run, run.id, opts(ctx))
      assert run.state == :succeeded

      assert %{"answer" => %{"text" => "closed From a run"}} =
               run.data["steps"]["use"]["output"]["result"]

      assert_received {:outside_server, _port, %{method: "tools/call"}}

      assert [%MishkaAutomation.HubCall{tool: "outside:issues:close_issue", outcome: :ok}] =
               Ash.read!(MishkaAutomation.HubCall, authorize?: false, tenant: ctx.site.id)
    end

    test "an operation of an API is called with a value of the run", ctx do
      Req.Test.set_req_test_to_shared(ctx)
      api = MishkaAutomation.Test.OutsideApi.start!()

      MishkaAutomation.HubServer
      |> Ash.Changeset.for_create(:add, MishkaAutomation.Test.OutsideApi.attrs(api), opts(ctx))
      |> Ash.create!()

      drain()
      tool = "outside:shop:createorder"
      policy!(ctx, tool, :alone)
      run = run!(ctx, tool, %{"sku" => "{{input.name}}"})

      assert run.state == :succeeded

      assert %{"answer" => %{"data" => %{"ok" => true}}} =
               run.data["steps"]["use"]["output"]["result"]

      assert_received {:outside_api, %{method: "POST", path: "/v2/orders", body: body}}
      assert JSON.decode!(body) == %{"sku" => "From a run"}
    end

    test "its card ends when the server is removed, whoever asks, and its run stops with why",
         ctx do
      tool = "outside:issues:close_issue"
      other = automation_site(%{})
      :ok = Extensions.mark_installed!(other.site.id, :mishka_automation, "0.0.1")
      issues!(ctx.outside, opts(other))
      drain()

      # The tool's policy asks at level 4, the level at level 1; a tool of the CMS asks too.
      own = run!(ctx, tool, %{"number" => 1})
      level = run!(ctx, tool, %{"number" => 2}, %{}, 1)
      ours = run!(ctx, @create, %{"name" => "Asked"}, %{}, 1)
      theirs = run!(other, tool, %{"number" => 3})
      answered = run!(ctx, tool, %{"number" => 4})
      cards = for run <- [own, level], do: the_card(ctx, run)
      assert Enum.map(cards, & &1.purpose) == [:step, :level_gate]

      no = %{answer: %{"answer" => "rejected", "note" => "So."}}

      {:ok, said_no} =
        MishkaAutomation.Scope.update(the_card(ctx, answered), :answer, no, ctx.admin)

      ctx.server
      |> Ash.Changeset.for_update(:remove, %{why: "Not used"}, opts(ctx))
      |> Ash.update!()

      yes = %{answer: %{"answer" => "approved"}}

      for card <- cards do
        ended = Ash.reload!(card, opts(ctx))
        assert %{state: :cancelled, decision: %{"gone" => %{"server" => "Issues"}}} = ended
        assert {:error, _ended} = MishkaAutomation.Scope.update(card, :answer, yes, ctx.admin)
      end

      drain()

      for run <- [own, level] do
        run = Ash.get!(Run, run.id, opts(ctx))
        assert run.state == :failed
        assert unmarked(run.error) =~ ~s(server "Issues")
        assert unmarked(run.error) =~ "was removed"
      end

      assert Ash.reload!(said_no, opts(ctx)).state == :answered
      assert the_card(ctx, ours).state == :open
      assert the_card(other, theirs).state == :open
      assert Ash.get!(Run, theirs.id, opts(other)).state == :waiting
      refute_received {:outside_server, _port, %{method: "tools/call"}}
    end

    test "set to run alone, it runs at once", ctx do
      policy!(ctx, "outside:issues:close_issue", :alone)
      run = run!(ctx, "outside:issues:close_issue", %{"number" => 3})
      assert run.state == :succeeded
      assert %{"answer" => %{"text" => "closed 3"}} = run.data["steps"]["use"]["output"]["result"]
    end
  end
end
