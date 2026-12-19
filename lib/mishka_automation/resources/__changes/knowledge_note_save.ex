# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.KnowledgeNoteSave do
  @moduledoc """
  What every add and edit of a `MishkaAutomation.KnowledgeNote` does, in its transaction:

    * writes its text as a new `MishkaAutomation.KnowledgeNoteVersion`, numbered one after the
      note's current one (the first is 1), through the `:versions` relationship, so the note and
      its version are kept together or not at all; the older versions stay readable, each one
      `old` once a newer one is kept;
    * on an add, reads the memory (a personal note with no memory goes to the writer's notebook,
      made on first use, `MishkaAutomation.KnowledgeMemory :notebook`), checks the scope fits it,
      and fills the scope's ids: a run's workflow and project, a workflow's project, a project
      memory's own project, and clears the ids the scope does not read by
      (`MishkaAutomation.Knowledge.NoteScope`);
    * asks `MishkaAutomation.Knowledge.BeforeSave`: a refused note is not kept and answers the
      sentence; a held one is kept waiting for a person (`:needs_approval`) with the sentence in
      `held_reason`; a kept edit of an old note makes it fresh again.

  A write through the MCP hub (the shared context's `hub`) is an agent's; any other is a
  person's (`added_through`).

  Queries: an add reads its memory once, and the run or workflow its scope names and the note it
  replaces when it names them; an edit reads its memory once.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias Ash.Changeset
  alias MishkaAutomation.Knowledge.{BeforeSave, NoteScope}
  alias MishkaAutomation.{KnowledgeMemory, Run, Workflow}

  @fields [
    :title,
    :kind,
    :scope,
    :project_id,
    :workflow_id,
    :run_id,
    :step_id,
    :source,
    :summary,
    :tags,
    :language,
    :ends_at
  ]

  @impl true
  def change(changeset, _opts, context) do
    number = NoteScope.next_version(changeset.data.version_number)
    actor = context.actor

    changeset
    |> Changeset.force_change_attribute(:version_number, number)
    |> Changeset.manage_relationship(
      :versions,
      [
        %{
          number: number,
          text: Changeset.get_argument(changeset, :text),
          what_changed: Changeset.get_argument(changeset, :what_changed),
          summary: Changeset.get_attribute(changeset, :summary),
          by_id: actor && Map.get(actor, :id)
        }
      ],
      type: :create,
      on_no_match: {:create, :write}
    )
    |> Changeset.before_action(&save(&1, actor))
  end

  defp save(%{action_type: :create} = changeset, actor) do
    through = through(changeset)

    changeset
    |> Changeset.force_change_attribute(:added_through, through)
    |> Changeset.force_change_attribute(:added_by_id, actor && Map.get(actor, :id))
    |> memory(actor)
    |> case do
      {:ok, memory, changeset} ->
        changeset |> scope(memory, actor) |> replaces() |> check(memory, actor)

      {:error, changeset} ->
        changeset
    end
  end

  defp save(changeset, actor) do
    memory =
      Ash.get!(KnowledgeMemory, changeset.data.memory_id,
        tenant: tenant(changeset),
        authorize?: false
      )

    check(changeset, memory, actor)
  end

  defp memory(changeset, actor) do
    tenant = tenant(changeset)

    case {Changeset.get_attribute(changeset, :memory_id),
          Changeset.get_attribute(changeset, :scope)} do
      {nil, :personal} ->
        KnowledgeMemory
        |> Ash.Changeset.for_create(:notebook, %{}, actor: actor, tenant: tenant)
        |> Ash.create()
        |> picked(changeset)

      {nil, _scope} ->
        {:error,
         Changeset.add_error(changeset, field: :memory_id, message: gettext("Pick a memory."))}

      {memory_id, _scope} ->
        KnowledgeMemory
        |> Ash.Query.filter(id == ^memory_id)
        |> Ash.read_one(tenant: tenant, authorize?: false)
        |> picked(changeset)
    end
  end

  defp picked({:ok, %KnowledgeMemory{} = memory}, changeset),
    do: {:ok, memory, Changeset.force_change_attribute(changeset, :memory_id, memory.id)}

  defp picked(_none, changeset),
    do:
      {:error,
       Changeset.add_error(changeset,
         field: :memory_id,
         message: gettext("This memory is not on this site.")
       )}

  defp scope(changeset, memory, actor) do
    scope = Changeset.get_attribute(changeset, :scope)
    changeset = project_memory(changeset, scope, memory)
    missing = Enum.filter(NoteScope.needs(scope), &is_nil(Changeset.get_attribute(changeset, &1)))

    cond do
      not NoteScope.fits?(scope, memory.kind) ->
        Changeset.add_error(changeset,
          field: :scope,
          message: gettext("A personal memory keeps only personal notes.")
        )

      missing != [] ->
        Enum.reduce(missing, changeset, fn field, changeset ->
          Changeset.add_error(changeset,
            field: field,
            message: gettext("Pick what this note is for.")
          )
        end)

      true ->
        changeset |> ids(scope) |> owner(scope, actor) |> in_project(memory)
    end
  end

  defp ids(changeset, scope) do
    changeset
    |> from_run(scope)
    |> from_workflow(scope)
    |> clear(NoteScope.ids() -- NoteScope.keeps(scope))
  end

  defp from_run(changeset, scope) when scope in [:run, :step] do
    run_id = Changeset.get_attribute(changeset, :run_id)

    Run
    |> Ash.Query.filter(id == ^run_id)
    |> Ash.Query.load(workflow: [:project_id])
    |> Ash.Query.select([:id, :workflow_id])
    |> Ash.read_one(tenant: tenant(changeset), authorize?: false)
    |> case do
      {:ok, %{workflow: %{project_id: project_id}, workflow_id: workflow_id}} ->
        changeset
        |> Changeset.force_change_attribute(:workflow_id, workflow_id)
        |> Changeset.force_change_attribute(:project_id, project_id)

      _none ->
        Changeset.add_error(changeset,
          field: :run_id,
          message: gettext("This run is not on this site.")
        )
    end
  end

  defp from_run(changeset, _scope), do: changeset

  defp from_workflow(changeset, :workflow) do
    workflow_id = Changeset.get_attribute(changeset, :workflow_id)

    Workflow
    |> Ash.Query.filter(id == ^workflow_id)
    |> Ash.Query.select([:id, :project_id])
    |> Ash.read_one(tenant: tenant(changeset), authorize?: false)
    |> case do
      {:ok, %{project_id: project_id}} ->
        Changeset.force_change_attribute(changeset, :project_id, project_id)

      _none ->
        Changeset.add_error(changeset,
          field: :workflow_id,
          message: gettext("This workflow is not on this site.")
        )
    end
  end

  defp from_workflow(changeset, _scope), do: changeset

  defp project_memory(changeset, :project, %{kind: :project, project_id: project_id}) do
    case Changeset.get_attribute(changeset, :project_id) do
      nil -> Changeset.force_change_attribute(changeset, :project_id, project_id)
      _given -> changeset
    end
  end

  defp project_memory(changeset, _scope, _memory), do: changeset

  defp in_project(changeset, %{kind: :project, project_id: project_id}) do
    case Changeset.get_attribute(changeset, :project_id) do
      given when given in [nil, project_id] ->
        changeset

      _other ->
        Changeset.add_error(changeset,
          field: :project_id,
          message: gettext("A project's memory keeps only notes of its own project.")
        )
    end
  end

  defp in_project(changeset, _memory), do: changeset

  defp owner(changeset, :personal, %{id: id}),
    do: Changeset.force_change_attribute(changeset, :owner_id, id)

  defp owner(changeset, :personal, _actor),
    do:
      Changeset.add_error(changeset,
        field: :scope,
        message: gettext("A personal note needs a person.")
      )

  defp owner(changeset, _scope, _actor),
    do: Changeset.force_change_attribute(changeset, :owner_id, nil)

  defp replaces(%{valid?: false} = changeset), do: changeset

  defp replaces(changeset) do
    case Changeset.get_attribute(changeset, :replaces_id) do
      nil ->
        changeset

      replaces_id ->
        MishkaAutomation.KnowledgeNote
        |> Ash.Query.filter(id == ^replaces_id)
        |> Ash.exists?(tenant: tenant(changeset), authorize?: false)
        |> case do
          true ->
            changeset

          false ->
            Changeset.add_error(changeset,
              field: :replaces_id,
              message: gettext("The note it replaces is not on this site.")
            )
        end
    end
  end

  defp clear(changeset, fields),
    do: Enum.reduce(fields, changeset, &Changeset.force_change_attribute(&2, &1, nil))

  defp check(%{valid?: false} = changeset, _memory, _actor), do: changeset

  defp check(changeset, memory, actor) do
    %{
      note: Map.new(@fields, &{&1, Changeset.get_attribute(changeset, &1)}),
      text: Changeset.get_argument(changeset, :text),
      memory: memory,
      writer: actor,
      through: Changeset.get_attribute(changeset, :added_through)
    }
    |> BeforeSave.check()
    |> case do
      :keep -> kept(changeset)
      {:hold, sentence} -> held(changeset, sentence)
      {:refuse, sentence} -> Changeset.add_error(changeset, field: :text, message: sentence)
    end
  end

  defp kept(%{action_type: :update, data: %{state: :old}} = changeset),
    do: AshStateMachine.transition_state(changeset, :fresh)

  defp kept(changeset), do: changeset

  defp held(changeset, sentence) do
    changeset
    |> AshStateMachine.transition_state(:needs_approval)
    |> Changeset.force_change_attribute(:held_reason, sentence)
  end

  defp through(%{context: %{shared: %{hub: %{}}}}), do: :agent
  defp through(_changeset), do: :person

  defp tenant(%{tenant: tenant}) when is_binary(tenant), do: tenant
  defp tenant(changeset), do: Changeset.get_attribute(changeset, :site_id)
end
