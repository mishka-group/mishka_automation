# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.RenamedGroupsTest do
  @moduledoc """
  A group keyed as one of its steps opens on the canvas under `<key>_group`. The builder says
  which group and why, as a toast, when the page opens on such a draft and when the Code view's
  Apply reads one, so the rename is never silent.
  """
  # serve_localhost!/1 caches the master site and marks the CMS installed for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaAutomation.Test.EditorSession
  import MishkaCmsCore.Test.Admin

  alias MishkaAutomationWeb.Builder.Document
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsBuilder.DocumentSession
  alias MishkaCmsBuilder.States.EditorSessionState

  @wait %{
    "id" => "wait",
    "group" => "main",
    "type" => "delay",
    "name" => "Wait",
    "settings" => %{"seconds" => 1}
  }

  @plain %{
    "triggers" => [%{"type" => "manual"}],
    "groups" => [%{"key" => "main", "name" => "Main", "x" => 40, "y" => 40}],
    "steps" => [@wait],
    "metadata" => %{"placed" => true}
  }

  @clash %{
    @plain
    | "groups" => [%{"key" => "wait", "name" => "Main", "x" => 40, "y" => 40}],
      "steps" => [%{@wait | "group" => "wait"}]
  }

  setup :serve_localhost!

  setup %{site: site} do
    admin = create_admin("renamed@example.com")
    project = create_project!(%{name: "Ops"}, actor: admin, tenant: site.id)

    on_exit(fn ->
      for token <- EditorSessionState.tokens(),
          match?({:ok, _session}, DocumentSession.fetch(token)),
          do: DocumentSession.close(token)
    end)

    %{admin: admin, project: project}
  end

  defp workflow!(%{admin: admin, project: project, site: site}, draft) do
    create_workflow!(%{name: "Renamed", project_id: project.id, draft: draft},
      actor: admin,
      tenant: site.id
    )
  end

  # The toast is sent by the page to itself while it handles its first overlay message; one
  # render waits that message out, so the next one draws the toast.
  defp said?(view) do
    _settled = render(view)
    unmarked(render(view)) =~ "The group &quot;wait&quot; is now &quot;wait_group&quot;"
  end

  test "the page opened on a draft whose group is keyed as its step says the group was renamed",
       ctx do
    workflow = workflow!(ctx, @clash)
    {:ok, view, _html} = live(ctx.conn, Routes.builder_path(workflow.id))

    assert said?(view)
    assert Enum.map(session(workflow).document.containers, & &1.id) == ["wait_group"]
  end

  test "a draft with no clash opens with no such toast", ctx do
    workflow = workflow!(ctx, @plain)
    {:ok, view, _html} = live(ctx.conn, Routes.builder_path(workflow.id))

    _settled = render(view)
    refute render(view) =~ "is now"
  end

  test "the Code view's Apply says which group it renamed and why", ctx do
    workflow = workflow!(ctx, @plain)
    {:ok, view, _html} = live(ctx.conn, Routes.builder_path(workflow.id, view: "code"))
    refute said?(view)

    render_hook(view, "code_apply", %{"text" => JSON.encode!(@clash)})

    assert said?(view)
    assert "wait_group" in Enum.map(session(workflow).document.containers, & &1.id)
  end

  test "the renamed groups are named in the draft's order, with the words that say why" do
    assert Document.renamed_groups(@clash) == [{"wait", "wait_group"}]
    assert Document.renamed_groups(@plain) == []
    assert Document.renamed_words([]) == nil

    assert unmarked(Document.renamed_words([{"wait", "wait_group"}])) =~
             ~s(already has the id "wait")
  end
end
