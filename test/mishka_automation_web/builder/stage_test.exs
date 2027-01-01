# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.StageTest do
  @moduledoc """
  The workflow's side of the builder's stage, history sheet and preview: publishing with its
  to-do list, the stage's words, named drafts and versions as snapshots, a sandbox try of the
  draft, and renaming the workflow.
  """
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Builder.{Publishing, RenameWorkflow, TryDraft}
  alias MishkaAutomation.Run
  alias MishkaAutomation.Test.StaleVersion
  alias MishkaAutomationWeb.Builder.{Document, DraftsTab, Live, Preview, RunLog, Snapshot}
  alias MishkaCmsBuilder.Graph

  @draft %{
    "triggers" => [%{"type" => "manual"}],
    "groups" => [
      %{"key" => "first", "name" => "First", "x" => 40, "y" => 40},
      %{"key" => "second", "name" => "Second", "x" => 400, "y" => 40}
    ],
    "steps" => [
      %{"id" => "wait", "group" => "first", "type" => "test.work", "name" => "Wait"},
      %{"id" => "rest", "group" => "second", "type" => "test.work", "name" => "Rest"}
    ],
    "pipes" => [%{"from" => "first", "to" => "second"}],
    "metadata" => %{"placed" => true}
  }

  setup do
    :ok = plug_in(:step_types, MishkaAutomation.Test.Hooks.WorkSteps)

    MishkaAutomation.Test.Work.reset()
    site = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = create_project!(%{name: "Ops"}, actor: admin, tenant: site.id)

    workflow =
      create_workflow!(%{name: "Wait", project_id: project.id, draft: @draft},
        actor: admin,
        tenant: site.id
      )

    %{site: site, admin: admin, workflow: workflow, ctx: %{id: workflow.id, actor: admin}}
  end

  defp tried(%{workflow: workflow, admin: admin, site: site}) do
    start_run!(%{workflow_id: workflow.id, sandbox: true},
      actor: admin,
      tenant: site.id
    )
  end

  defp change_draft(%{workflow: workflow, admin: admin, site: site}, name) do
    workflow = Ash.get!(MishkaAutomation.Workflow, workflow.id, actor: admin, tenant: site.id)

    draft =
      @draft
      |> Map.put("meta", workflow.draft["meta"])
      |> put_in(["steps", Access.at(0), "name"], name)

    MishkaAutomation.save_draft!(workflow, draft, actor: admin, tenant: site.id)
  end

  defp now(%{workflow: workflow, admin: admin, site: site}),
    do: Ash.get!(MishkaAutomation.Workflow, workflow.id, actor: admin, tenant: site.id)

  defp flush_reads(ref) do
    receive do
      {[:ash, :mishka_automation, :read, :stop], ^ref, _measures, _meta} -> flush_reads(ref)
    after
      0 -> :ok
    end
  end

  defp document(draft) do
    {:ok, graph} = draft |> Document.to_graph() |> Graph.builder()
    Graph.dump(graph)
  end

  describe "publishing from the stage" do
    test "an open to-do item refuses with how many and which", %{ctx: ctx} do
      assert {:error, said} = Publishing.publish(%{}, %{"note" => "First"}, ctx)
      assert said =~ "Fix 1 thing first"
      assert said =~ "Try it once in the sandbox"
    end

    test "the to-do items the draft decides are the builder's errors; the sandbox try is not",
         %{ctx: ctx} do
      assert Publishing.findings(@draft, ctx) == []

      asking =
        Map.update!(@draft, "steps", fn steps ->
          steps ++
            [
              %{
                "id" => "ask",
                "group" => "second",
                "type" => "approval",
                "name" => "Ask",
                "settings" => %{"prompt" => "Go?"}
              }
            ]
        end)

      assert [%{level: :error, message: "Someone answers its cards", node: "ask"}] =
               Publishing.findings(asking, ctx)
    end

    test "done, it makes v1 live and the stage's words follow the draft", %{ctx: ctx} = setup do
      assert unmarked(Publishing.label(ctx)) == "Publish v1"
      assert unmarked(Publishing.pill(ctx)) == "Draft, never published"

      tried(setup)

      assert {:ok, %{said: said}} = Publishing.publish(%{}, %{"note" => "First"}, ctx)
      assert unmarked(said) =~ "v1 is live"
      assert unmarked(Publishing.label(ctx)) == "Published"
      assert unmarked(Publishing.pill(ctx)) == "v1 live"

      change_draft(setup, "Wait longer")

      assert unmarked(Publishing.label(ctx)) == "Publish v2"
      assert unmarked(Publishing.pill(ctx)) == "v2 draft · v1 live"
    end

    test "an update of Automation changes no workflow: published before it, it is the live version still",
         %{ctx: ctx} = setup do
      tried(setup)
      {:ok, _published} = Publishing.publish(%{}, %{"note" => "First"}, ctx)
      :ok = StaleVersion.older!(now(setup))

      assert unmarked(Publishing.label(ctx)) == "Published"
      assert unmarked(Publishing.pill(ctx)) == "v1 live"
      assert Live.stage_state(ctx) == :live
      assert Publishing.changes(Publishing.read(ctx).workflow) == []

      assert {:error, said} = Publishing.publish(%{}, %{"note" => "Again"}, ctx)
      assert unmarked(said) == "The draft is the same as v1: there is nothing to publish."

      change_draft(setup, "Wait longer")

      assert unmarked(Publishing.label(ctx)) == "Publish v2"

      assert [%{kind: :steps_changed, names: ["Wait longer"]}] =
               Publishing.changes(Publishing.read(ctx).workflow)
    end

    test "a level of its own is no change of the draft", %{ctx: ctx} = setup do
      tried(setup)
      {:ok, _published} = Publishing.publish(%{}, %{"note" => "First"}, ctx)
      opts = [actor: setup.admin, tenant: setup.site.id]
      {:ok, lowered} = MishkaAutomation.lower_workflow_level(now(setup), 1, "It asks more", opts)

      assert lowered.draft["limits"]["level"] == 1
      assert unmarked(Publishing.label(ctx)) == "Published"
    end

    test "a draft that no longer builds is the live version while it is what that was made of",
         %{ctx: ctx} = setup do
      tried(setup)
      {:ok, _published} = Publishing.publish(%{}, %{"note" => "First"}, ctx)
      :ok = StaleVersion.gone!(now(setup), "test.work")

      assert unmarked(Publishing.label(ctx)) == "Published"
      change_draft(setup, "Wait longer")
      assert unmarked(Publishing.label(ctx)) == "Publish v2"
    end

    test "the stage reads the workflow once: the words, the pill and may share it",
         %{ctx: ctx} do
      kind = MishkaAutomationWeb.Builder.WorkflowKind
      assert {:ok, {Publishing, :read}} = MishkaCmsCore.Builder.Kind.Info.stage_read(kind)

      ref = watch_telemetry([[:ash, :mishka_automation, :read, :stop]])

      shared = Map.put(ctx, :stage, Publishing.read(ctx))
      flush_reads(ref)

      assert unmarked(Live.stage_label(shared)) == "Publish v1"
      assert unmarked(Publishing.pill(shared)) == "Draft, never published"
      assert Publishing.may_publish?(shared)

      refute_received {[:ash, :mishka_automation, :read, :stop], ^ref, _measures,
                       %{resource_short_name: :workflow}}
    end

    test "the button's look: held until it was tried, the live version, then changes again",
         %{ctx: ctx} = setup do
      assert {:ok, {Live, :stage_state}} =
               MishkaCmsCore.Builder.Kind.Info.stage_state(
                 MishkaAutomationWeb.Builder.WorkflowKind
               )

      assert Live.stage_state(ctx) == :blocked
      assert unmarked(Live.stage_label(ctx)) == "Publish v1"

      tried(setup)
      assert Live.stage_state(ctx) == :changes
      {:ok, _published} = Publishing.publish(%{}, %{"note" => "First"}, ctx)
      assert Live.stage_state(ctx) == :live
      assert unmarked(Live.stage_label(ctx)) == "v1 is live"

      workflow =
        Ash.get!(MishkaAutomation.Workflow, ctx.id, actor: setup.admin, tenant: setup.site.id)

      draft = put_in(workflow.draft, ["steps", Access.at(0), "name"], "Wait longer")
      MishkaAutomation.save_draft!(workflow, draft, actor: setup.admin, tenant: setup.site.id)
      assert Live.stage_state(ctx) == :changes
    end

    test "a stored draft with a step that stops a publish is blocked", %{ctx: ctx} = setup do
      workflow =
        Ash.get!(MishkaAutomation.Workflow, setup.workflow.id,
          actor: setup.admin,
          tenant: setup.site.id
        )

      asking =
        Map.update!(workflow.draft, "steps", fn steps ->
          steps ++
            [%{"id" => "ask", "group" => "second", "type" => "approval", "name" => "Ask"}]
        end)

      MishkaAutomation.save_draft!(workflow, asking, actor: setup.admin, tenant: setup.site.id)

      assert Live.stage_state(ctx) == :blocked
      assert Live.stage_state(Map.put(ctx, :token, "gone")) == :blocked
    end
  end

  describe "who is offered Publish" do
    test "a publisher of the project, not an editor; the kind names the check",
         %{ctx: ctx} = setup do
      assert {:ok, {Publishing, :may_publish?}} =
               MishkaCmsCore.Builder.Kind.Info.stage_may(MishkaAutomationWeb.Builder.WorkflowKind)

      assert Publishing.may_publish?(ctx)

      [editor, publisher] =
        for role <- [:editor, :publisher] do
          user =
            create_user_with_permissions!(["admin:dashboard:automation:workflow"],
              site_id: setup.site.id
            )

          MishkaAutomation.add_member!(
            %{project_id: setup.workflow.project_id, user_id: user.id, role: role},
            actor: setup.admin,
            tenant: setup.site.id
          )

          user
        end

      refute Publishing.may_publish?(%{ctx | actor: editor})
      assert Publishing.may_publish?(%{ctx | actor: publisher})
      refute Publishing.may_publish?(%{ctx | id: Ash.UUID.generate()})
    end

    test "an editor's dulled Publish says a project publisher publishes it", %{ctx: ctx} do
      assert %{locked: "A project publisher publishes it."} =
               MishkaCmsBuilderWeb.Live.KindPublish.stage(
                 MishkaAutomationWeb.Builder.WorkflowKind,
                 ctx
               )
    end
  end

  describe "an archived workflow" do
    setup %{workflow: workflow, admin: admin} do
      {:ok, archived} =
        MishkaAutomation.Scope.archive(workflow, %{reason: "Replaced"}, admin)

      %{archived: archived}
    end

    test "does not open in the builder: its page, with Restore, does, and brought back it opens",
         %{ctx: ctx, archived: archived, admin: admin} do
      assert {:error, {said, path}} = Document.load(ctx)
      assert unmarked(said) =~ ~s("Wait" is archived, so it can't be changed. Restore it)
      assert path == MishkaAutomationWeb.Routes.workflow_path(archived.id)

      {:ok, _back} = MishkaAutomation.Scope.update(archived, :unarchive, admin)
      assert {:ok, %{title: "Wait"}} = Document.load(ctx)
    end

    test "archived while its builder is open, nobody publishes it and the stage is read again once",
         %{ctx: ctx, archived: archived, workflow: workflow} do
      staged = Map.put(ctx, :stage, Publishing.read(ctx))
      refute Publishing.may_publish?(staged)
      assert Publishing.pill(staged) == "Archived"
      assert Publishing.locked(staged) =~ "Restore it"

      heard =
        &%Phoenix.Socket.Broadcast{
          event: "updated",
          payload: %{data: &1, changeset: %{data: workflow}}
        }

      ctx = Map.put(ctx, :token, nil)

      assert {:ok, %{name: "Wait", run: nil} = opened} =
               Document.overlay(heard.(workflow), %{run: nil}, ctx)

      refute_received :kind_restage
      assert :ignore = Document.overlay(heard.(workflow), opened, ctx)

      assert {:ok, overlay} = Document.overlay(heard.(archived), opened, ctx)

      assert_received :kind_restage
      assert :ignore = Document.overlay(heard.(archived), overlay, ctx)
      refute_received :kind_restage

      assert {:ok, _brought_back} = Document.overlay(heard.(workflow), overlay, ctx)
      assert_received :kind_restage
    end
  end

  describe "named drafts and versions as snapshots" do
    test "save, clash, replace and open a named draft", %{ctx: ctx} do
      document = document(@draft)

      assert {:ok, %{id: id, name: "Before"}} =
               DraftsTab.save(%{name: "Before", replace: nil, document: document, ctx: ctx})

      assert {:clash, %{id: ^id}} =
               DraftsTab.save(%{name: "Before", replace: nil, document: document, ctx: ctx})

      assert {:ok, %{id: ^id}} =
               DraftsTab.save(%{name: "Before", replace: id, document: document, ctx: ctx})

      long = String.duplicate("n", 61)

      assert {:error, "The name can be at most 60 characters."} =
               DraftsTab.save(%{name: long, replace: nil, document: document, ctx: ctx})

      assert {:ok, graph, "Before"} = Snapshot.snapshot({:draft, id}, ctx)
      assert Enum.map(graph.containers, & &1.id) == ["first", "second"]
      assert Enum.any?(graph.nodes, &(&1.id == "wait"))
    end

    test "a draft of another workflow of the site is never replaced, copied, opened or deleted",
         %{ctx: ctx} = setup do
      other =
        create_workflow!(
          %{name: "Other", project_id: setup.workflow.project_id, draft: @draft},
          actor: setup.admin,
          tenant: setup.site.id
        )

      document = document(@draft)

      {:ok, %{id: theirs}} =
        DraftsTab.save(%{
          name: "Theirs",
          replace: nil,
          document: document,
          ctx: %{ctx | id: other.id}
        })

      changed = document(put_in(@draft, ["steps", Access.at(0), "name"], "Changed"))

      assert {:error, "That draft is gone."} =
               DraftsTab.save(%{name: "Theirs", replace: theirs, document: changed, ctx: ctx})

      socket = %Phoenix.LiveView.Socket{
        assigns: %{__changed__: %{}, ctx: ctx, session: %{token: "none"}}
      }

      assert {:noreply, _socket} = DraftsTab.handle_event("fork", %{"id" => theirs}, socket)
      assert_receive {:kind_flash, :error, "That draft is gone."}

      assert {:error, "That draft is gone."} = Snapshot.snapshot({:draft, theirs}, ctx)

      url_state = DraftsTab.url_state(setup.workflow.id)
      assert url_state.path_params == %{workflow_id: setup.workflow.id, session: nil}

      named =
        Ash.get!(MishkaAutomation.WorkflowDraft, theirs,
          actor: setup.admin,
          tenant: setup.site.id
        )

      assert {:halt, {:error, "That draft is gone."}} = DraftsTab.deletable(named, url_state)
      assert :ok = DraftsTab.deletable(named, %{path_params: %{workflow_id: other.id}})

      assert [%{name: "Theirs", draft: draft}] =
               MishkaAutomation.named_drafts!(other.id, actor: setup.admin, tenant: setup.site.id)

      assert draft == Document.to_draft(document)

      assert [] =
               MishkaAutomation.named_drafts!(setup.workflow.id,
                 actor: setup.admin,
                 tenant: setup.site.id
               )
    end

    test "a version and the live one are drawn; another workflow's is not", %{ctx: ctx} = setup do
      assert {:error, said} = Snapshot.snapshot(:live, ctx)
      assert unmarked(said) =~ "never been published"

      tried(setup)
      {:ok, _} = Publishing.publish(%{}, %{"note" => "First"}, ctx)

      [version] =
        MishkaAutomation.list_versions!(setup.workflow.id,
          actor: setup.admin,
          tenant: setup.site.id
        )

      assert {:ok, graph, label} = Snapshot.snapshot({:version, version.id}, ctx)
      assert unmarked(label) == "v1"
      assert Enum.map(graph.edges, &{&1.from, &1.to}) == [{"first", "second"}]
      assert {:ok, _graph, label} = Snapshot.snapshot(:live, ctx)
      assert unmarked(label) == "v1"

      assert {:error, _gone} =
               Snapshot.snapshot({:version, version.id}, %{ctx | id: Ash.UUID.generate()})

      assert {:error, _gone} = Snapshot.snapshot({:draft, Ash.UUID.generate()}, ctx)
    end
  end

  describe "the Preview" do
    test "the try starts a sandbox run of the draft and the canvas follows it", %{ctx: ctx} do
      assert {:ok, %{topics: topics, said: said}} =
               Preview.preview(:start, %{"input" => %{}, "reason" => "Check"}, %{}, ctx)

      assert unmarked(said) =~ "Sandbox run #"
      assert "automation:step_run:" <> _id = Enum.at(topics, 1)

      [run] = Ash.read!(Run, actor: ctx.actor, tenant: ctx.actor.site_id)
      assert run.sandbox and is_nil(run.version_id) and run.reason == "Check"

      drain(scheduled: true)
      run = Ash.get!(Run, run.id, actor: ctx.actor, tenant: run.site_id)

      heard = %Phoenix.Socket.Broadcast{event: "updated", payload: %{data: run}}
      assert {:ok, overlay, :audit} = Live.overlay(heard, %{shown?: true}, ctx)

      assert overlay.steps["wait"] == :done and overlay.steps["rest"] == :done
      assert overlay.line =~ "It finished well"
      assert {"Open the run", "/admin/dashboard/automation/runs/" <> _id} = overlay.link
      assert [{_pipe, true}] = Map.to_list(overlay.walked)
      assert RunLog.state(overlay) == :ended
    end

    test "Back to editing cancels the try that has not ended", %{ctx: ctx} do
      {:ok, _started} = Preview.preview(:start, %{}, %{}, ctx)
      assert {:ok, %{said: said}} = Preview.preview(:stop, %{}, %{}, ctx)
      assert said =~ "stopped"

      assert [%{state: :cancelled}] = Ash.read!(Run, actor: ctx.actor, tenant: ctx.actor.site_id)

      assert_receive {:kind_overlay, :opened}
      assert {:ok, overlay} = Live.overlay(:opened, %{shown?: true}, ctx)
      assert RunLog.text(overlay.run) =~ "It was stopped"
      refute RunLog.text(overlay.run) =~ "waits at"
    end

    test "the sample input form checks nothing it does not have and starts nothing", %{ctx: ctx} do
      assert {:ok, %{input: %{"input" => "x"}}} =
               TryDraft
               |> Ash.Changeset.for_create(
                 :ask,
                 %{workflow_id: ctx.id, input: %{"input" => "x", "blank" => ""}},
                 actor: ctx.actor
               )
               |> Ash.create()

      assert [] = Ash.read!(Run, actor: ctx.actor, tenant: ctx.actor.site_id)
    end
  end

  test "the workflow kind publishes and previews through these modules" do
    kind = MishkaAutomationWeb.Builder.WorkflowKind

    assert MishkaCmsCore.Builder.Kind.Info.stage?(kind)
    assert MishkaCmsCore.Builder.Kind.Info.preview?(kind)

    assert {:ok, {:window, MishkaAutomationWeb.Builder.FormWindow.Publish}} =
             MishkaCmsCore.Builder.Kind.Info.stage_publish(kind)

    assert {:ok, {:window, MishkaAutomationWeb.Builder.Preview.Window}} =
             MishkaCmsCore.Builder.Kind.Info.preview_form(kind)
  end

  test "the run log bar has three states" do
    assert RunLog.state(%{}) == :none
    assert RunLog.state(%{run: %{state: :running}}) == :running
    assert RunLog.state(%{run: %{state: :failed}}) == :ended
  end

  test "the Level chip names the level the workflow opened with and is tinted by it" do
    assert unmarked(Live.level_label(%{session: %{meta: %{level: 1}}})) ==
             "L1 · asks before every step"

    assert Live.level_tone(%{session: %{meta: %{level: 1}}}) == :ok
    assert Live.level_tone(%{session: %{meta: %{level: 2}}}) == :info
    assert Live.level_tone(%{session: %{meta: %{level: 4}}}) == :warning
    assert Live.level_tone(%{}) == :neutral

    assert unmarked(Live.level_title(%{session: %{meta: %{level: 1}}})) ==
             "Level 1 · asks before every step"

    assert for(
             level <- 1..4,
             do: unmarked(Live.level_title(%{session: %{meta: %{level: level}}}))
           ) ==
             for(level <- 1..4, do: unmarked(MishkaAutomationWeb.Design.level_option(level)))
  end

  test "the editor opens with one crumb, the project's chip, and the site's for a master",
       %{ctx: ctx} = setup do
    assert {:ok, opened} = Document.load(ctx)
    assert [{"Workflows", "/admin/dashboard/automation/workflows"}] = opened.crumbs
    assert [%{label: "Ops", title: "Project"}] = opened.chips

    master = create_user_with_permissions!(["*"])
    assert {:ok, %{chips: chips}} = Document.load(%{ctx | actor: master})
    assert Enum.map(chips, & &1.label) == ["Ops", setup.site.name]
  end

  test "renaming the workflow writes its name and what it does", %{ctx: ctx} = setup do
    assert {:ok, %{said: said}} =
             RenameWorkflow
             |> Ash.Changeset.for_create(
               :rename,
               %{workflow_id: ctx.id, name: "Wait well", description: "Waits twice"},
               actor: ctx.actor
             )
             |> Ash.create()

    assert said =~ "Wait well"

    workflow =
      Ash.get!(MishkaAutomation.Workflow, ctx.id, actor: setup.admin, tenant: setup.site.id)

    assert workflow.name == "Wait well"
    assert workflow.draft["meta"]["description"] == "Waits twice"
  end
end
