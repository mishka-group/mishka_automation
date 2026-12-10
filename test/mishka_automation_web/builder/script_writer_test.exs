# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.ScriptWriterTest do
  @moduledoc """
  A project's editor without `admin:dashboard:automation:script` edits a workflow in the builder
  but writes no Lua (`MishkaAutomation.Resources.Validations.ScriptWriter`): the builder refuses a
  Lua step dropped from the Library, a script's code changed, or a group's join set to a Lua
  expression before the change lands, in the rule's own sentence; the Library's Lua card and a
  script's code are shown but not usable. Moving or removing a script stays theirs, and a person
  with the permission writes one as before.
  """
  # serve_localhost!/1 caches the master site and marks the CMS installed for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.Resources.Validations.ScriptWriter
  alias MishkaAutomationWeb.Builder.Document
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsBuilder.DocumentSession
  alias MishkaCmsBuilder.States.EditorSessionState

  @draft %{
    "triggers" => [%{"type" => "manual"}],
    "groups" => [
      %{"key" => "main", "name" => "Main", "x" => 40, "y" => 40, "mode" => "together"},
      %{"key" => "other", "name" => "Other", "x" => 400, "y" => 40}
    ],
    "steps" => [
      %{
        "id" => "lua",
        "group" => "main",
        "type" => "script.lua",
        "name" => "Lua",
        "settings" => %{"code" => "return 1"}
      },
      %{"id" => "wait", "group" => "other", "type" => "delay", "name" => "Wait"}
    ],
    "pipes" => [%{"from" => "main", "to" => "other"}],
    "metadata" => %{"placed" => true}
  }

  setup :serve_localhost!

  setup %{site: site} do
    admin = create_admin("owner@example.com")
    project = create_project!(%{name: "Ops"}, actor: admin, tenant: site.id)

    workflow =
      create_workflow!(%{name: "Lua", project_id: project.id, draft: @draft},
        actor: admin,
        tenant: site.id
      )

    on_exit(fn ->
      for token <- EditorSessionState.tokens(),
          match?({:ok, _session}, DocumentSession.fetch(token)),
          do: DocumentSession.close(token)
    end)

    %{workflow: workflow, admin: admin, project: project}
  end

  defp editor(%{site: site, admin: admin, project: project}, permissions) do
    user =
      create_admin(
        "e#{System.unique_integer([:positive])}@example.com",
        site.id,
        permissions
      )

    MishkaAutomation.add_member!(
      %{project_id: project.id, user_id: user.id, role: :editor},
      actor: admin,
      tenant: site.id
    )

    user
  end

  defp signed_in(user), do: log_in(build_conn_for_host(), user)

  # This test's own session: another module's may be open at the same time.
  defp session(workflow) do
    [session] =
      for token <- EditorSessionState.tokens(),
          {:ok, %DocumentSession{resource_id: id} = session} <- [DocumentSession.fetch(token)],
          id == workflow.id,
          do: session

    session
  end

  defp dumped(workflow), do: MishkaCmsBuilder.Graph.dump(session(workflow).document)

  defp scripts(workflow),
    do: Enum.filter(session(workflow).document.nodes, &(&1.type == "script.lua"))

  defp code(workflow, id),
    do: Enum.find(session(workflow).document.nodes, &(&1.id == id)).data["settings"]["code"]

  defp drop(view, entry, container) do
    view
    |> element("#pb-graph")
    |> render_hook("graph_drop", %{"entry" => entry, "container" => container})
  end

  describe "a project's editor without the script permission" do
    setup ctx do
      user = editor(ctx, ["admin:dashboard:automation:workflow"])
      %{user: user, conn: signed_in(user)}
    end

    test "dropping a Lua step is refused in the rule's sentence and lands nowhere", %{
      conn: conn,
      workflow: workflow
    } do
      {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))
      before = scripts(workflow)

      html = drop(view, "steps:script.lua", "other")

      assert html =~ "needs the script permission"
      refute html =~ "Validation failed"
      assert scripts(workflow) == before
    end

    test "the Library shows the Lua card, not draggable, saying why; a press is refused", %{
      conn: conn,
      workflow: workflow
    } do
      {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))
      card = "[data-graph-entry$='steps:script.lua']"

      assert has_element?(view, card <> "[draggable=false][title*='script permission']")
      assert has_element?(view, "[data-graph-entry$='steps:delay'][draggable=true]")

      html = view |> element(card) |> render_click()

      assert html =~ "needs the script permission"
      assert length(scripts(workflow)) == 1
    end

    test "a script's code is read-only and a change of it is refused", %{
      conn: conn,
      workflow: workflow,
      user: user
    } do
      {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id, step: "lua"))

      assert has_element?(view, "#step-setup-lua-form textarea[name='form[code]'][readonly]")
      assert has_element?(view, "#step-setup-lua-form", "script permission")

      view
      |> element("#step-setup-lua-form")
      |> render_change(%{"form" => %{"code" => "return 2"}})

      assert flashes(view) =~ "Writing or changing a Lua script needs the script permission"
      assert code(workflow, "lua") == "return 1"

      refused =
        DocumentSession.apply_op(
          session(workflow).token,
          %{kind: :set_data, id: "lua", path: ["settings", "code"], value: "return 2"},
          actor: user
        )

      assert refused == {:error, ScriptWriter.refusal()}
      assert code(workflow, "lua") == "return 1"
    end

    test "the time limit of a script is still theirs to change", %{
      conn: conn,
      workflow: workflow
    } do
      {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id, step: "lua"))

      view
      |> form("#step-setup-lua-form", %{"form" => %{"time_limit_ms" => "300"}})
      |> render_change()

      settings = Enum.find(session(workflow).document.nodes, &(&1.id == "lua")).data["settings"]

      assert MishkaAutomation.Shapes.to_data(settings) == %{
               "code" => "return 1",
               "time_limit_ms" => 300
             }
    end

    test "a script is moved and removed, and the draft saves", %{
      conn: conn,
      workflow: workflow,
      user: user
    } do
      {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))

      view
      |> element("#pb-graph")
      |> render_hook("graph_move", %{"id" => "lua", "container" => "other"})

      assert [%{container: "other"}] = scripts(workflow)

      assert {:ok, _saved} =
               Document.save(dumped(workflow), %{id: workflow.id, actor: user})

      view |> element("#pb-graph") |> render_hook("graph_remove", %{"ids" => ["lua"]})

      assert scripts(workflow) == []

      assert {:ok, _saved} =
               Document.save(dumped(workflow), %{id: workflow.id, actor: user})
    end

    test "Done when offers no Lua expression, and a group's join is not set to one", %{
      conn: conn,
      workflow: workflow,
      user: user
    } do
      {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id, group: "main"))

      assert has_element?(view, "#group-setup-main-form select[name='form[join]']")
      refute has_element?(view, "#group-setup-main-form option[value=script]")
      assert has_element?(view, "#group-setup-main-form", "script permission")

      refused =
        DocumentSession.apply_ops(
          session(workflow).token,
          [
            %{kind: :set_data, id: "main", path: ["rules", "join"], value: "script"},
            %{
              kind: :set_data,
              id: "main",
              path: ["rules", "join_options", "expression"],
              value: "ok > 0"
            }
          ],
          "Changed the setup",
          actor: user
        )

      assert refused == {:error, ScriptWriter.refusal()}

      assert Enum.find(session(workflow).document.containers, &(&1.id == "main")).data["rules"] in [
               nil,
               %{}
             ]
    end
  end

  describe "a project's editor with the script permission" do
    setup ctx do
      user =
        editor(ctx, ["admin:dashboard:automation:workflow", "admin:dashboard:automation:script"])

      %{user: user, conn: signed_in(user)}
    end

    test "drops a Lua step, changes its code and offers Done when's Lua expression", %{
      conn: conn,
      workflow: workflow,
      user: user
    } do
      {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id, group: "main"))
      assert has_element?(view, "#group-setup-main-form option[value=script]")

      {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))
      assert has_element?(view, "[data-graph-entry$='steps:script.lua'][draggable=true]")

      drop(view, "steps:script.lua", "other")
      assert length(scripts(workflow)) == 2

      assert {:ok, _session} =
               DocumentSession.apply_op(
                 session(workflow).token,
                 %{kind: :set_data, id: "lua", path: ["settings", "code"], value: "return 2"},
                 actor: user
               )

      assert code(workflow, "lua") == "return 2"
    end
  end

  describe "an unsaved session catching up with a script someone else saved" do
    defp leave(view) do
      ref = Process.monitor(view.pid)
      GenServer.stop(view.pid)
      assert_receive {:DOWN, ^ref, :process, _pid, _reason}
    end

    # `user` leaves the builder with an unsaved change; the owner then saves a new script code.
    defp behind(ctx, user) do
      conn = signed_in(user)
      {:ok, view, _html} = live(conn, Routes.builder_path(ctx.workflow.id))
      token = session(ctx.workflow).token
      leave(view)

      {:ok, _session} =
        DocumentSession.apply_op(
          token,
          %{"kind" => "rename", "id" => "wait", "label" => "Wait a bit"},
          actor: user
        )

      owner = %{actor: ctx.admin, id: ctx.workflow.id}
      {:ok, %{document: graph, stamp: stamp}} = Document.load(owner)
      written = graph |> MishkaCmsBuilder.Graph.dump() |> coded("lua", "return 2")
      assert {:ok, %{stamp: newer}} = Document.save(written, Map.put(owner, :stamp, stamp))

      {:ok, back, _html} = live(conn, Routes.builder_path(ctx.workflow.id))
      {back, newer}
    end

    defp coded(document, id, code) do
      nodes =
        Enum.map(document.nodes, fn
          %{id: ^id, data: data} = node ->
            %{node | data: put_in(data, ["settings", "code"], code)}

          node ->
            node
        end)

      %{document | nodes: nodes}
    end

    for {who, permissions} <- [
          {"without", ["admin:dashboard:automation:workflow"]},
          {"with", ["admin:dashboard:automation:workflow", "admin:dashboard:automation:script"]}
        ] do
      test "an editor #{who} the script permission takes it as one undo step and saves after",
           ctx do
        user = editor(ctx, unquote(permissions))
        {back, newer} = behind(ctx, user)
        workflow = ctx.workflow

        assert code(workflow, "lua") == "return 2"
        assert session(workflow).stamp == newer
        refute render(back) =~ "could not be brought in"

        assert {:ok, %{stamp: _next}} =
                 Document.save(dumped(workflow), %{
                   actor: user,
                   id: workflow.id,
                   stamp: session(workflow).stamp
                 })

        render_hook(back, "undo", %{})

        assert Enum.find(session(workflow).document.nodes, &(&1.id == "wait")).label ==
                 "Wait a bit"
      end
    end
  end
end
