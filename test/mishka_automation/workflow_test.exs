# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.WorkflowTest do
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.{Version, Workflow}

  @area "admin:dashboard:automation:workflow"

  @steps [
    %{
      "id" => "fetch",
      "group" => "main",
      "type" => "http",
      "name" => "Fetch",
      "settings" => %{"url" => "https://example.com"}
    },
    %{
      "id" => "ask",
      "group" => "main",
      "type" => "approval",
      "name" => "Ask",
      "settings" => %{"prompt" => "Go?", "answered_by" => ["role:publisher"]}
    }
  ]

  setup do
    site = create_site!()
    other = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    publisher = create_user_with_permissions!([@area], site_id: site.id)
    project = create_project!(%{name: "Content"}, actor: admin, tenant: site.id)

    MishkaAutomation.add_member!(
      %{project_id: project.id, user_id: publisher.id, role: :publisher},
      actor: admin,
      tenant: site.id
    )

    %{
      site: site,
      other: other,
      project: project,
      admin: admin,
      publisher: publisher,
      stranger: create_user_with_permissions!([@area], site_id: other.id),
      nobody: create_user!(site_id: site.id),
      master: create_user_with_permissions!(["admin:dashboard:*"])
    }
  end

  defp create(ctx, params, actor \\ nil) do
    in_project = Map.put_new(params, :project_id, ctx.project.id)

    MishkaAutomation.create_workflow(in_project,
      actor: actor || ctx.publisher,
      tenant: ctx.site.id
    )
  end

  defp act(ctx, workflow, action, params \\ %{}, actor \\ nil) do
    opts = [actor: actor || ctx.publisher, tenant: ctx.site.id]

    case action do
      :save_draft ->
        MishkaAutomation.save_draft(workflow, params.draft, opts)

      :restore ->
        MishkaAutomation.restore_workflow(
          workflow,
          params.version_id,
          Map.delete(params, :version_id),
          opts
        )

      :publish ->
        MishkaAutomation.publish_workflow(workflow, params, opts)

      :pause ->
        MishkaAutomation.pause_workflow(workflow, params, opts)

      :resume ->
        MishkaAutomation.resume_workflow(workflow, params, opts)

      :archive ->
        MishkaAutomation.archive_workflow(workflow, params, opts)

      :unarchive ->
        MishkaAutomation.unarchive_workflow(workflow, params, opts)
    end
  end

  defp good_draft(name \\ "Digest") do
    %{
      "meta" => %{"name" => name},
      "triggers" => [%{"type" => "manual"}],
      "steps" => @steps,
      "groups" => [%{"key" => "main", "name" => "Main"}]
    }
  end

  defp versions(ctx, workflow) do
    workflow.id
    |> MishkaAutomation.list_versions!(actor: ctx.publisher, tenant: ctx.site.id)
    |> Enum.reverse()
  end

  test "starts as a draft with its problems listed, and the person who made it", ctx do
    assert {:ok, workflow} = create(ctx, %{name: "  Morning digest  "})

    assert workflow.state == :draft
    assert workflow.name == "Morning digest"
    assert workflow.created_by_id == ctx.publisher.id
    assert workflow.owner_id == ctx.publisher.id
    assert workflow.project_id == ctx.project.id
    assert workflow.draft["meta"]["name"] == "Morning digest"
    assert workflow.draft["triggers"] == [%{"type" => "manual"}]
    assert [%{"field" => "steps"} | _] = workflow.draft_problems
  end

  test "its cards are answered by people of its site or masters, never by one of another site",
       ctx do
    assert {:error, error} = create(ctx, %{name: "Asks", answered_by: [ctx.stranger.id]})
    assert Exception.message(error) =~ "people who can open Decisions"

    assert {:error, _elsewhere} =
             MishkaAutomation.Scope.create(
               Workflow,
               :create,
               %{project_id: ctx.project.id, name: "Asks", answered_by: [ctx.stranger.id]},
               ctx.master,
               ctx.site.id
             )

    people = [ctx.publisher.id, ctx.master.id]
    assert {:ok, workflow} = create(ctx, %{name: "Asks", answered_by: people})
    assert workflow.draft["metadata"]["cards"]["answered_by"] == people
  end

  test "starts at level 1 when nobody names a level, published too, and at the one named", ctx do
    for input <- [%{name: "Plain"}, %{draft: good_draft("Given")}] do
      input = Map.update(input, :draft, nil, &Map.delete(&1, "limits"))
      assert {:ok, %{level: 1} = workflow} = create(ctx, Map.reject(input, &is_nil(elem(&1, 1))))

      if input[:draft],
        do: assert({:ok, %{level: 1}} = act(ctx, workflow, :publish, %{note: "first"}))
    end

    assert {:ok, %{level: 2}} = create(ctx, %{name: "Named", level: 2})
  end

  test "starts from a given draft, whose name it takes when none is given", ctx do
    assert {:ok, workflow} = create(ctx, %{draft: good_draft("Imported")})
    assert workflow.name == "Imported"
    assert workflow.draft_problems == []
  end

  test "saving a draft keeps it even when it does not build yet, reads its name and keeps the level",
       ctx do
    {:ok, workflow} = create(ctx, %{name: "Digest"})
    broken = Map.put(good_draft("Renamed"), "pipes", [%{"from" => "main", "to" => "ghost"}])

    assert {:ok, saved} =
             act(ctx, workflow, :save_draft, %{draft: Map.put(broken, "limits", %{"level" => 3})})

    assert saved.draft == Map.put(broken, "limits", %{"level" => workflow.level})
    assert saved.name == "Renamed"
    assert saved.level == workflow.level
    assert [%{"pipe" => 1, "message" => message}] = saved.draft_problems
    assert message =~ "group"
  end

  test "publishing refuses a draft that does not build, and makes nothing", ctx do
    {:ok, workflow} = create(ctx, %{name: "Digest"})
    assert {:error, error} = act(ctx, workflow, :publish, %{note: "first"})
    assert Exception.message(error) =~ "step"
    assert versions(ctx, workflow) == []
  end

  test "a draft with keys a workflow does not have is refused in plain words", ctx do
    old_shape =
      good_draft()
      |> Map.put("edges", [])
      |> put_in(["steps", Access.at(0), "position"], %{"x" => 0, "y" => 0})

    {:ok, workflow} = create(ctx, %{draft: old_shape})
    messages = Enum.map(workflow.draft_problems, & &1["message"])

    assert messages != []
    refute Enum.any?(messages, &(&1 =~ "Unauthorized"))
    assert Enum.any?(messages, &(&1 =~ "edges"))

    assert {:error, error} = act(ctx, workflow, :publish, %{note: "first"})
    refute Exception.message(error) =~ "Unauthorized"
    assert Exception.message(error) =~ "edges"
  end

  test "a required field left empty is named in plain words", ctx do
    draft = Map.put(good_draft(), "triggers", [%{"type" => "schedule", "settings" => %{}}])
    {:ok, workflow} = create(ctx, %{draft: draft})

    assert [%{"message" => message}] = workflow.draft_problems
    refute message =~ "Please submit required fields"
    assert message =~ "Cron"
  end

  test "a group's problem is refused with the group's name, not its key", ctx do
    draft =
      put_in(good_draft(), ["groups", Access.at(0)], %{
        "key" => "main",
        "name" => "Outer stage",
        "rules" => %{"retry" => %{"then" => "nobody.knows"}}
      })

    {:ok, workflow} = create(ctx, %{draft: draft})

    assert {:error, error} = act(ctx, workflow, :publish, %{})
    assert unmarked(Exception.message(error)) =~ "Group Outer stage:"
    refute unmarked(Exception.message(error)) =~ "Group main:"
  end

  test "publishing makes numbered versions with counts, and a draft becomes active", ctx do
    {:ok, workflow} = create(ctx, %{draft: good_draft()})

    assert {:ok, published} = act(ctx, workflow, :publish, %{note: "First"})
    assert published.state == :active

    assert [%Version{number: 1, note: "First", step_count: 2, tool_count: 1} = v1] =
             versions(ctx, workflow)

    assert published.live_version_id == v1.id
    assert v1.published_by_id == ctx.publisher.id

    changed = put_in(good_draft(), ["steps", Access.at(0), "name"], "Fetch it")
    {:ok, saved} = act(ctx, published, :save_draft, %{draft: changed})
    {:ok, again} = act(ctx, saved, :publish, %{})

    assert [%Version{number: 1}, %Version{number: 2} = v2] = versions(ctx, workflow)
    assert again.live_version_id == v2.id
  end

  test "each publish is a telemetry span with its outcome", ctx do
    ref =
      watch_telemetry([[:mishka_cms, :automation_publish, :stop]])

    {:ok, broken} = create(ctx, %{name: "Broken"})
    {:error, _} = act(ctx, broken, :publish)
    {:ok, workflow} = create(ctx, %{draft: good_draft()})
    {:ok, _} = act(ctx, workflow, :publish)

    broken_id = broken.id
    workflow_id = workflow.id

    assert_received {[:mishka_cms, :automation_publish, :stop], ^ref, _,
                     %{workflow_id: ^broken_id, outcome: :refused, source: :draft}}

    assert_received {[:mishka_cms, :automation_publish, :stop], ^ref, _,
                     %{workflow_id: ^workflow_id, outcome: :published}}
  end

  test "every change is broadcast in gervaz's realtime shape and for the workflow", ctx do
    endpoint = Application.fetch_env!(:mishka_cms_core, :endpoint)
    site_topic = "automation:workflow:#{ctx.site.id}:created"
    endpoint.subscribe(site_topic)
    endpoint.subscribe("automation:workflow:created")
    endpoint.subscribe("automation:workflow:#{ctx.site.id}:updated")

    {:ok, workflow} = create(ctx, %{draft: good_draft()})

    assert_receive %Phoenix.Socket.Broadcast{
      topic: ^site_topic,
      payload: %Ash.Notifier.Notification{data: %{id: id}}
    }

    assert id == workflow.id
    assert_receive %Phoenix.Socket.Broadcast{topic: "automation:workflow:created"}

    endpoint.subscribe("automation:workflow:#{workflow.id}")
    endpoint.subscribe("automation:version:#{workflow.id}:published")
    {:ok, _} = act(ctx, workflow, :publish, %{})

    one = "automation:workflow:#{workflow.id}"
    updated = "automation:workflow:#{ctx.site.id}:updated"
    assert_receive %Phoenix.Socket.Broadcast{topic: ^one, event: "publish"}
    assert_receive %Phoenix.Socket.Broadcast{topic: ^updated, event: "publish"}

    assert_receive %Phoenix.Socket.Broadcast{
      event: "create",
      payload: %{data: %Version{number: 1}}
    }
  end

  test "restoring publishes an old version again as a new one", ctx do
    {:ok, workflow} = create(ctx, %{draft: good_draft("One")})
    {:ok, workflow} = act(ctx, workflow, :publish, %{})
    [v1] = versions(ctx, workflow)
    {:ok, workflow} = act(ctx, workflow, :save_draft, %{draft: good_draft("Two")})
    {:ok, workflow} = act(ctx, workflow, :publish, %{})

    assert {:ok, restored} = act(ctx, workflow, :restore, %{version_id: v1.id})
    assert [_, _, %Version{number: 3, note: note} = v3] = versions(ctx, workflow)
    assert note =~ "1"
    assert v3.definition == v1.definition
    assert restored.live_version_id == v3.id
    assert restored.name == "One"
  end

  test "publishing keeps the groups and pipes on the version, and the draft gets them back",
       ctx do
    draft =
      good_draft()
      |> Map.put("groups", [
        %{"key" => "main", "name" => "Main"},
        %{"key" => "share", "name" => "Share", "mode" => "together"}
      ])
      |> Map.update!("steps", &(&1 ++ [Map.merge(hd(&1), %{"id" => "post", "group" => "share"})]))
      |> Map.put("pipes", [%{"from" => "main", "to" => "share", "on" => "approved"}])

    {:ok, workflow} = create(ctx, %{draft: draft})
    {:ok, published} = act(ctx, workflow, :publish, %{})

    assert [%Version{definition: stored, step_count: 3}] = versions(ctx, workflow)
    assert [%{"key" => "main"}, %{"key" => "share", "mode" => "together"}] = stored["groups"]
    assert [%{"from" => "main", "to" => "share", "on" => "approved"}] = stored["pipes"]
    assert Enum.any?(stored["steps"], &(&1["id"] == "share__join"))

    assert Enum.map(published.draft["steps"], & &1["id"]) == ["fetch", "ask", "post"]
    assert length(published.draft["groups"]) == 2
    assert published.draft_problems == []
  end

  test "restoring refuses another workflow's version", ctx do
    {:ok, first} = create(ctx, %{draft: good_draft()})
    {:ok, first} = act(ctx, first, :publish, %{})
    [version] = versions(ctx, first)
    {:ok, second} = create(ctx, %{draft: good_draft()})

    assert {:error, _} = act(ctx, second, :restore, %{version_id: version.id})
  end

  test "one brought back is paused by who brought it back, unless it was paused before", ctx do
    {:ok, workflow} = create(ctx, %{draft: good_draft()})
    {:ok, live} = act(ctx, workflow, :publish, %{})
    {:ok, archived} = act(ctx, live, :archive)

    assert {:ok, back} = act(ctx, archived, :unarchive, %{}, ctx.admin)
    assert back.paused_by_id == ctx.admin.id and back.paused_at
    assert back.paused_reason == "It was brought back from the archive."

    {:ok, active} = act(ctx, back, :resume)
    {:ok, paused} = act(ctx, active, :pause, %{reason: "Too noisy"})
    {:ok, archived} = act(ctx, paused, :archive)

    assert {:ok, back} = act(ctx, archived, :unarchive, %{}, ctx.admin)
    assert %{paused_reason: "Too noisy", paused_at: at, paused_by_id: by} = back
    assert {at, by} == {paused.paused_at, ctx.publisher.id}
  end

  test "pause, resume, archive, unarchive and delete follow the states", ctx do
    {:ok, workflow} = create(ctx, %{draft: good_draft()})
    assert {:error, _} = act(ctx, workflow, :pause, %{reason: "x"})

    {:ok, workflow} = act(ctx, workflow, :publish, %{})
    assert {:ok, paused} = act(ctx, workflow, :pause, %{reason: "  Too   noisy "})
    assert paused.state == :paused
    assert paused.paused_reason == "Too noisy"
    assert paused.paused_by_id == ctx.publisher.id

    {:ok, still_paused} = act(ctx, paused, :publish, %{})
    assert still_paused.state == :paused

    assert {:ok, active} = act(ctx, still_paused, :resume)
    assert active.state == :active and is_nil(active.paused_reason)

    assert {:error, _} = act(ctx, active, :archive, %{reason: String.duplicate("x", 501)})
    assert {:ok, archived} = act(ctx, active, :archive, %{reason: "Done"})
    assert archived.state == :archived and archived.archived_at
    assert {:error, _} = act(ctx, archived, :save_draft, %{draft: good_draft()})

    assert {:ok, back} = act(ctx, archived, :unarchive)
    assert back.state == :paused and is_nil(back.archived_at)

    {:ok, archived} = act(ctx, back, :archive)

    assert :ok =
             MishkaAutomation.destroy_workflow(archived,
               actor: ctx.publisher,
               tenant: ctx.site.id
             )

    assert versions(ctx, workflow) == []
  end

  describe "states (AshStateMachine)" do
    test "a refused move says why in a sentence and changes nothing, for a site person and a master",
         ctx do
      {:ok, draft} = create(ctx, %{draft: good_draft()})

      for actor <- [ctx.publisher, ctx.master] do
        assert {:error, error} = MishkaAutomation.Scope.update(draft, :pause, %{}, actor)

        assert unmarked(MishkaAutomation.Workflow.States.message(error)) ==
                 "It is a draft, so it can't be paused."
      end

      {:ok, archived} = act(ctx, draft, :archive)

      for actor <- [ctx.publisher, ctx.master] do
        assert {:error, error} = MishkaAutomation.Scope.update(archived, :publish, %{}, actor)

        assert unmarked(MishkaAutomation.Workflow.States.message(error)) ==
                 "It is archived, so it can't be published. Bring it back first."

        assert {:error, error} = MishkaAutomation.Scope.archive(archived, %{}, actor)

        assert unmarked(MishkaAutomation.Workflow.States.message(error)) ==
                 "It is archived already. Nothing was changed."

        assert {:error, error} = MishkaAutomation.Scope.update(archived, :resume, %{}, actor)
        assert unmarked(MishkaAutomation.Workflow.States.message(error)) =~ "can't be resumed"
      end

      assert versions(ctx, draft) == []
      assert {:error, error} = act(ctx, archived, :save_draft, %{draft: good_draft()})
      assert unmarked(MishkaAutomation.Workflow.States.message(error)) =~ "Bring it back first."
    end

    test "a move another tab made since the workflow was read changes nothing, for a site person and a master",
         ctx do
      for actor <- [ctx.publisher, ctx.master] do
        {:ok, draft} = create(ctx, %{draft: good_draft()})
        {:ok, live} = act(ctx, draft, :publish, %{})

        paused = moved_once(ctx, live, :pause, %{reason: "First"}, actor)
        assert paused.paused_reason == "First"

        archived = moved_once(ctx, paused, :archive, %{reason: "First"}, actor)
        assert archived.archived_reason == "First"

        back = moved_once(ctx, archived, :unarchive, %{}, actor)
        assert {back.state, back.paused_reason} == {:paused, "First"}

        assert moved_once(ctx, back, :resume, %{}, actor).state == :active
      end
    end

    test "a master moves a site's workflow through every state with the master actions", ctx do
      {:ok, workflow} = create(ctx, %{draft: good_draft()})
      move = &moved(&1, &2, %{}, ctx.master)

      assert {:ok, %{state: :active} = live} = move.(workflow, :publish)
      assert {:ok, %{state: :paused} = paused} = move.(live, :pause)
      assert {:ok, %{state: :active} = live} = move.(paused, :resume)
      assert {:ok, %{state: :archived} = archived} = move.(live, :archive)
      assert {:ok, %{state: :paused, site_id: site_id}} = move.(archived, :unarchive)
      assert site_id == ctx.site.id
    end

    test "a person of another site moves nothing on this site", ctx do
      {:ok, workflow} = create(ctx, %{draft: good_draft()})
      {:ok, live} = act(ctx, workflow, :publish, %{})

      assert {:error, _} = MishkaAutomation.Scope.update(live, :pause, %{}, ctx.stranger)

      assert {:ok, %{state: :active}} =
               Ash.get(Workflow, live.id, actor: ctx.publisher, tenant: ctx.site.id)
    end
  end

  defp moved(workflow, :archive, input, actor),
    do: MishkaAutomation.Scope.archive(workflow, input, actor)

  defp moved(workflow, action, input, actor),
    do: MishkaAutomation.Scope.update(workflow, action, input, actor)

  # Moves `was`, then again from the same `was`, as two tabs do that both read it before.
  defp moved_once(ctx, was, action, input, actor) do
    stored = fn -> Ash.get!(Workflow, was.id, actor: ctx.publisher, tenant: ctx.site.id) end
    life = &Map.take(&1, ~w(state updated_at paused_at paused_reason paused_by_id
                            archived_at archived_reason archived_by_id)a)

    assert {:ok, _moved} = moved(was, action, input, ctx.publisher)
    first = stored.()

    again = Map.replace(input, :reason, "Again")
    assert {:error, error} = moved(was, action, again, actor)
    assert MishkaAutomation.Workflow.States.message(error) =~ "nothing was done"
    assert life.(stored.()) == life.(first)
    first
  end

  test "a draft that was never published comes back from the archive as a draft", ctx do
    {:ok, workflow} = create(ctx, %{name: "Idea"})
    {:ok, archived} = act(ctx, workflow, :archive)
    assert {:ok, %Workflow{state: :draft}} = act(ctx, archived, :unarchive)
  end

  describe "who may do what" do
    test "a user without the permission can neither make nor see one", ctx do
      assert {:error, %Ash.Error.Forbidden{}} = create(ctx, %{name: "No"}, ctx.nobody)
      {:ok, _} = create(ctx, %{name: "Yes"})
      assert {:ok, []} = MishkaAutomation.list_workflows(actor: ctx.nobody, tenant: ctx.site.id)
    end

    test "a user of another site sees nothing of this site, and cannot write into it", ctx do
      {:ok, _} = create(ctx, %{name: "Ours"})

      assert {:ok, []} =
               MishkaAutomation.list_workflows(actor: ctx.stranger, tenant: ctx.other.id)

      assert {:ok, []} = MishkaAutomation.list_workflows(actor: ctx.stranger, tenant: ctx.site.id)
      assert {:error, _refused} = create(ctx, %{name: "Theirs"}, ctx.stranger)
    end

    test "a master reads every site's workflows under that site", ctx do
      {:ok, workflow} = create(ctx, %{name: "Ours"})

      assert {:ok, [found]} =
               MishkaAutomation.list_workflows(actor: ctx.master, tenant: ctx.site.id)

      assert found.id == workflow.id
    end

    test "a master makes one on the site named through :master_create; a site user cannot", ctx do
      master_create = fn input, actor ->
        Workflow
        |> Ash.Changeset.for_create(:master_create, input, actor: actor)
        |> Ash.create()
      end

      assert {:ok, %Workflow{site_id: site_id}} =
               master_create.(
                 %{name: "Picked", project_id: ctx.project.id, site_id: ctx.site.id},
                 ctx.master
               )

      assert site_id == ctx.site.id

      assert {:error, _refused} =
               master_create.(
                 %{name: "Elsewhere", project_id: ctx.project.id, site_id: ctx.other.id},
                 ctx.publisher
               )

      assert {:error, _no_such_input} =
               create(ctx, %{name: "Elsewhere", site_id: ctx.other.id}, ctx.publisher)
    end

    test "no one makes a version except by publishing", ctx do
      {:ok, workflow} = create(ctx, %{draft: good_draft()})

      {:ok, built} = MishkaAutomation.Workflow.Draft.definition(good_draft())
      definition = MishkaAutomation.Workflow.Definition.dump(built)

      assert {:error, %Ash.Error.Forbidden{}} =
               Version
               |> Ash.Changeset.for_create(
                 :create,
                 %{workflow_id: workflow.id, number: 9, definition: definition},
                 actor: ctx.master,
                 tenant: ctx.site.id
               )
               |> Ash.create()
    end
  end
end
