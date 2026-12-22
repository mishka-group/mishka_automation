# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.NotesTest do
  @moduledoc """
  Knowledge's rows and who may read and write each (#230): the three memories a site has, a
  note's versions, its life, and the one read rule (`KnowledgeReach`) for a person of the site,
  of another site, of a project, the owner of a notebook and a master.
  """

  use MishkaAutomation.Test.Case, async: true

  import MishkaAutomation.Test.Knowledge

  require Ash.Query

  alias MishkaAutomation.{Knowledge, KnowledgeMemory, KnowledgeNote, KnowledgeNoteVersion}

  setup :automation_site

  setup %{site: site} do
    {:ok, site_memory} = Knowledge.site_memory(site.id)
    %{site_memory: site_memory}
  end

  defp titles(actor, tenant, action \\ :list) do
    KnowledgeNote
    |> Ash.Query.for_read(action, %{}, actor: actor, tenant: tenant)
    |> Ash.read!()
    |> Enum.map(& &1.title)
    |> Enum.sort()
  end

  defp memories(actor, tenant) do
    KnowledgeMemory
    |> Ash.read!(actor: actor, tenant: tenant)
    |> Enum.map(& &1.name)
    |> Enum.sort()
  end

  defp project_memory(project) do
    KnowledgeMemory
    |> Ash.Query.filter(project_id == ^project.id)
    |> Ash.read_one!(tenant: project.site_id, authorize?: false)
  end

  describe "the three memories a site has" do
    test "the Site memory is made once, however often it is asked for", ctx do
      assert ctx.site_memory.kind == :shared
      assert ctx.site_memory.origin == :site
      assert {:ok, again} = Knowledge.site_memory(ctx.site.id)
      assert again.id == ctx.site_memory.id
    end

    test "Automation's install makes the Site memory" do
      site = create_site!()
      owner = create_user_with_permissions!(["admin:dashboard:runtime:site"], site_id: site.id)
      report = MishkaAutomation.Provision.install(site.id, owner)
      refute Map.has_key?(report, :error)

      assert [%{origin: :site}] =
               Ash.read!(KnowledgeMemory, tenant: site.id, authorize?: false)
    end

    test "a project gets its memory in its own create, named after it", ctx do
      memory = project_memory(ctx.project)
      assert %{kind: :project, origin: :project, name: name} = memory
      assert name == ctx.project.name
      assert memory.writer_roles == [:editor, :publisher]
    end

    test "a person's first personal note makes their notebook; the next one uses it", ctx do
      person = reader(ctx.site, permissions: ["admin:dashboard:automation:knowledge:write"])
      first = note!(nil, title: "Mine", text: "My own words.", actor: person)
      second = note!(nil, title: "Mine too", text: "More of mine.", actor: person)

      assert first.memory_id == second.memory_id

      notebook =
        Ash.get!(KnowledgeMemory, first.memory_id, tenant: ctx.site.id, authorize?: false)

      assert %{kind: :personal, origin: :person} = notebook
      assert notebook.owner_id == person.id
    end
  end

  describe "who reads" do
    test "another site's user reads nothing and writes nothing", ctx do
      note!(ctx.site_memory, title: "Refunds", text: "Within 14 days.", actor: ctx.admin)

      other = create_site!()

      stranger =
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)

      assert titles(stranger, other.id) == []
      assert memories(stranger, other.id) == []

      assert {:error, %Ash.Error.Forbidden{}} =
               KnowledgeNote
               |> Ash.Query.for_read(:list, %{}, actor: stranger, tenant: ctx.site.id)
               |> Ash.read()

      assert {:error, _refused} =
               KnowledgeNote
               |> Ash.Changeset.for_create(
                 :add,
                 %{memory_id: ctx.site_memory.id, title: "Theirs", text: "Not here."},
                 actor: stranger,
                 tenant: ctx.site.id
               )
               |> Ash.create()

      assert {:error, _refused} =
               KnowledgeNote
               |> Ash.Changeset.for_create(
                 :add,
                 %{memory_id: ctx.site_memory.id, title: "Theirs", text: "Not here."},
                 actor: stranger,
                 tenant: other.id
               )
               |> Ash.create()
    end

    test "a project's memory and notes are read by its people only", ctx do
      memory = project_memory(ctx.project)
      note!(memory, title: "Ops runbook", scope: :project, text: "Restart.", actor: ctx.admin)
      note!(ctx.site_memory, title: "For everyone", text: "Hello.", actor: ctx.admin)

      member = reader(ctx.site, project: ctx.project, role: :viewer)
      outsider = reader(ctx.site)

      assert titles(member, ctx.site.id) == ["For everyone", "Ops runbook"]
      assert titles(outsider, ctx.site.id) == ["For everyone"]
      assert ctx.project.name in memories(member, ctx.site.id)
      refute ctx.project.name in memories(outsider, ctx.site.id)

      [runbook] =
        Ash.read!(KnowledgeNote, actor: member, tenant: ctx.site.id)
        |> Enum.filter(&(&1.scope == :project))

      assert [%{number: 1}] =
               MishkaAutomation.note_versions!(runbook.id, actor: member, tenant: ctx.site.id)

      assert [] =
               MishkaAutomation.note_versions!(runbook.id, actor: outsider, tenant: ctx.site.id)
    end

    test "a note of a project, a workflow or a run in the Site memory is its project's", ctx do
      workflow =
        create_workflow!(project_id: ctx.project.id, actor: ctx.admin, tenant: ctx.site.id)

      note =
        note!(ctx.site_memory,
          title: "About this workflow",
          scope: :workflow,
          workflow_id: workflow.id,
          text: "It sends the invoices.",
          actor: ctx.admin
        )

      assert note.project_id == ctx.project.id

      assert titles(reader(ctx.site, project: ctx.project), ctx.site.id) == [
               "About this workflow"
             ]

      assert titles(reader(ctx.site), ctx.site.id) == []
    end

    test "a personal memory and a personal note are read by their owner alone, a master too",
         ctx do
      owner = reader(ctx.site, permissions: ["admin:dashboard:automation:knowledge:write"])
      note!(nil, title: "Mine", text: "Only mine.", actor: owner)

      note!(ctx.site_memory,
        title: "A personal note in the Site memory",
        scope: :personal,
        text: "Mine as well.",
        actor: owner
      )

      master = create_user_with_permissions!(["*"], site_id: nil)

      assert titles(owner, ctx.site.id) == ["A personal note in the Site memory", "Mine"]
      assert titles(ctx.admin, ctx.site.id) == []
      assert titles(master, ctx.site.id) == []
      assert "My notebook" in memories(owner, ctx.site.id)
      refute "My notebook" in memories(ctx.admin, ctx.site.id)
      refute "My notebook" in memories(master, ctx.site.id)
    end

    test "a master reads through the site they name and writes through the twins", ctx do
      master = create_user_with_permissions!(["*"], site_id: nil)

      note =
        note!(ctx.site_memory,
          title: "From a master",
          text: "Written for this site.",
          actor: master
        )

      assert note.site_id == ctx.site.id
      assert titles(master, ctx.site.id) == ["From a master"]

      edited =
        note
        |> Ash.Resource.put_metadata(:tenant, nil)
        |> Ash.Changeset.for_update(:master_edit, %{text: "Changed by a master."}, actor: master)
        |> Ash.update!()

      assert edited.version_number == 2

      assert {:error, _refused} =
               note
               |> Ash.Changeset.for_update(:edit, %{text: "Not through the twin."},
                 actor: ctx.admin,
                 tenant: create_site!().id
               )
               |> Ash.update()
    end
  end

  describe "who writes" do
    test "a runner without the memory's role cannot add; an editor can", ctx do
      memory = project_memory(ctx.project)
      perms = ["admin:dashboard:automation:knowledge:write"]
      runner = reader(ctx.site, project: ctx.project, role: :runner, permissions: perms)
      editor = reader(ctx.site, project: ctx.project, role: :editor, permissions: perms)

      assert {:error, %Ash.Error.Forbidden{}} =
               KnowledgeNote
               |> Ash.Changeset.for_create(
                 :add,
                 %{memory_id: memory.id, title: "Runner", scope: :project, text: "No."},
                 actor: runner,
                 tenant: ctx.site.id
               )
               |> Ash.create()

      assert %{title: "Editor"} =
               note!(memory, title: "Editor", scope: :project, text: "Yes.", actor: editor)
    end

    test "a reader who may not write cannot add even to the Site memory", ctx do
      assert {:error, %Ash.Error.Forbidden{}} =
               KnowledgeNote
               |> Ash.Changeset.for_create(
                 :add,
                 %{memory_id: ctx.site_memory.id, title: "Reader", text: "No."},
                 actor: reader(ctx.site),
                 tenant: ctx.site.id
               )
               |> Ash.create()
    end

    test "a note names the ids its scope needs, and no other", ctx do
      assert {:error, %Ash.Error.Invalid{} = error} =
               KnowledgeNote
               |> Ash.Changeset.for_create(
                 :add,
                 %{memory_id: ctx.site_memory.id, title: "A step", scope: :step, text: "x"},
                 actor: ctx.admin,
                 tenant: ctx.site.id
               )
               |> Ash.create()

      assert Enum.map(error.errors, & &1.field) |> Enum.sort() == [:run_id, :step_id]

      note =
        note!(ctx.site_memory,
          title: "Site wide",
          project_id: ctx.project.id,
          text: "For everyone.",
          actor: ctx.admin
        )

      assert note.project_id == nil
    end
  end

  describe "versions" do
    test "an edit keeps a new version and the old one stays readable, marked old", ctx do
      note = note!(ctx.site_memory, title: "Refunds", text: "Within 14 days.", actor: ctx.admin)
      assert note.version_number == 1

      edited =
        MishkaAutomation.edit_note!(note, %{text: "Within 30 days.", what_changed: "Longer"},
          actor: ctx.admin
        )

      assert edited.version_number == 2

      versions =
        MishkaAutomation.note_versions!(note.id,
          actor: reader(ctx.site),
          tenant: ctx.site.id,
          load: [:old]
        )

      assert [
               %{number: 2, text: "Within 30 days.", what_changed: "Longer", old: false},
               %{number: 1, text: "Within 14 days.", old: true}
             ] = versions

      assert Enum.all?(versions, &(&1.by_id == ctx.admin.id))
    end

    test "a version is written only by its note's add and edit", ctx do
      note = note!(ctx.site_memory, title: "Refunds", text: "Within 14 days.", actor: ctx.admin)

      assert {:error, %Ash.Error.Forbidden{}} =
               KnowledgeNoteVersion
               |> Ash.Changeset.for_create(
                 :write,
                 %{number: 9, text: "Sneaked in."},
                 actor: ctx.admin,
                 tenant: ctx.site.id
               )
               |> Ash.Changeset.force_change_attribute(:note_id, note.id)
               |> Ash.create()
    end
  end

  describe "its life" do
    test "an archived note leaves every list, and the trigger deletes it with its versions after 90 days",
         ctx do
      note = note!(ctx.site_memory, title: "Old news", text: "Gone soon.", actor: ctx.admin)
      :ok = MishkaAutomation.archive_note!(note, actor: ctx.admin)

      assert titles(ctx.admin, ctx.site.id) == []

      archived =
        KnowledgeNote
        |> Ash.Query.for_read(:engine_read, %{}, tenant: ctx.site.id, authorize?: false)
        |> Ash.read_one!()

      assert archived.state == :archived
      Ash.Seed.update!(archived, %{archived_at: DateTime.add(DateTime.utc_now(), -91, :day)})

      AshOban.Test.schedule_and_run_triggers({KnowledgeNote, :purge})

      assert [] =
               KnowledgeNote
               |> Ash.Query.for_read(:engine_read, %{}, tenant: ctx.site.id, authorize?: false)
               |> Ash.read!()

      assert [] = Ash.read!(KnowledgeNoteVersion, tenant: ctx.site.id, authorize?: false)
    end

    test "a step another tab took since the note was read changes nothing", ctx do
      note!(ctx.site_memory, title: "Old news", text: "Gone soon.", actor: ctx.admin)
      opts = [actor: ctx.admin, tenant: ctx.site.id]

      stored = fn ->
        KnowledgeNote
        |> Ash.Query.for_read(:engine_read, %{}, tenant: ctx.site.id, authorize?: false)
        |> Ash.read_one!()
      end

      once = fn was, step ->
        assert {:ok, _done} = step.(was, "First")
        first = stored.()
        assert {:error, %{errors: [%Ash.Error.Changes.StaleRecord{}]}} = step.(was, "Again")

        assert Map.take(stored.(), [:state, :archived_at, :old_reason, :history]) ==
                 Map.take(first, [:state, :archived_at, :old_reason, :history])

        first
      end

      update = fn action, input ->
        &(&1
          |> Ash.Changeset.for_update(action, input.(&2), opts)
          |> Ash.update())
      end

      archive =
        &(&1
          |> Ash.Changeset.for_destroy(:archive, %{why: &2}, opts)
          |> Ash.destroy(return_destroyed?: true))

      old = once.(stored.(), update.(:make_old, &%{why: &1}))
      assert old.old_reason == "First"

      archived = once.(old, archive)
      assert List.last(archived.history)["why"] == "First"

      assert once.(archived, update.(:bring_back, fn _why -> %{} end)).state == :old
    end

    test "an archived note's versions stay readable by its readers alone, each marked old or not",
         ctx do
      memory = project_memory(ctx.project)

      note =
        note!(memory, title: "Ops runbook", scope: :project, text: "Restart.", actor: ctx.admin)

      :ok = MishkaAutomation.archive_note!(note, actor: ctx.admin)
      member = reader(ctx.site, project: ctx.project, role: :viewer)

      for person <- [ctx.admin, member] do
        assert [%{number: 1, old: false}] =
                 MishkaAutomation.note_versions!(note.id,
                   actor: person,
                   tenant: ctx.site.id,
                   load: [:old]
                 )
      end

      assert [] =
               MishkaAutomation.note_versions!(note.id,
                 actor: reader(ctx.site),
                 tenant: ctx.site.id
               )
    end

    test "a note goes old at its end date, and an edit makes it fresh again", ctx do
      note =
        note!(ctx.site_memory,
          title: "Winter prices",
          text: "Ten off.",
          ends_at: DateTime.add(DateTime.utc_now(), -1, :minute),
          actor: ctx.admin
        )

      AshOban.Test.schedule_and_run_triggers({KnowledgeNote, :mark_old})

      old = Ash.get!(KnowledgeNote, note.id, actor: ctx.admin, tenant: ctx.site.id)
      assert old.state == :old

      fresh =
        MishkaAutomation.edit_note!(old, %{text: "Twenty off.", ends_at: nil}, actor: ctx.admin)

      assert fresh.state == :fresh
    end
  end
end
