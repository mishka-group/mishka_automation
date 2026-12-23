# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.NoteMoveTest do
  @moduledoc """
  What a person does to a note besides editing it (#234): mark it old and fresh again, archive it
  with a reason and bring it back, and move it to another memory, never a wider one. Each one
  writes a line of the note's history and puts its pieces in or out of search.
  """

  use MishkaAutomation.Test.Case, async: true

  import MishkaAutomation.Test.Knowledge

  require Ash.Query

  alias MishkaAutomation.{Knowledge, KnowledgeNote}
  alias MishkaAutomation.Knowledge.NoteMove

  doctest NoteMove

  setup :automation_site

  setup %{site: site} do
    {:ok, site_memory} = Knowledge.site_memory(site.id)
    %{site_memory: site_memory}
  end

  defp life(note, action, input, actor) do
    note
    |> Ash.Changeset.for_update(action, input, actor: actor, tenant: note.site_id)
    |> Ash.update()
  end

  defp archive(note, why, actor) do
    note
    |> Ash.Changeset.for_destroy(:archive, %{why: why}, actor: actor, tenant: note.site_id)
    |> Ash.destroy(return_destroyed?: true)
  end

  defp archived(note, actor) do
    KnowledgeNote
    |> Ash.Query.for_read(:with_archived, %{id: note.id}, actor: actor, tenant: note.site_id)
    |> Ash.read_one!()
  end

  defp steps(note), do: Enum.map(note.history, & &1["what"])

  test "Mark it old takes the note out of search with its reason; Mark it fresh brings it back",
       ctx do
    note =
      note!(ctx.site_memory,
        title: "Winter prices",
        text: "Ten off every plan.",
        actor: ctx.admin
      )

    index!(ctx.site)
    ctx.admin |> search("winter prices", site_id: ctx.site.id) |> assert_found(note)

    {:ok, old} = life(note, :make_old, %{why: "The prices changed"}, ctx.admin)
    assert {old.state, old.old_reason} == {:old, "The prices changed"}
    ctx.admin |> search("winter prices", site_id: ctx.site.id) |> refute_found(note)

    {:ok, fresh} = life(old, :make_fresh, %{}, ctx.admin)
    assert {fresh.state, fresh.old_reason} == {:fresh, nil}
    index!(ctx.site)
    ctx.admin |> search("winter prices", site_id: ctx.site.id) |> assert_found(note)
    assert steps(fresh) == ["old", "fresh"]
  end

  test "a note nobody approved waits again after it was old, marked fresh or edited", ctx do
    note =
      note!(ctx.site_memory, title: "Held", text: "Mail ada@example.com.", actor: ctx.admin)
      |> Ash.Changeset.for_update(
        :reach,
        %{state: :needs_approval},
        tenant: ctx.site.id,
        authorize?: false
      )
      |> Ash.Changeset.force_change_attribute(:held_reason, "It holds an address.")
      |> Ash.update!()

    {:ok, old} = life(note, :make_old, %{why: "Not now"}, ctx.admin)

    {:ok, marked} = life(old, :make_fresh, %{}, ctx.admin)
    assert {marked.state, marked.held_reason} == {:needs_approval, "It holds an address."}

    {:ok, old} = life(marked, :make_old, %{why: "Not now"}, ctx.admin)
    {:ok, edited} = life(old, :edit, %{text: "Write to the desk."}, ctx.admin)
    assert edited.state == :needs_approval

    index!(ctx.site)
    ctx.admin |> search("held desk", site_id: ctx.site.id) |> refute_found(note)
  end

  test "Archive keeps its reason, and Bring it back returns the note in the state it had", ctx do
    note =
      note!(ctx.site_memory, title: "Old rule", text: "Comments wait a day.", actor: ctx.admin)

    {:ok, old} = life(note, :make_old, %{why: "Replaced"}, ctx.admin)

    {:ok, _gone} = archive(old, "It was saved by mistake", ctx.admin)
    assert [] = MishkaAutomation.list_notes!(actor: ctx.admin, tenant: ctx.site.id)

    gone = archived(note, ctx.admin)
    assert gone.state == :archived
    assert %{"what" => "archived", "why" => "It was saved by mistake"} = List.last(gone.history)

    {:ok, back} = life(gone, :bring_back, %{}, ctx.admin)
    assert {back.state, back.old_reason} == {:old, "Replaced"}
    assert is_nil(back.archived_at)
  end

  test "Bring it back is refused for a note that is not archived", ctx do
    note = note!(ctx.site_memory, title: "Here", text: "Still here.", actor: ctx.admin)
    assert {:error, %Ash.Error.Invalid{}} = life(note, :bring_back, %{}, ctx.admin)
  end

  test "a note moves to a narrower memory; a wider one asks a person and the note stays", ctx do
    project_memory = project_memory(ctx)
    note = note!(project_memory, title: "Tone", text: "Short sentences.", actor: ctx.admin)

    assert {:ok, stayed} =
             life(note, :move, %{memory_id: ctx.site_memory.id, why: "For all"}, ctx.admin)

    assert stayed.memory_id == project_memory.id and stayed.history == []

    assert [%{state: :open, origin: :moved, to_scope: :site, why: "For all"} = request] =
             Ash.read!(MishkaAutomation.KnowledgeShareRequest,
               tenant: ctx.site.id,
               authorize?: false
             )

    assert request.to_memory_id == ctx.site_memory.id

    {:ok, notebook} = Knowledge.notebook(ctx.admin, ctx.site.id)

    {:ok, moved} =
      life(note, :move, %{memory_id: notebook.id, why: "Only mine"}, ctx.admin)

    assert {moved.memory_id, moved.scope} == {notebook.id, :personal}
  end

  test "a move needs a reason and another memory", ctx do
    note = note!(ctx.site_memory, title: "Rule", text: "One rule.", actor: ctx.admin)

    assert {:error, %Ash.Error.Invalid{}} =
             life(note, :move, %{memory_id: ctx.site_memory.id, why: "Same"}, ctx.admin)

    assert {:error, %Ash.Error.Invalid{}} =
             life(note, :move, %{memory_id: ctx.site_memory.id}, ctx.admin)
  end

  test "another site's person can do none of it", ctx do
    note = note!(ctx.site_memory, title: "Mine", text: "Kept here.", actor: ctx.admin)
    other = create_site!()
    stranger = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)

    assert {:error, _refused} = life(note, :make_old, %{why: "x"}, stranger)
    assert {:error, _refused} = archive(note, "x", stranger)
  end

  defp project_memory(ctx) do
    MishkaAutomation.KnowledgeMemory
    |> Ash.Query.filter(project_id == ^ctx.project.id)
    |> Ash.read_one!(actor: ctx.admin, tenant: ctx.site.id)
  end
end
