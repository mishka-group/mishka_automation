# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Workflow.RunsOnTest do
  @moduledoc """
  "Runs on" of a group (#33, `MishkaAutomation.Workflow.RunsOn`): a step's own choice wins over its group's, the
  nearest group over the one around it, what was filled in from a group is taken out of the draft again, and a
  run gives its task to the group's machine, also where the group is changed while the task waits.
  """
  # Step types are plugged in on a global event, and the hub counts its calls on a table of the node.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Ready, only: [site!: 0]
  import MishkaAutomation.Test.StandInAgent
  import Req.Test, only: [set_req_test_to_shared: 1]

  require Ash.Query

  alias MishkaAutomation.Builder.Agent
  alias MishkaAutomation.Coding.Machines.Named
  alias MishkaAutomation.{CodingTask, Workflow}
  alias MishkaAutomation.Resources.Changes.SaveTemplate
  alias MishkaAutomation.Workflow.{Draft, RunsOn}
  alias MishkaAutomationWeb.Builder.WorkflowKind
  alias MishkaCmsBuilder.AgentAccess

  setup :set_req_test_to_shared
  setup do: site!()
  setup ctx, do: agent!(ctx, name: "Desk", at_once: 5, owner_id: ctx.admin.id)

  @machine "019c5e1c-0000-7000-8000-000000000000"
  @other "019c5e1c-0000-7000-8000-000000000001"

  defp step(id, settings \\ %{}, more \\ %{}),
    do:
      Map.merge(
        %{
          "id" => id,
          "type" => "ai.generate",
          "name" => id,
          "group" => "main",
          "settings" => Map.put(settings, "prompt", "Greet Ana.")
        },
        more
      )

  defp draft(runs_on, steps, groups \\ []),
    do: %{
      "meta" => %{"name" => "Greet"},
      "metadata" => %{"sandbox_first" => false},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [group("main", runs_on) | groups],
      "steps" => steps
    }

  defp group(key, runs_on, parent \\ nil) do
    %{"key" => key, "name" => String.capitalize(key), "runs_on" => runs_on, "parent" => parent}
    |> Map.reject(fn {_key, value} -> is_nil(value) end)
  end

  defp who(draft) do
    for step <- RunsOn.steps(draft), into: %{}, do: {step["id"], Named.of(step)}
  end

  defp built!(draft) do
    {:ok, definition} = Draft.definition(draft)
    definition
  end

  describe "who does a step" do
    test "is its own choice, then its group's, then a model of the site" do
      steps = [
        step("unsaid"),
        step("model", %{"work" => "api"}),
        step("other", %{"work" => "mine", "machine" => @other}),
        step("any", %{"work" => "mine"}),
        step("server", %{"work" => "server"})
      ]

      assert who(draft(@machine, steps)) == %{
               "unsaid" => @machine,
               "model" => nil,
               "other" => @other,
               "any" => nil,
               "server" => :server
             }

      assert %{"unsaid" => :server, "model" => nil} = who(draft("server", steps))
      assert %{"unsaid" => nil} = who(draft(nil, steps))
    end

    test "in a group inside another, is the nearest group that says something" do
      inner = [
        group("quiet", nil, "main"),
        group("own", "server", "main"),
        group("deep", nil, "quiet")
      ]

      steps = for key <- ~w(quiet own deep), do: step(key, %{}, %{"group" => key})
      draft = draft(@machine, steps, inner)

      assert who(draft) == %{"quiet" => @machine, "own" => :server, "deep" => @machine}
      assert RunsOn.of(draft, "deep") == {@machine, "Main"}
    end

    test "in a group put back on the server inside another, is a model of the site again" do
      inner = [group("back", "api", "main"), group("deep", nil, "back")]

      session = %{
        "type" => "agent.session",
        "group" => "deep",
        "settings" => %{"task" => "Fix it"}
      }

      ask = for key <- ~w(back deep), do: step(key, %{}, %{"group" => key})

      for around <- ["server", @machine] do
        draft = draft(around, [step("work", %{}, session) | ask], inner)
        assert who(draft) == %{"back" => nil, "deep" => nil, "work" => nil}
        assert RunsOn.of(draft, "deep") == {"api", "Back"}
        assert Named.ids(draft) == [around] -- ["server"]
        assert %{"groups" => [_main, back, _deep]} = draft |> built!() |> Draft.of()
        assert back["runs_on"] == "api"
      end
    end

    test "a Coding agent step takes the machine of its group, unless it names an agent or a machine" do
      session = %{"type" => "agent.session"}

      steps = [
        step("unsaid", %{}, session),
        step("agent", %{"agent" => "claude_code"}, session),
        step("other", %{"machine" => @other}, session)
      ]

      assert who(draft(@machine, steps)) == %{
               "unsaid" => @machine,
               "agent" => nil,
               "other" => @other
             }

      # The server runner takes AI steps only.
      assert %{"unsaid" => nil} = who(draft("server", steps))
    end

    test "groups that hold each other, or one that is gone, say nothing" do
      loop = [group("a", nil, "b"), group("b", nil, "a")]
      steps = [step("round", %{}, %{"group" => "a"}), step("gone", %{}, %{"group" => "none"})]
      assert who(draft(@machine, steps, loop)) == %{"round" => nil, "gone" => nil}
    end
  end

  describe "a definition" do
    test "keeps what each step was built with, and gives the draft back as it was" do
      draft =
        draft(@machine, [
          step("unsaid"),
          step("model", %{"work" => "api"}),
          step("tidy", %{}, %{"type" => "ai.agent"})
        ])

      definition = built!(draft)
      by_id = Map.new(definition.steps, &{&1.id, &1.settings})
      assert %{work: "mine", machine: @machine} = by_id["unsaid"]
      assert %{work: "api", machine: nil} = by_id["model"]
      refute Map.has_key?(by_id["tidy"], :work)

      assert %{"steps" => [unsaid, model, _tidy], "groups" => [main], "metadata" => metadata} =
               Draft.of(definition)

      refute unsaid["settings"]["work"] || unsaid["settings"]["machine"]
      assert model["settings"]["work"] == "api"
      assert main["runs_on"] == @machine
      refute Map.has_key?(metadata, RunsOn.mark())
    end

    test "is refused with a group that names something else" do
      assert {:error, errors} = Draft.definition(draft("my laptop", [step("ask")]))
      assert inspect(errors) =~ "runs_on"
    end

    test "a template keeps the server agent of a group, and drops its machine" do
      kept = fn runs_on ->
        SaveTemplate.clean(draft(runs_on, [step("ask")]))["groups"] |> hd() |> Map.get("runs_on")
      end

      assert kept.("server") == "server"
      assert kept.("api") == "api"
      assert kept.(@machine) == nil
    end
  end

  describe "a run" do
    test "gives its task to the machine of the group, and a new choice moves no task that is made",
         ctx do
      rack = agent!(ctx, name: "Rack", at_once: 5, owner_id: ctx.admin.id)
      workflow = publish!(ctx, draft(ctx.machine.id, [step("ask")]))
      first = run!(ctx, workflow)
      assert task(ctx, first).only_machine_id == ctx.machine.id

      workflow =
        saved!(
          ctx,
          workflow,
          put_in(workflow.draft, ["groups", Access.at(0), "runs_on"], rack.machine.id)
        )

      {:ok, workflow} = MishkaAutomation.publish_workflow(workflow, %{}, opts(ctx))
      second = run!(ctx, workflow)

      assert task(ctx, first).only_machine_id == ctx.machine.id
      assert task(ctx, second).only_machine_id == rack.machine.id
      assert %{title: "Greet Ana."} = take!(ctx.agent)
      assert %{title: "Greet Ana."} = take!(rack.agent)
    end

    test "a machine that is not open to the project is refused by a save and by the hub", ctx do
      elsewhere = create_project!(%{name: "Elsewhere"}, opts(ctx))
      theirs = agent!(ctx, name: "Theirs", project_ids: [elsewhere.id]).machine
      workflow = publish!(ctx, draft(nil, [step("ask")]))
      draft = put_in(workflow.draft, ["groups", Access.at(0), "runs_on"], theirs.id)

      assert {:error, error} =
               workflow
               |> Ash.Changeset.for_update(:save_draft, %{draft: draft}, opts(ctx))
               |> Ash.update()

      assert Exception.message(error) =~ "Theirs: This project may not send work to this machine"

      {:ok, _on} = AgentAccess.turn_on({:kind, WorkflowKind.key()}, workflow, ctx.admin)
      set = &apply!(ctx, workflow, &1)

      assert {:error, error} = set.(%{"runs_on" => "machine", "machine" => theirs.id})
      assert Exception.message(error) =~ "may not send work to this machine"
      assert {:error, error} = set.(%{"runs_on" => "machine"})
      assert Exception.message(error) =~ "Pick a machine"
      assert {:error, error} = set.(%{"runs_on" => "laptop"})
      assert Exception.message(error) =~ "This is server, or machine"

      assert {:ok, _done} = set.(%{"runs_on" => "machine", "machine" => ctx.machine.id})
      assert {:ok, _done} = set.(%{"note" => "Greets"})
      assert [%{"runs_on" => named, "note" => "Greets"}] = read(workflow).draft["groups"]
      assert named == ctx.machine.id
    end

    test "a group whose machine takes no work of the project any more is said before the publish",
         ctx do
      stop = step("ask", %{"if_off" => "stop"})
      workflow = publish!(ctx, draft(ctx.machine.id, [stop]))
      assert Named.steps(workflow.draft, ctx.site.id, ctx.project.id) == []

      other = create_project!(%{name: "Other"}, opts(ctx))

      ctx.machine
      |> Ash.Changeset.for_update(:edit, %{project_ids: [other.id]}, opts(ctx))
      |> Ash.update!()

      assert [%{id: "ask", holds?: true, message: message}] =
               Named.steps(workflow.draft, ctx.site.id, ctx.project.id)

      assert message =~ "This project may not send work to this machine"
    end
  end

  defp publish!(ctx, draft),
    do: published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))

  defp saved!(ctx, workflow, draft) do
    workflow
    |> Ash.Changeset.for_update(:save_draft, %{draft: draft}, opts(ctx))
    |> Ash.update!()
  end

  defp run!(ctx, workflow) do
    run = start_run!(%{workflow_id: workflow.id}, opts(ctx))
    drain()
    run
  end

  defp task(ctx, run) do
    CodingTask
    |> Ash.Query.filter(run_id == ^run.id)
    |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)
  end

  defp read(workflow), do: Ash.get!(Workflow, workflow.id, action: :read_any, authorize?: false)

  defp apply!(ctx, workflow, setup) do
    ops = [%{"op" => "set_up_group", "group" => "main", "setup" => setup}]

    Agent
    |> Ash.ActionInput.for_action(:apply, %{id: workflow.id, label: "Runs on", ops: ops},
      actor: ctx.admin,
      tenant: ctx.site.id,
      context: %{shared: %{hub: %{client_name: "Claude Code"}}}
    )
    |> Ash.run_action()
  end
end
