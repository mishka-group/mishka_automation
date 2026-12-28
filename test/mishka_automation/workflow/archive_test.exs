# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Workflow.ArchiveTest do
  @moduledoc """
  An archive of a workflow is AshArchival's soft destroy (ADR 0058): the row stays with its state, its
  time, its reason and who; the reads a list is made of leave it out, those a run, a card and a person
  read through keep it; and a delete stays a real one. What an archive does to its runs is
  `MishkaAutomation.Workflow.ArchivedTest`'s.
  """
  # A page and its database connection are shared with the test.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  require Ash.Query

  alias Ash.Resource.Info
  alias MishkaAutomation.{ProjectMember, Repo, Run, Scope, Trigger, Version, Workflow}
  alias MishkaAutomation.Workflow.PutBack

  @path "/admin/dashboard/automation/workflows"

  setup :serve_localhost!

  setup :automation_site

  setup ctx do
    {:ok, opts: [actor: ctx.admin, tenant: ctx.site.id]}
  end

  defp live!(ctx, name) do
    published_workflow!(
      %{name: name, project_id: ctx.project.id, draft: trigger_draft(%{"type" => "manual"})},
      ctx.opts
    )
  end

  defp kept?(%{id: id}) do
    %{rows: [[count]]} =
      Repo.query!("SELECT count(*) FROM mishka_automation_workflows WHERE id = $1", [
        Ecto.UUID.dump!(id)
      ])

    count == 1
  end

  defp names(read, opts, args \\ %{}) do
    Workflow
    |> Ash.Query.for_read(read, args, opts)
    |> Ash.read!(page: false)
    |> Enum.map(&to_string(&1.name))
    |> Enum.sort()
  end

  describe "which removals keep the row" do
    test "only the two archives, every other destroy of a workflow is a real one" do
      soft =
        for %{type: :destroy} = action <- Info.actions(Workflow), do: {action.name, action.soft?}

      assert Enum.sort(soft) == [
               archive: true,
               destroy: false,
               drop_template_try: false,
               master_archive: true,
               master_destroy: false,
               master_drop_template_try: false,
               sweep_template_try: false
             ],
             "A new destroy of a workflow archives it, unless it is in exclude_destroy_actions of " <>
               "the archive block. Name it there if it deletes, and say here which it is."
    end

    test "an archive keeps it and a delete does not, for a site's admin and a master", ctx do
      for person <- [ctx.admin, create_user_with_permissions!(["*"])] do
        assert {:ok, %{state: :archived} = archived} =
                 ctx |> live!("Old") |> Scope.archive(%{reason: "Replaced"}, person)

        assert kept?(archived)
        assert :ok = Scope.destroy(archived, :destroy, person)
        refute kept?(archived)
      end
    end
  end

  describe "what an archive writes" do
    test "its state, its time, who, the state it had and the reason, trimmed as every text is",
         ctx do
      archived =
        MishkaAutomation.archive_workflow!(live!(ctx, "Old"), %{reason: "  Old   one "}, ctx.opts)

      assert %{state: :archived, archived_from: :active, archived_reason: "Old one"} = archived
      assert %DateTime{} = archived.archived_at
      assert archived.archived_by_id == ctx.admin.id
      assert DateTime.compare(archived.updated_at, live!(ctx, "New").inserted_at) == :lt

      back = MishkaAutomation.unarchive_workflow!(archived, ctx.opts)
      assert %{state: :paused, archived_at: nil, archived_reason: nil} = back
    end

    test "the database refuses the state without its time, and the time without the state", ctx do
      workflow = live!(ctx, "Old")

      for half <- [%{state: :archived}, %{archived_at: DateTime.utc_now()}] do
        assert_raise Ash.Error.Invalid, ~r/must be set exactly while it is archived/, fn ->
          Ash.Seed.update!(workflow, half)
        end
      end
    end
  end

  describe "who still reads it" do
    setup ctx do
      kept = live!(ctx, "Kept")
      old = live!(ctx, "Old")
      run = start_run!(%{workflow_id: old.id}, ctx.opts)
      MishkaAutomation.archive_workflow!(old, %{reason: "Replaced"}, ctx.opts)
      {:ok, kept: kept, old: old, run: run}
    end

    test "every list leaves it out and the archived ones have a read of their own", ctx do
      master = create_user_with_permissions!(["*"])

      for read <- [:list, :lanes], do: assert(names(read, ctx.opts) == ["Kept"])
      assert names(:archived, ctx.opts) == ["Old"]

      mine = &(&1 -- (&1 -- ["Kept", "Old"]))
      assert mine.(names(:master_list, actor: master)) == ["Kept"]
      assert mine.(names(:master_archived, actor: master)) == ["Old"]
      assert_raise Ash.Error.Invalid, fn -> names(:master_archived, actor: ctx.admin) end

      # What holds a step type, a plugin and the rest.
      assert names(:holding_step_type, ctx.opts, %{key: "delay"}) == ["Kept"]
    end

    test "a read that is not named in the archive block is one of these", _ctx do
      excluded = AshArchival.Resource.Info.archive_exclude_read_actions!(Workflow)

      assert Enum.sort(excluded) ==
               [:archived, :engine_read, :master_archived, :pick, :read, :read_any]
    end

    test "a viewer of its project reads it, its run, its versions and its triggers", ctx do
      viewer =
        create_user_with_permissions!(["admin:dashboard:automation:workflow"],
          site_id: ctx.site.id
        )

      ProjectMember
      |> Ash.Changeset.for_create(
        :add,
        %{project_id: ctx.project.id, user_id: viewer.id, role: :viewer},
        ctx.opts
      )
      |> Ash.create!()

      as = [actor: viewer, tenant: ctx.site.id]
      assert %{state: :archived} = Ash.get!(Workflow, ctx.old.id, as)
      assert %{workflow: %{name: name}} = Ash.get!(Run, ctx.run.id, [load: :workflow] ++ as)
      assert to_string(name) == "Old"
      assert [_version] = Version |> Ash.Query.filter(workflow_id == ^ctx.old.id) |> Ash.read!(as)
      assert [_start] = Trigger |> Ash.Query.filter(workflow_id == ^ctx.old.id) |> Ash.read!(as)

      project = Ash.load!(ctx.project, [:workflow_count, :active_workflow_count], ctx.opts)
      assert {project.workflow_count, project.active_workflow_count} == {2, 1}
    end
  end

  # The numbers are those of the update it was before.
  test "it costs no query more than it did: the list, the archive, its Undo and a restore", ctx do
    workflow = live!(ctx, "Old")

    asked = fn expected, fun ->
      {result, tables} = queries(fun)
      assert length(tables) <= expected, "It made #{length(tables)}: #{inspect(tables)}"
      result
    end

    asked.(1, fn -> names(:list, ctx.opts) end)
    asked.(14, fn -> names(:lanes, ctx.opts) end)
    archive = &MishkaAutomation.archive_workflow!(&1, %{reason: "Old"}, ctx.opts)

    archived = asked.(10, fn -> archive.(workflow) end)
    assert asked.(0, fn -> Scope.archive(archived, %{}, ctx.admin) end) |> elem(0) == :error
    back = asked.(7, fn -> MishkaAutomation.unarchive_workflow!(archived, ctx.opts) end)
    archived = archive.(back)
    asked.(7, fn -> PutBack.put_back(archived, ctx.admin) end)
  end

  describe "on the open pages" do
    test "an archive made elsewhere leaves the list, moves the number on Archived and is in there; a restore the other way",
         ctx do
      [old, _kept] = for name <- ["Old", "Kept"], do: live!(ctx, name)
      conn = log_in(build_conn_for_host(), ctx.admin)
      [active, shelf] = for path <- [@path, @path <> "?scope=archived"], do: opened(conn, path)
      row = ~s([data-testid=workflow-row] [href$="#{old.id}"])
      shelved = ~s([data-testid=archived-name][href$="#{old.id}"])

      assert has_element?(active, row)
      refute has_element?(shelf, shelved)

      archived = MishkaAutomation.archive_workflow!(old, %{reason: "Replaced"}, ctx.opts)
      settled(active)
      refute has_element?(active, row)
      assert has_element?(active, "[data-testid=workflows-scope-archived]", "1")
      assert has_element?(opened(conn, @path <> "?scope=archived"), shelved)

      shelf = opened(conn, @path <> "?scope=archived")
      MishkaAutomation.unarchive_workflow!(archived, ctx.opts)
      settled(shelf)
      refute has_element?(shelf, shelved)
    end

    test "the count on Archived follows the search and the project, and is one query", ctx do
      for name <- ["Old one", "Old two", "Other"],
          do: ctx |> live!(name) |> MishkaAutomation.archive_workflow!(%{reason: "Old"}, ctx.opts)

      conn = log_in(build_conn_for_host(), ctx.admin)
      assert has_element?(opened(conn, @path), "[data-testid=workflows-scope-archived]", "3")

      assert has_element?(
               opened(conn, @path <> "?q=old"),
               "[data-testid=workflows-scope-archived]",
               "2"
             )
    end
  end

  describe "the Archived view of the list" do
    setup ctx do
      for name <- ["Old import", "Old export"],
          do: ctx |> live!(name) |> MishkaAutomation.archive_workflow!(%{reason: "Old"}, ctx.opts)

      live!(ctx, "Still here")
      {:ok, conn: log_in(build_conn_for_host(), ctx.admin)}
    end

    test "is in the address: the switch, a reload and Back open it and leave it", ctx do
      view = opened(ctx.conn, @path <> "?q=old")
      press(view, "archived")
      assert_patch(view, @path <> "?q=old&scope=archived")
      assert shown(view) == {:archived, ["Old export", "Old import"]}
      assert shown(opened(ctx.conn, @path <> "?q=old&scope=archived")) == shown(view)

      view |> render_patch(@path <> "?q=old")
      assert shown(settled(view)) == {:active, []}

      press(view, "archived")
      press(view, "active")
      assert_patch(view, @path <> "?q=old&scope=active")
      assert shown(view) == {:active, []}

      view |> element("[data-testid=workflows-clear]") |> render_click()
      assert shown(settled(view)) == {:active, ["Still here"]}
      assert shown(opened(ctx.conn, @path <> "?scope=nothing")) == {:active, ["Still here"]}
    end

    test "holds as many as its number said, whichever state was picked before", ctx do
      view = opened(ctx.conn, @path <> "?state=paused")
      assert shown(view) == {:active, []}
      assert has_element?(view, "[data-testid=workflows-scope-archived]", "2")

      press(view, "archived")
      assert_patch(view, @path <> "?scope=archived")
      assert shown(view) == {:archived, ["Old export", "Old import"]}
      assert has_element?(view, "[data-testid=workflows-scope-archived]", "2")
    end

    test "is one of the lanes: the Board opens it as they do, and Board leaves it", ctx do
      view = opened(ctx.conn, @path <> "?view=board&scope=archived")
      assert shown(view) == {:archived, ["Old export", "Old import"]}
      refute has_element?(view, "[data-testid=workflows-board]")

      view |> element("[data-testid=workflows-view-workflow_board]") |> render_click()
      assert_patch(view, @path <> "?view=board")
      assert has_element?(settled(view), "[data-testid=workflows-board]", "Still here")

      press(view, "archived")
      assert shown(view) == {:archived, ["Old export", "Old import"]}

      press(view, "active")
      assert has_element?(view, "[data-testid=workflows-board]", "Still here")
    end

    test "hears an archive, a restore and a delete made elsewhere, by a master too", ctx do
      view = opened(ctx.conn, @path <> "?scope=archived")
      third = MishkaAutomation.archive_workflow!(live!(ctx, "Third"), %{reason: "Old"}, ctx.opts)

      assert shown(settled(view)) == {:archived, ["Old export", "Old import", "Third"]}

      MishkaAutomation.unarchive_workflow!(third, ctx.opts)
      assert shown(settled(view)) == {:archived, ["Old export", "Old import"]}

      master = create_user_with_permissions!(["*"])
      [old | _] = Ash.read!(Ash.Query.for_read(Workflow, :archived, %{}, ctx.opts), page: false)
      :ok = Scope.destroy(old, :destroy, master)
      assert {:archived, [_kept]} = shown(settled(view))
    end
  end

  defp press(view, scope) do
    view |> element("[data-testid=workflows-scope-#{scope}]") |> render_click()
    settled(view)
  end

  # Which of its two views the list draws, and the names in it.
  defp shown(view) do
    html = view |> render() |> LazyHTML.from_fragment()

    names =
      &(html |> LazyHTML.query("[data-testid=#{&1}]") |> Enum.map(fn name -> text(name) end))

    case Enum.empty?(LazyHTML.query(html, "[data-testid=workflows-archived]")) do
      true -> {:active, Enum.sort(names.("workflow-name"))}
      false -> {:archived, Enum.sort(names.("archived-name"))}
    end
  end

  defp text(name), do: name |> LazyHTML.text() |> unmarked() |> String.trim()

  defp opened(conn, path) do
    {:ok, view, _html} = live(conn, path)
    settled(view)
  end
end
