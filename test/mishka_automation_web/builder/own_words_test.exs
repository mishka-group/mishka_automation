# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.OwnWordsTest do
  @moduledoc """
  What a step says of itself beside its type (`MishkaAutomation.Workflow.OwnWords`) goes with it
  through the open builder and each copy of the workflow.
  """
  use MishkaAutomation.ConnCase, async: false

  import MishkaAutomation.Test.EditorSession
  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.Workflow.OwnWords
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsBuilder.{DocumentSession, Graph}
  alias MishkaCmsBuilder.States.EditorSessionState
  alias MishkaCmsCore.Install.Extensions

  @own %{"effect" => "outside", "publishes" => true, "risk_class" => "payments"}
  @draft %{
    "meta" => %{"name" => "Pay"},
    "triggers" => [%{"type" => "manual"}],
    "groups" => [%{"key" => "main", "name" => "Main"}],
    "steps" => [
      Map.merge(
        %{
          "id" => "pay",
          "group" => "main",
          "type" => "delay",
          "name" => "Pay",
          "settings" => %{"seconds" => 5}
        },
        @own
      )
    ]
  }

  setup :serve_localhost!

  setup %{site: site} do
    :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    opts = [actor: admin, tenant: site.id]
    project = create_project!(%{name: "Desk"}, opts)
    workflow = published_workflow!(%{project_id: project.id, draft: @draft}, opts)

    on_exit(fn ->
      for token <- EditorSessionState.tokens(),
          match?({:ok, _session}, DocumentSession.fetch(token)),
          do: DocumentSession.close(token)
    end)

    %{admin: admin, opts: opts, workflow: workflow}
  end

  defp own(%{draft: %{"steps" => steps}}), do: Enum.map(steps, &OwnWords.take/1)
  defp read(ctx), do: MishkaAutomation.get_workflow!(ctx.workflow.id, ctx.opts)

  test "a change in the builder, its undo and redo, and a copy of the step keep it", ctx do
    {:ok, view, _html} =
      build_conn_for_host() |> log_in(ctx.admin) |> live(Routes.builder_path(ctx.workflow.id))

    render_async(view)
    %{token: token} = session(ctx.workflow)

    for change <- [
          &DocumentSession.apply_op(&1, %{"kind" => "rename", "id" => "pay", "label" => "Pay it"}),
          &DocumentSession.undo/1,
          &DocumentSession.redo/1
        ] do
      assert {:ok, _session} = change.(token)
      written!(ctx.workflow)
      assert own(read(ctx)) == [@own]
    end

    {:ok, %{document: document}} = DocumentSession.fetch(token)
    {:ok, graph} = Graph.builder(document)

    fresh = fn node -> Map.merge(node, %{"id" => "pay_2", "label" => "Pay (copy)"}) end

    assert {:ops, ops, words} =
             Graph.Clipboard.paste(graph, Graph.Clipboard.copy(graph, ["pay"]),
               into: "main",
               fresh: fresh
             )

    assert {:ok, _session} = DocumentSession.apply_ops(token, ops, words, [])
    written!(ctx.workflow)
    assert own(read(ctx)) == [@own, @own]
  end

  test "a copy of the workflow, a template of it and a version brought back keep it", ctx do
    assert {:ok, copy} = MishkaAutomation.duplicate_workflow(ctx.workflow.id, %{}, ctx.opts)
    assert own(copy) == [@own]

    assert {:ok, saved} =
             MishkaAutomation.save_template(
               %{workflow_id: ctx.workflow.id, name: "Pay", description: "Pays.", who: :site},
               ctx.opts
             )

    made =
      MishkaAutomation.create_from_template!(
        "saved." <> saved.id,
        %{answers: %{}, project_id: ctx.workflow.project_id},
        ctx.opts
      )

    assert own(made) == [@own]

    bare = update_in(@draft, ["steps", Access.at(0)], &Map.drop(&1, OwnWords.keys()))
    changed = MishkaAutomation.save_draft!(ctx.workflow, bare, ctx.opts)
    assert own(changed) == [%{}]

    assert {:ok, back} =
             MishkaAutomation.restore_workflow(changed, changed.live_version_id, %{}, ctx.opts)

    assert own(back) == [@own]
  end
end
