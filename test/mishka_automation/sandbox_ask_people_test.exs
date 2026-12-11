# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.SandboxAskPeopleTest do
  @moduledoc """
  "Answer people's steps" of a sandbox try (#134): by the first outcome (the default), the sandbox
  answers a person's step itself; with "Ask me" the step opens a card only the person who started
  the try sees and answers, and the try waits for it as a real run does; a step's own "Answer
  with my outcome" wins over either.
  """
  # The engine's jobs and the telemetry handlers are every test's.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Builder.TryDraft
  alias MishkaAutomation.{Run, StepRun, Wait}
  alias MishkaAutomationWeb.Builder.{Document, Preview}
  alias MishkaCmsBuilder.Graph

  require Ash.Query

  setup :automation_site

  defp draft(sandbox \\ nil) do
    ask =
      %{
        "id" => "ask",
        "group" => "main",
        "type" => "approval",
        "name" => "Ask",
        "settings" => %{"prompt" => "Go?", "answered_by" => ["role:publisher"]}
      }
      |> then(&if(sandbox, do: Map.put(&1, "sandbox", sandbox), else: &1))

    %{
      "meta" => %{"name" => "Ask"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => [
        ask,
        %{
          "id" => "note",
          "group" => "main",
          "type" => "flow.log",
          "name" => "Note",
          "settings" => %{"message" => "done"}
        }
      ]
    }
  end

  defp workflow!(ctx, draft),
    do: create_workflow!([project_id: ctx.project.id, draft: draft], opts(ctx))

  defp try!(ctx, workflow, attrs) do
    run = start_run!(Map.merge(%{workflow_id: workflow.id, sandbox: true}, attrs), opts(ctx))
    drain()
    Ash.get!(Run, run.id, opts(ctx))
  end

  defp step(ctx, run, id) do
    StepRun
    |> Ash.Query.filter(run_id == ^run.id and step_id == ^id)
    |> Ash.read_one!(opts(ctx))
  end

  defp card(ctx, run) do
    Wait
    |> Ash.Query.filter(run_id == ^run.id and kind == :decision)
    |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)
  end

  defp deck(actor, tenant),
    do: MishkaAutomation.deck_waiting!(actor: actor, tenant: tenant) |> Enum.map(& &1.id)

  test "by the first outcome, the sandbox answers a person's step itself", ctx do
    run = try!(ctx, workflow!(ctx, draft()), %{})

    assert run.state == :succeeded
    assert step(ctx, run, "ask").output["answered_by"] == "sandbox"
    refute card(ctx, run)
  end

  test "Ask me opens a card only the starter sees and answers, and the try waits for it", ctx do
    ref =
      :telemetry_test.attach_event_handlers(self(), [[:mishka_cms, :automation_sandbox, :asked]])

    master = create_user_with_permissions!(["admin:dashboard:*"])
    other = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)

    run = try!(ctx, workflow!(ctx, draft()), %{ask_people: true})

    assert run.state == :waiting
    assert run.stand_ins == %{"ask" => %{"mode" => "ask"}}
    assert_received {[:mishka_cms, :automation_sandbox, :asked], ^ref, %{}, %{step_id: "ask"}}

    card = card(ctx, run)
    assert card.asked == ["user:" <> ctx.admin.id]
    assert card.decision["sandbox_for"] == ctx.admin.id

    assert card.id in deck(ctx.admin, ctx.site.id)
    refute card.id in deck(master, nil), "a master who reads every card does not read this one"
    refute card.id in deck(other, ctx.site.id)

    assert {:error, refused} =
             MishkaAutomation.Scope.update(
               card,
               :answer,
               %{answer: %{"answer" => "approved"}},
               master
             )

    assert Exception.message(refused) =~ "not one you may answer"

    assert {:ok, _answered} =
             MishkaAutomation.Scope.update(
               card,
               :answer,
               %{answer: %{"answer" => "approved"}},
               ctx.admin
             )

    drain()
    run = Ash.get!(Run, run.id, opts(ctx))
    assert run.state == :succeeded
    assert %{"outcome" => "approved", "output" => answered} = run.data["steps"]["ask"]
    refute answered["answered_by"] == "sandbox"
    assert run.data["steps"]["note"]["outcome"] == "ok"
  end

  test "a step's own Answer with my outcome wins over Ask me", ctx do
    sandbox = %{"mode" => "answer", "outcome" => "approved", "output" => %{"note" => "mine"}}
    run = try!(ctx, workflow!(ctx, draft(sandbox)), %{ask_people: true})

    assert run.state == :succeeded
    assert run.stand_ins == %{}
    assert step(ctx, run, "ask").output["note"] == "mine"
    refute card(ctx, run)
  end

  test "the try dialog asks only for a draft with a person's step, and Ask me reaches the run",
       ctx do
    workflow = workflow!(ctx, draft())
    session = fn draft -> %{resource_id: workflow.id, document: graph(draft)} end

    assert Preview.defaults(session.(draft())).asks_people?

    refute Preview.defaults(session.(%{draft() | "steps" => tl(draft()["steps"])})).asks_people?

    {:ok, asked} =
      TryDraft
      |> Ash.Changeset.for_create(:ask, %{workflow_id: workflow.id, people: "ask"}, opts(ctx))
      |> Ash.create()

    assert asked.people == :ask

    assert {:ok, _started} =
             Preview.preview(:start, %{"people" => asked.people}, %{}, %{
               id: workflow.id,
               actor: ctx.admin
             })

    drain()

    [run] =
      Run |> Ash.Query.filter(workflow_id == ^workflow.id) |> Ash.read!(opts(ctx))

    assert run.stand_ins == %{"ask" => %{"mode" => "ask"}}
  end

  defp graph(draft) do
    {:ok, graph} = draft |> Document.to_graph() |> Graph.builder()
    graph
  end
end
