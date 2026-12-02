# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.RefusedTest do
  @moduledoc """
  #30: "Reject and stop the run", and "An ended card is never approved; its run is stopped". A
  person's step refused (rejected, or nobody answered in time) with no pipe for that answer stops
  the run: it ends `cancelled`, says why, and its journal says it was stopped. A pipe for the
  answer is still followed.
  """

  use MishkaAutomation.DataCase, async: false

  import MishkaAutomation.Test.Engine, only: [drain: 0]

  @workflow "admin:dashboard:automation:workflow"

  setup do
    site = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = MishkaAutomation.create_project!(%{name: "Refused"}, actor: admin, tenant: site.id)
    publisher = create_user_with_permissions!([@workflow], site_id: site.id)

    MishkaAutomation.add_member!(
      %{project_id: project.id, user_id: publisher.id, role: :publisher},
      actor: admin,
      tenant: site.id
    )

    %{site: site, admin: admin, project: project, publisher: publisher}
  end

  defp opts(ctx, actor \\ nil), do: [actor: actor || ctx.admin, tenant: ctx.site.id]

  defp engine(ctx),
    do: [tenant: ctx.site.id, context: %{private: %{ash_oban?: true}}, authorize?: false]

  defp ask(type, extra \\ %{}) do
    settings =
      Map.merge(%{"prompt" => "Go?", "answered_by" => ["role:publisher"]}, extra)

    %{
      "id" => "ask",
      "group" => "ask",
      "type" => type,
      "name" => "Ask the editor",
      "settings" => settings
    }
  end

  defp run!(ctx, steps, pipes \\ []) do
    groups =
      steps |> Enum.map(& &1["group"]) |> Enum.uniq() |> Enum.map(&%{"key" => &1, "name" => &1})

    draft = %{
      "meta" => %{"name" => "Refused"},
      "trigger" => %{"type" => "manual"},
      "groups" => groups,
      "steps" => steps,
      "pipes" => pipes
    }

    workflow =
      %{project_id: ctx.project.id, draft: draft}
      |> MishkaAutomation.create_workflow!(opts(ctx))
      |> MishkaAutomation.publish_workflow!(opts(ctx))

    run = MishkaAutomation.start_run!(%{workflow_id: workflow.id}, opts(ctx))
    drain()
    run
  end

  defp card(ctx, run),
    do:
      ctx
      |> opts()
      |> MishkaAutomation.list_waits!()
      |> Enum.find(&(&1.run_id == run.id and &1.state == :open))

  defp reload(ctx, run), do: MishkaAutomation.get_run!(run.id, opts(ctx))
  defp journal(ctx, run), do: MishkaAutomation.run_journal!(run.id, opts(ctx))

  test "a rejected approval with no rejected pipe stops the run, with the reason", ctx do
    run = run!(ctx, [ask("approval")])

    MishkaAutomation.answer_wait!(
      card(ctx, run),
      %{"answer" => "rejected", "note" => "Too early."},
      opts(ctx, ctx.publisher)
    )

    drain()
    run = reload(ctx, run)

    assert run.state == :cancelled
    assert run.finished_at
    assert run.error =~ "Ask the editor"
    assert run.error =~ "Too early"

    last = ctx |> journal(run) |> List.last()
    assert last.kind == "run_cancelled"
    assert last.message =~ "stopped"
    refute Enum.any?(journal(ctx, run), &(&1.kind == "run_finished"))
  end

  test "a rejected question stops the run", ctx do
    form = %{"fields" => [%{"name" => "tag", "type" => "string", "label" => "Tag"}]}
    run = run!(ctx, [ask("question", %{"form" => form})])

    MishkaAutomation.answer_wait!(
      card(ctx, run),
      %{"answer" => "rejected", "note" => "Not ours."},
      opts(ctx, ctx.publisher)
    )

    drain()
    assert reload(ctx, run).state == :cancelled
  end

  test "an approval nobody answered in time stops the run: an ended card is never approved",
       ctx do
    run = run!(ctx, [ask("approval")])

    ctx |> card(run) |> Ash.Changeset.for_update(:expire, %{}, engine(ctx)) |> Ash.update!()
    drain()
    run = reload(ctx, run)

    assert run.state == :cancelled
    assert run.error =~ "in time"
  end

  test "a rejected approval with a rejected pipe follows it", ctx do
    note = %{
      "id" => "note",
      "group" => "note",
      "type" => "delay",
      "name" => "Note",
      "settings" => %{"seconds" => 1}
    }

    run =
      run!(ctx, [ask("approval"), note], [%{"from" => "ask", "to" => "note", "on" => "rejected"}])

    MishkaAutomation.answer_wait!(
      card(ctx, run),
      %{"answer" => "rejected", "note" => "No."},
      opts(ctx, ctx.publisher)
    )

    drain()
    assert reload(ctx, run).current_step_id == "note"
  end
end
