# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.KnowledgeNoteItem do
  @moduledoc """
  Keeps a note's `MishkaAutomation.KnowledgeItem` in step with the note, inside the note's own
  action, so search never sees a note it should not:

    * a note that is fresh once the action is written (an add, an edit, an approve) makes or
      marks its item stale with a copy of its memory, scope and current version
      (`KnowledgeItem :track`, one upsert) and queues the item's `:index` job (one insert). Its
      private shapes may be found (`index_private`) when a person said so: a held note that turns
      fresh was let go by one, and what a person writes by hand into their own notebook is found
      by nobody else. A captured text says nothing yet (`captured` in the context);
    * a note that is old, archived or waits for a person withdraws its item (a new note that
      waits has none yet): its pieces are
      deleted and the item is `:gone` (one delete and one update, no read), and the site's
      embedding spaces are woken (`MishkaAutomation.Knowledge.Embedding.wake/1`, one job a
      space, inserted in the note's transaction), so their counts leave those pieces.

  Telemetry: `[:mishka_cms, :automation_knowledge, :item, :stale]` and `[..., :item, :gone]`
  (`%{count: 1}`, `site_id`, `memory_id`, `source`).
  """

  use Ash.Resource.Change
  require Ash.Query

  alias MishkaAutomation.Knowledge.System.Postgres
  alias MishkaAutomation.KnowledgeItem
  alias MishkaAutomation.Resources.Changes.KnowledgeNoteSave

  @stale [:mishka_cms, :automation_knowledge, :item, :stale]
  @gone [:mishka_cms, :automation_knowledge, :item, :gone]

  @doc "The telemetry event of an item marked stale."
  @spec stale_event() :: [atom()]
  def stale_event, do: @stale

  @doc "The telemetry event of an item taken out of search."
  @spec gone_event() :: [atom()]
  def gone_event, do: @gone

  @impl true
  def change(changeset, _opts, context) do
    Ash.Changeset.after_action(changeset, fn changeset, note ->
      case {note.state, changeset.action_type} do
        {:fresh, _type} -> track(note, allowed?(changeset, note, context.actor))
        {_held, :create} -> {:ok, note}
        _out -> withdraw(note)
      end
    end)
  end

  defp allowed?(%{action: %{name: name}}, _note, _actor)
       when name in [:keep_mine, :master_keep_mine],
       do: true

  defp allowed?(%{action_type: :update, data: %{state: :needs_approval}}, _note, _actor), do: true
  defp allowed?(%{context: %{captured: true}}, _note, _actor), do: false

  # A cleaned text holds no word its note did not hold, so what was decided of its private shapes stays.
  defp allowed?(%{context: %{keeps_private: true}}, note, _actor) do
    KnowledgeItem
    |> Ash.Query.filter(note_id == ^note.id and index_private)
    |> Ash.exists?(tenant: note.site_id, authorize?: false)
  end

  defp allowed?(changeset, %{scope: :personal, owner_id: id}, %{id: id}),
    do: KnowledgeNoteSave.by_hand?(changeset)

  defp allowed?(_changeset, _note, _actor), do: false

  @doc """
  Makes or marks `note`'s item stale with its copies and queues its index job; `approved?` lets
  its private shapes be found (a person approved it).
  """
  @spec track(map(), boolean()) :: {:ok, map()} | {:error, term()}
  def track(note, approved?) do
    KnowledgeItem
    |> Ash.Changeset.for_create(:track, Map.put(copies(note), :index_private, approved?),
      tenant: note.site_id,
      authorize?: false
    )
    |> Ash.create()
    |> case do
      {:ok, item} ->
        AshOban.run_trigger(item, :index, tenant: note.site_id)
        told(@stale, note)
        {:ok, note}

      {:error, error} ->
        {:error, error}
    end
  end

  defp copies(note) do
    note
    |> Map.take([
      :memory_id,
      :title,
      :scope,
      :project_id,
      :workflow_id,
      :run_id,
      :step_id,
      :owner_id,
      :summary,
      :tags,
      :language,
      :from_outside
    ])
    |> Map.merge(%{
      note_id: note.id,
      version_number: note.version_number,
      media_type: "text/markdown"
    })
  end

  @doc "Takes `note`'s item out of search: its pieces deleted, the item `:gone`."
  @spec withdraw(map()) :: {:ok, map()} | {:error, term()}
  def withdraw(note) do
    opts = [tenant: note.site_id, authorize?: false, strategy: :atomic, return_errors?: true]

    with %Ash.BulkResult{status: :success, records: items} <-
           KnowledgeItem
           |> Ash.Query.filter(note_id == ^note.id and state != :gone)
           |> Ash.bulk_update(:withdraw, %{}, [return_records?: true] ++ opts),
         :ok <- items |> Enum.map(& &1.id) |> Postgres.forget(%{site_id: note.site_id}) do
      forgotten(note)
      MishkaAutomation.Knowledge.Embedding.wake(note.site_id)
      told(@gone, note)
      {:ok, note}
    else
      %Ash.BulkResult{errors: errors} -> {:error, errors}
    end
  end

  # A memory kept in a store a plugin added (`MishkaAutomation.Knowledge.System`) forgets the
  # note's pieces too; search already leaves them out, since their item is gone. No work while no
  # plugin added a store.
  defp forgotten(note) do
    case MishkaAutomation.Knowledge.System.of_memory(note.site_id, note.memory_id) do
      MishkaAutomation.Knowledge.System.Postgres ->
        :ok

      store ->
        ids =
          KnowledgeItem
          |> Ash.Query.filter(note_id == ^note.id)
          |> Ash.Query.select([:id])
          |> Ash.read!(tenant: note.site_id, authorize?: false)
          |> Enum.map(& &1.id)

        store.forget(ids, %{site_id: note.site_id})
    end
  end

  defp told(event, note),
    do:
      :telemetry.execute(event, %{count: 1}, %{
        site_id: note.site_id,
        memory_id: note.memory_id,
        source: "note"
      })
end
