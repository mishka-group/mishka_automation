# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.NoteMove do
  @moduledoc """
  Where a note may move ("Move the note to another memory", #234), and what the move changes.

  A note moves to a memory of its site that the person may add to
  (`MishkaAutomation.Resources.Checks.KnowledgeReach.writable/1`), never wider than the one it
  is in: a personal memory is the narrowest, a project's wider, a shared one the widest. A move
  to a wider memory widens who reads the note, so the note stays and asks to go there
  (`MishkaAutomation.KnowledgeShareRequest`, origin `:moved`, #235): a person decides.

    * To a personal memory: the note becomes the mover's own (`scope: :personal`).
    * To a project's memory: the note keeps its scope; a note of another project cannot go there.
    * To a shared memory: only from a shared one, its scope kept.

  Runs that read the old memory and not the new one lose the note; the Note page says so before
  it moves. One read: the memory it goes to. A move between memories kept in two systems
  (`MishkaAutomation.Knowledge.System`) forgets the note's pieces in the old one (one read of
  its item and the old system's forget).

  A captured note is placed instead (`placed/2`, Capture's "Where does it belong?", #237): it
  waits in its capturer's notebook, the narrowest place, and the capturer picks "The project" or
  "This workflow" once. That is the person who kept it saying how far it reaches, inside the width
  the board lets a person pick alone, so it is not a share: only from the capturer's own notebook,
  only by them, only to a project's memory they may add to, as the project's note or one
  workflow's of that project. Wider than the project, "The whole site", stays a share (#235).
  One that is held (it looks private) goes there held and asks for that place, unless its capturer
  may share notes themselves.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias Ash.Changeset
  alias MishkaAutomation.Knowledge.{NoteScope, Share}
  alias MishkaAutomation.Knowledge.System, as: MemorySystem
  alias MishkaAutomation.KnowledgeMemory
  alias MishkaAutomation.Resources.Changes.KnowledgeNoteSave
  alias MishkaAutomation.Resources.Checks.KnowledgeReach

  @width %{personal: 0, project: 1, shared: 2}

  @doc "How wide a memory of `kind` reads: personal 0, a project's 1, shared 2."
  @spec width(atom()) :: non_neg_integer()
  def width(kind), do: Map.fetch!(@width, kind)

  @doc """
  Whether a note in a memory of kind `from` may move by itself to one of kind `to`: never wider.

      iex> MishkaAutomation.Knowledge.NoteMove.allowed?(:project, :personal)
      true
      iex> MishkaAutomation.Knowledge.NoteMove.allowed?(:project, :shared)
      false
  """
  @spec allowed?(atom(), atom()) :: boolean()
  def allowed?(from, to), do: width(to) <= width(from)

  @doc """
  Moves the note of `changeset` to the memory its `memory_id` argument names, as `actor`, or adds
  the error that says why it cannot (see the moduledoc).
  """
  @spec moved(Changeset.t(), map() | nil) :: Changeset.t()
  def moved(changeset, actor) do
    memory_id = Changeset.get_argument(changeset, :memory_id)
    note = changeset.data

    with :other <- if(memory_id == note.memory_id, do: :same, else: :other),
         {:ok, [from, to]} <- memories(changeset, actor, [note.memory_id, memory_id]),
         true <- fits?(note, to) || :project do
      case allowed?(from.kind, to.kind) do
        true ->
          changeset
          |> Changeset.force_change_attribute(:memory_id, to.id)
          |> scoped(to, actor)
          |> left(from, to)

        false ->
          asked(changeset, to, actor)
      end
    else
      reason -> Changeset.add_error(changeset, field: :memory_id, message: message(reason))
    end
  end

  @doc "Whether `changeset`'s move asks to be shared instead of moving (a wider memory)."
  @spec asked?(Changeset.t()) :: boolean()
  def asked?(changeset), do: changeset.context[:share_move] == true

  # A move to a wider memory is a share: the note stays, and asks to go there (#235).
  defp asked(changeset, to, actor) do
    asked = %{
      origin: :moved,
      to_scope: if(to.kind == :shared, do: :site, else: :project),
      to_memory_id: to.id,
      why: Changeset.get_argument(changeset, :why),
      owner_asked: KnowledgeNoteSave.by_hand?(changeset)
    }

    changeset
    |> Changeset.put_context(:share_move, true)
    |> Changeset.after_action(fn _changeset, note ->
      KnowledgeNoteSave.open_for(note, asked, actor)
    end)
  end

  @doc """
  Places a captured note of `changeset` (see the moduledoc) in the project memory its `memory_id`
  argument names, as the project's note, or as one workflow's when `workflow_id` names a workflow
  of that project. Two reads: the memories, and the workflow when one is named.
  """
  @spec placed(Changeset.t(), map() | nil) :: Changeset.t()
  def placed(changeset, actor) do
    memory_id = Changeset.get_argument(changeset, :memory_id)
    workflow_id = Changeset.get_argument(changeset, :workflow_id)
    note = changeset.data

    with true <- (note.scope == :personal and note.owner_id == actor_id(actor)) || :not_yours,
         {:ok, [%{kind: :personal} = from, %{kind: :project} = to]} <-
           memories(changeset, actor, [note.memory_id, memory_id]),
         :ok <- in_project(changeset, workflow_id, to) do
      changeset
      |> Changeset.force_change_attribute(:memory_id, to.id)
      |> Changeset.force_change_attribute(:scope, if(workflow_id, do: :workflow, else: :project))
      |> Changeset.force_change_attribute(:project_id, to.project_id)
      |> Changeset.force_change_attribute(:workflow_id, workflow_id)
      |> Changeset.force_change_attribute(:run_id, nil)
      |> Changeset.force_change_attribute(:step_id, nil)
      |> let_go(actor)
      |> left(from, to)
    else
      {:ok, _other_kinds} ->
        Changeset.add_error(changeset, field: :memory_id, message: message(:placed))

      reason ->
        Changeset.add_error(changeset, field: :memory_id, message: message(reason))
    end
  end

  # A held note others will find waits for a person who may share notes. The capturer who is one,
  # and was asked where it belongs after it was held (`chosen`), has decided with that answer.
  defp let_go(%{data: %{state: :needs_approval}, context: %{chosen: true}} = changeset, actor) do
    case Share.may_share?(actor) and KnowledgeNoteSave.by_hand?(changeset) do
      true ->
        changeset
        |> AshStateMachine.transition_state(:fresh)
        |> Changeset.force_change_attribute(:held_reason, nil)

      false ->
        changeset
    end
  end

  defp let_go(changeset, _actor), do: changeset

  # A note that leaves a memory kept in another system leaves its pieces there too: they are
  # forgotten in the old one once the move is written, and the index job keeps them in the new
  # one (`MishkaAutomation.Knowledge.System`). No work when both are kept the same way.
  defp left(changeset, from, to) do
    stores = MemorySystem.stores()

    case {MemorySystem.of_key(stores, from.system), MemorySystem.of_key(stores, to.system)} do
      {same, same} ->
        changeset

      {old, _new} ->
        Changeset.after_action(changeset, fn _changeset, note -> forgotten(old, note) end)
    end
  end

  defp forgotten(store, note) do
    MishkaAutomation.KnowledgeItem
    |> Ash.Query.filter(note_id == ^note.id)
    |> Ash.Query.select([:id])
    |> Ash.read!(tenant: note.site_id, authorize?: false)
    |> Enum.map(& &1.id)
    |> store.forget(%{site_id: note.site_id})
    |> case do
      :ok -> {:ok, note}
      {:error, error} -> {:error, error}
    end
  end

  defp actor_id(%{id: id}), do: id
  defp actor_id(_none), do: nil

  defp in_project(_changeset, nil, _memory), do: :ok

  defp in_project(changeset, workflow_id, memory) do
    MishkaAutomation.Workflow
    |> Ash.Query.filter(id == ^workflow_id and project_id == ^memory.project_id)
    |> Ash.exists?(tenant: changeset.tenant || changeset.data.site_id, authorize?: false)
    |> then(&if(&1, do: :ok, else: :workflow))
  end

  # The memory the note is in, read as the system (the note's own policy let the person see
  # it), and the one it goes to, only when the person may add to it.
  defp memories(changeset, actor, [from_id, to_id] = ids) do
    tenant = changeset.tenant || changeset.data.site_id

    KnowledgeMemory
    |> Ash.Query.filter(id in ^ids)
    |> Ash.Query.select([:id, :kind, :project_id, :owner_id, :system])
    |> Ash.read(tenant: tenant, authorize?: false)
    |> case do
      {:ok, rows} ->
        from = Enum.find(rows, &(&1.id == from_id))

        case {from, writable(rows, to_id, actor, tenant)} do
          {%KnowledgeMemory{} = from, %KnowledgeMemory{} = to} -> {:ok, [from, to]}
          _none -> :missing
        end

      _error ->
        :missing
    end
  end

  defp writable(rows, to_id, actor, tenant) do
    case Enum.find(rows, &(&1.id == to_id)) do
      nil ->
        nil

      to ->
        KnowledgeMemory
        |> Ash.Query.filter(id == ^to_id)
        |> Ash.Query.filter(^KnowledgeReach.writable(actor))
        |> Ash.exists?(actor: actor, tenant: tenant, authorize?: false)
        |> then(&if(&1, do: to))
    end
  end

  defp fits?(_note, %{kind: kind}) when kind in [:personal, :shared], do: true
  defp fits?(%{project_id: nil}, %{kind: :project}), do: true
  defp fits?(%{project_id: project_id}, %{kind: :project, project_id: project_id}), do: true
  defp fits?(_note, _memory), do: false

  defp scoped(changeset, %{kind: :personal}, actor) do
    NoteScope.ids()
    |> Enum.reduce(changeset, &Changeset.force_change_attribute(&2, &1, nil))
    |> Changeset.force_change_attribute(:scope, :personal)
    |> Changeset.force_change_attribute(:owner_id, actor && Map.get(actor, :id))
  end

  defp scoped(changeset, _memory, _actor), do: changeset

  defp message(:not_yours), do: gettext("Only who captured a note in their notebook places it.")

  defp message(:placed),
    do: gettext("A captured note goes from your notebook to a project's memory.")

  defp message(:workflow), do: gettext("Pick a workflow of the memory's project.")
  defp message(:same), do: gettext("It is in this memory already.")
  defp message(:missing), do: gettext("Pick a memory you may add notes to.")
  defp message(:project), do: gettext("A project's memory keeps only notes of its own project.")
end
