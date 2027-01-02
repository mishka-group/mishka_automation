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
    * on an add, reads the memory (a memory of a linked system keeps no notes and refuses it;
      a personal note with no memory, and an agent's note with none (`knowledge.save` over the
      MCP hub), goes to the writer's notebook, made on first use,
      `MishkaAutomation.KnowledgeMemory :notebook`; a run keeps no personal note, ADR 0037, so a
      step's note with no memory goes to its project's, for its workflow), checks the scope fits it,
      and fills the scope's ids: a run's workflow and project, a workflow's project, a project
      memory's own project, and clears the ids the scope does not read by
      (`MishkaAutomation.Knowledge.NoteScope`); a note of a project, a workflow, a run or a step
      in a shared memory is kept only from that project's people, a reader of every memory, or
      a run of that project (one more read when the writer is neither of the first two);
    * asks `MishkaAutomation.Knowledge.BeforeSave`: a refused note is not kept and answers the
      sentence; a held one is kept waiting for a person (`:needs_approval`) with the sentence in
      `held_reason`; a kept edit of an old note makes it fresh again, or waiting again when nobody
      approved it before.

  A write through the MCP hub (the shared context's `hub`) is an agent's, one from a run (its
  `automation_origin`, `MishkaAutomation.Engine.Origin`, as Keep a note, a script step's
  `knowledge.save` and "Use a CMS tool" through the hub's door write) a workflow's, with the run
  kept (`added_in_run_id`); any other is a person's (`added_through`). A hub write keeps the names of
  its agent and its key or sign-in too (`added_by_agent`).

  Nothing reaches wider until a person says so (#235, `MishkaAutomation.Knowledge.Share`): a new
  note that asks for the whole site of a shared memory, from someone who may not share notes, is
  kept narrow (a run's for its workflow, anyone else's for them alone), and a held note waits
  held; either opens a `MishkaAutomation.KnowledgeShareRequest` in the same transaction
  (`:open_for`, `MishkaAutomation.Resources.Changes.KnowledgeNoteHeld`), unless the note has one
  open already. A note that is one person's own opens one only by that person's own hand; else it
  stays theirs and they are told how to ask (`open_for/3`).

  A note says whether words from outside the site are in it (`from_outside`): its text was read from a source whose
  words are not the site's own (`MishkaAutomation.Knowledge.Source`, `words`), or the run that writes it had read such
  words and nobody vouched for them (`MishkaAutomation.Guard.Floor`). A later edit keeps it.

  A lesson (`lesson: true`, the `:learn` action, `MishkaAutomation.Knowledge.Lesson`) is a
  person's note, or the night's proposal with no writer, that always waits, unless a plugin refuses
  it, and asks to reach the project (`origin: :lesson`): its writer answered a card of the project's
  run, so they need no place among the project's people.

  A lesson that an agent or a run writes in any other way, or whose words one changes, waits too, whatever its
  memory says: no step follows a lesson a person did not read (ADR 0107).

  An edit given no text keeps the text of the version it replaces, so changing only the title,
  the summary, the tags or the end date still keeps a new version.

  An edit given `opened_version`, the version its form opened on, is refused when the note moved
  on since ("This note changed since you opened it. Reload to see version n."), on that field, so
  the form keeps what the person wrote. The update itself is filtered on that version too, so two
  edits that pass the check at the same moment cannot both be kept.

  A text the cleaners went through (`MishkaAutomation.Knowledge.Cleaner`) keeps with its version what they left out, from
  the action's context `left_out`, and a page or a message the day it bears, from `dated_on`. A version that
  "Clean what is here" wrote keeps which cleaning that was (`cleaning_id`, `MishkaAutomation.Knowledge.Tidy`). Only the server sets them; an
  edit without them keeps those of the version before.

  Queries: an add reads its memory once, and the run or workflow its scope names and the note it
  replaces when it names them; an edit reads its memory once, and its current version once.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query
  import Ash.Expr

  alias Ash.Changeset
  alias MishkaAutomation.Engine.Origin
  alias MishkaAutomation.Guard.Floor
  alias MishkaAutomation.Hub.Asked
  alias MishkaAutomation.Knowledge.{BeforeSave, KeptNotice, NoteScope, Share, Systems}
  alias MishkaAutomation.{KnowledgeMemory, KnowledgeShareRequest, ProjectMember, Run, Workflow}
  alias MishkaAutomation.Resources.Checks.KnowledgeReach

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
  def change(changeset, opts, context) do
    lesson? = Keyword.get(opts, :lesson, false)
    number = NoteScope.next_version(changeset.data.version_number)
    actor = context.actor
    changeset = changeset |> opened() |> kept_text()

    changeset
    |> Changeset.put_context(:lesson, lesson?)
    |> Changeset.force_change_attribute(:version_number, number)
    |> Changeset.before_action(&versioned(&1, number, actor))
    |> Changeset.before_action(&save(&1, actor))
  end

  # The version is built once the text is final: a link or a file of "Add a note" is fetched in
  # the action's `before_transaction` (`KnowledgeNoteCapture`), after the form was checked.
  defp versioned(changeset, number, actor) do
    Changeset.manage_relationship(
      changeset,
      :versions,
      [
        %{
          number: number,
          text: Changeset.get_argument(changeset, :text),
          what_changed: Changeset.get_argument(changeset, :what_changed),
          left_out: changeset.context[:left_out],
          dated_on: changeset.context[:dated_on],
          cleaning_id: changeset.context[:cleaning_id],
          summary: Changeset.get_attribute(changeset, :summary),
          by_id: actor && Map.get(actor, :id)
        }
      ],
      type: :create,
      on_no_match: {:create, :write}
    )
  end

  defp opened(%{action_type: :update} = changeset) do
    case {Changeset.get_argument(changeset, :opened_version), changeset.data.version_number} do
      {nil, _current} ->
        changeset

      {current, current} ->
        Changeset.filter(changeset, expr(version_number == ^current))

      {_opened, current} ->
        Changeset.add_error(changeset,
          field: :opened_version,
          message:
            gettext("This note changed since you opened it. Reload to see version {$n}.",
              n: current
            )
        )
    end
  end

  defp opened(changeset), do: changeset

  # An edit given no text (an agent's or a script's that changes only the title, the summary, the
  # tags or the end date) keeps the text of the version it replaces, and each keeps what that one left out: one read.
  defp kept_text(%{action_type: :update} = changeset) do
    case {Changeset.get_argument(changeset, :text), changeset.context} do
      {<<_letter, _rest::binary>>, %{left_out: _given, dated_on: _day}} ->
        changeset

      {text, context} ->
        note_id = changeset.data.id
        number = changeset.data.version_number

        MishkaAutomation.KnowledgeNoteVersion
        |> Ash.Query.filter(note_id == ^note_id and number == ^number)
        |> Ash.Query.select([:text, :left_out, :dated_on])
        |> Ash.read_one(tenant: tenant(changeset), authorize?: false)
        |> case do
          {:ok, %{text: before} = version} ->
            changeset
            |> Changeset.set_context(beside(version, context))
            |> Changeset.set_argument(:text, typed(text) || before)
            |> Changeset.put_context(:same_text, typed(text) == nil)

          _none when text not in [nil, ""] ->
            changeset

          _none ->
            Changeset.add_error(changeset, field: :text, message: gettext("Write the text."))
        end
    end
  end

  defp kept_text(changeset), do: changeset

  defp typed(text), do: if(text not in [nil, ""], do: text)

  # What a version keeps beside its text goes on with the next one, unless its writer says another.
  defp beside(version, context) do
    version
    |> Map.take([:left_out, :dated_on])
    |> Map.merge(Map.take(context, [:left_out, :dated_on]))
  end

  defp save(%{action_type: :create} = changeset, actor) do
    changeset = from_outside(changeset)
    through = written_through(changeset, actor)

    changeset
    |> Changeset.force_change_attribute(:added_through, through)
    |> Changeset.force_change_attribute(:added_by_agent, agent(changeset))
    |> Changeset.force_change_attribute(:added_by_id, actor && Map.get(actor, :id))
    |> in_run()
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

    changeset |> from_outside() |> check(memory, actor)
  end

  # What its writer says of the text (`from_outside` in the context), or the words the run that writes it had read.
  defp from_outside(changeset) do
    case changeset.context[:from_outside] == true or
           Floor.strangers(origin(changeset)) != [] do
      true -> Changeset.force_change_attribute(changeset, :from_outside, true)
      false -> changeset
    end
  end

  # A lesson names the run whose draft was judged; any other note is a run's only by its origin.
  defp in_run(%{context: %{lesson: true}} = changeset), do: changeset

  defp in_run(changeset),
    do: Changeset.force_change_attribute(changeset, :added_in_run_id, origin(changeset)[:run_id])

  defp memory(changeset, actor) do
    tenant = tenant(changeset)

    case {Changeset.get_attribute(changeset, :memory_id), own?(changeset),
          Origin.in_run?(actor, changeset)} do
      {nil, true, true} ->
        in_run_memory(changeset, Changeset.get_attribute(changeset, :scope), tenant)

      {nil, true, false} ->
        KnowledgeMemory
        |> Ash.Changeset.for_create(:notebook, %{}, actor: actor, tenant: tenant)
        |> Ash.create()
        |> picked(changeset)

      {nil, false, _in_run?} ->
        {:error,
         Changeset.add_error(changeset, field: :memory_id, message: gettext("Pick a memory."))}

      {memory_id, _own?, _in_run?} ->
        KnowledgeMemory
        |> Ash.Query.filter(id == ^memory_id)
        |> Ash.read_one(tenant: tenant, authorize?: false)
        |> picked(changeset)
    end
  end

  defp own?(changeset),
    do: Changeset.get_attribute(changeset, :scope) == :personal or by_hub?(changeset)

  # A step's note that names no memory is kept in its project's, for its workflow unless it names
  # a scope.
  defp in_run_memory(changeset, scope, tenant) do
    case {scope, origin(changeset)[:workflow_id]} do
      {scope, workflow_id} when scope != :personal and is_binary(workflow_id) ->
        KnowledgeMemory
        |> Ash.Query.filter(origin == :project and exists(project.workflows, id == ^workflow_id))
        |> Ash.read_one(tenant: tenant, authorize?: false)
        |> picked(for_workflow(changeset, workflow_id))

      _personal ->
        {:error, not_in_run(changeset, :memory_id)}
    end
  end

  defp for_workflow(changeset, workflow_id) do
    case :scope in changeset.defaults do
      true ->
        changeset
        |> Changeset.force_change_attribute(:scope, :workflow)
        |> Changeset.force_change_attribute(:workflow_id, workflow_id)

      false ->
        changeset
    end
  end

  # Whoever a run acts for would not find a note of their own in it (ADR 0037, point 11).
  defp not_in_run(changeset, field) do
    Changeset.add_error(changeset,
      field: field,
      message:
        gettext(
          "A run keeps no personal note. Name a memory of the site or of its project, and a scope others read."
        )
    )
  end

  defp picked({:ok, %KnowledgeMemory{} = memory}, changeset) do
    case Systems.linked?(memory.system) do
      false ->
        {:ok, memory, Changeset.force_change_attribute(changeset, :memory_id, memory.id)}

      true ->
        {:error,
         Changeset.add_error(changeset,
           field: :memory_id,
           message: gettext("This memory reads its pages where they are, so it keeps no notes.")
         )}
    end
  end

  defp picked(_none, changeset),
    do:
      {:error,
       Changeset.add_error(changeset,
         field: :memory_id,
         message: gettext("This memory is not on this site.")
       )}

  # A personal memory holds only personal notes, so a note kept in one is personal whatever
  # scope it was given ("Add a note" picks the memory, not the scope, for it).
  defp scope(changeset, %{kind: :personal} = memory, actor) do
    changeset
    |> Changeset.force_change_attribute(:scope, :personal)
    |> fitted(memory, actor)
  end

  defp scope(changeset, memory, actor), do: changeset |> reached(memory) |> fitted(memory, actor)

  # "Add a note" asks how far a note reaches (`reach`) only for a project's memory: a project's
  # note is the project's or one workflow's, a shared memory's note is the site's.
  defp reached(changeset, memory) do
    case {Changeset.get_argument(changeset, :reach), memory.kind} do
      {nil, _kind} -> changeset
      {_reach, :shared} -> Changeset.force_change_attribute(changeset, :scope, :site)
      {"workflow", :project} -> Changeset.force_change_attribute(changeset, :scope, :workflow)
      {_reach, :project} -> Changeset.force_change_attribute(changeset, :scope, :project)
    end
  end

  defp fitted(changeset, memory, actor) do
    scope = Changeset.get_attribute(changeset, :scope)
    changeset = project_memory(changeset, scope, memory)
    missing = Enum.filter(NoteScope.needs(scope), &is_nil(Changeset.get_attribute(changeset, &1)))

    cond do
      scope == :personal and Origin.in_run?(actor, changeset) ->
        not_in_run(changeset, :scope)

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
        changeset
        |> ids(scope)
        |> owner(scope, actor)
        |> in_project(memory)
        |> project_people(scope, memory, actor)
    end
  end

  # A note of a project, a workflow, a run or a step in a shared memory is read only by its
  # project's people, so only they, a reader of every memory, or a run of that project keep one:
  # nobody reaches a project's runs and people with a note they could not read themselves. A
  # project's own memory asks its writer roles already, and a lesson's writer answered a card of
  # the project's run.
  defp project_people(%{context: %{lesson: true}} = changeset, _scope, _memory, _actor),
    do: changeset

  defp project_people(%{valid?: true} = changeset, scope, %{kind: :shared}, actor)
       when scope in [:project, :repository, :workflow, :run, :step] do
    project_id = Changeset.get_attribute(changeset, :project_id)

    case is_nil(project_id) or KnowledgeReach.wide?(actor) or
           member?(changeset, project_id, actor) or
           run_of?(changeset, project_id) do
      true ->
        changeset

      false ->
        Changeset.add_error(changeset,
          field: :project_id,
          message: gettext("Only the people of this project keep notes for it.")
        )
    end
  end

  defp project_people(changeset, _scope, _memory, _actor), do: changeset

  defp member?(changeset, project_id, %{id: user_id}) do
    ProjectMember
    |> Ash.Query.filter(project_id == ^project_id and user_id == ^user_id)
    |> Ash.exists?(tenant: tenant(changeset), authorize?: false)
  end

  defp member?(_changeset, _project_id, _actor), do: false

  defp run_of?(changeset, project_id) do
    case origin(changeset)[:workflow_id] do
      workflow_id when is_binary(workflow_id) ->
        Workflow
        |> Ash.Query.filter(id == ^workflow_id and project_id == ^project_id)
        |> Ash.exists?(tenant: tenant(changeset), authorize?: false)

      _none ->
        false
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
    changeset = own_first(changeset, memory, actor)

    %{
      note: Map.new(@fields, &{&1, Changeset.get_attribute(changeset, &1)}),
      text: Changeset.get_argument(changeset, :text),
      memory: memory,
      writer: actor,
      through: Changeset.get_attribute(changeset, :added_through),
      agreed: agreed?(changeset)
    }
    |> BeforeSave.check()
    |> case do
      :keep -> passed(changeset, memory, actor)
      {:hold, sentence} -> held(changeset, sentence, memory)
      {:refuse, sentence} -> Changeset.add_error(changeset, field: :text, message: sentence)
    end
  end

  # An agent's wish for the whole site, from somebody who may not share, is kept to themselves
  # whether its memory lets it wait or not: only their own hand asks to share it (ADR 0099).
  defp own_first(changeset, memory, actor) do
    case {through(changeset), origin(changeset)} do
      {:agent, none} when none == %{} -> narrowed(changeset, memory, actor)
      _by_hand_or_in_a_run -> changeset
    end
  end

  # Its person read a note of their own on the call's card and said yes: nobody else may.
  defp agreed?(
         %{action_type: :create, context: %{shared: %{hub: %{approved: true}}}} = changeset
       ),
       do:
         through(changeset) == :agent and
           Changeset.get_attribute(changeset, :scope) == :personal

  defp agreed?(_changeset), do: false

  defp passed(%{context: %{lesson: true}} = changeset, memory, _actor),
    do: held(changeset, gettext("A lesson waits for a person."), memory)

  defp passed(changeset, memory, actor) do
    case nobodys_lesson?(changeset) do
      true -> held(changeset, gettext("A lesson waits for a person."), memory)
      false -> changeset |> kept() |> narrowed(memory, actor)
    end
  end

  # Whoever works in a lesson's reach follows it, so its words are always a person's yes. One's own is in no reach.
  defp nobodys_lesson?(changeset) do
    Changeset.get_attribute(changeset, :kind) == :lesson and
      Changeset.get_attribute(changeset, :scope) != :personal and not by_hand?(changeset) and
      (changeset.context[:same_text] != true or Changeset.changing_attribute?(changeset, :title))
  end

  defp kept(%{action_type: :update, data: %{state: :old, held_reason: reason}} = changeset)
       when is_binary(reason),
       do: AshStateMachine.transition_state(changeset, :needs_approval)

  defp kept(%{action_type: :update, data: %{state: :old}} = changeset),
    do: AshStateMachine.transition_state(changeset, :fresh)

  defp kept(changeset), do: changeset

  defp held(changeset, sentence, memory) do
    changeset
    |> AshStateMachine.transition_state(:needs_approval)
    |> Changeset.force_change_attribute(:held_reason, sentence)
    |> lesson_asks(memory)
  end

  # A lesson asks for its project's workflows, its repository or its step, and says what it came from; any other held
  # note asks for its own place (`KnowledgeNoteHeld`).
  defp lesson_asks(%{context: %{lesson: true}} = changeset, memory) do
    Changeset.put_context(changeset, :share_asked, %{
      origin: :lesson,
      to_scope: Changeset.get_argument(changeset, :asks),
      to_memory_id: memory.id,
      why: Changeset.get_attribute(changeset, :source)
    })
  end

  defp lesson_asks(changeset, _memory), do: changeset

  # A new note that asks for the whole site, from someone who may not share notes, waits narrow.
  defp narrowed(%{action_type: :create} = changeset, memory, actor) do
    asked = %{scope: Changeset.get_attribute(changeset, :scope), memory_kind: memory.kind}

    case Share.narrow(asked, origin(changeset), actor) do
      nil ->
        changeset

      {scope, _ids} ->
        changeset
        |> Changeset.force_change_attribute(:scope, scope)
        |> Changeset.force_change_attribute(:workflow_id, origin(changeset)[:workflow_id])
        |> ids(scope)
        |> owner(scope, actor)
        |> Changeset.put_context(:share_asked, %{
          origin: :kept,
          to_scope: :site,
          to_memory_id: memory.id,
          owner_asked: by_hand?(changeset)
        })
    end
  end

  defp narrowed(changeset, _memory, _actor), do: changeset

  @doc """
  Opens the request `note` asks by itself (`asked`: its `origin`, `to_scope`, `to_memory_id`,
  `why`), as `actor`, in the caller's transaction: `KnowledgeShareRequest :open_for`.

  A request lets the people who decide read the note, so one that is a person's own opens none
  unless they ask by their own hand (`owner_asked: true` in `asked`): it stays theirs, and its owner
  hears it once (`MishkaAutomation.Knowledge.KeptNotice`), unless `seen: true` says they did this on
  a page that told them.
  """
  @spec open_for(map(), map(), map() | nil) :: {:ok, map()} | {:error, term()}
  def open_for(note, asked, actor) do
    {seen?, asked} = Map.pop(asked, :seen, false)

    case {Share.own?(note), asked[:owner_asked] == true, seen?} do
      {true, false, true} ->
        {:ok, note}

      {true, false, false} ->
        KeptNotice.tell(note)
        {:ok, note}

      _asked_or_nobodys_own ->
        opened_for(note, asked, actor)
    end
  end

  defp opened_for(note, asked, actor) do
    input =
      Map.merge(asked, %{
        note_id: note.id,
        from: Share.place(note),
        asked_by_id: actor && Map.get(actor, :id),
        asked_through: note.added_through
      })

    KnowledgeShareRequest
    |> Ash.Changeset.for_create(:open_for, input,
      tenant: note.site_id,
      authorize?: false,
      context: %{note: note}
    )
    |> Ash.create()
    |> case do
      {:ok, _request} -> {:ok, note}
      {:error, error} -> {:error, error}
    end
  end

  @doc "Whether a person does `changeset` by hand: no agent of the MCP hub and no run."
  @spec by_hand?(Changeset.t()) :: boolean()
  def by_hand?(changeset), do: through(changeset) == :person

  defp origin(%{context: %{shared: %{automation_origin: %{} = origin}}}), do: origin
  defp origin(_changeset), do: %{}

  # The hub's tool names no memory, so its note goes to the writer's own.
  defp by_hub?(%{context: %{shared: %{hub: %{}}}}), do: true
  defp by_hub?(_changeset), do: false

  # A lesson with no writer is the night's proposal (`MishkaAutomation.Learning.Proposals`).
  defp written_through(%{context: %{lesson: true}}, nil), do: :workflow
  defp written_through(changeset, _actor), do: through(changeset)

  # The agent of a hub call and the key or sign-in it came with, by their names of now.
  defp agent(%{context: %{shared: %{hub: %{caller: %{client_name: name} = caller}}}}) do
    Asked.came_as(%{
      "agent" => name,
      "app" => caller.client_app,
      "via" => caller.client_kind && Atom.to_string(caller.client_kind)
    })
    |> then(&(&1 && String.slice(&1, 0, 300)))
  end

  defp agent(_by_hand_or_a_run), do: nil

  defp through(%{context: %{shared: %{hub: %{tool_step: true}, automation_origin: %{}}}}),
    do: :workflow

  defp through(%{context: %{shared: %{hub: %{}}}}), do: :agent
  defp through(%{context: %{shared: %{automation_origin: %{}}}}), do: :workflow
  defp through(_changeset), do: :person

  defp tenant(%{tenant: tenant}) when is_binary(tenant), do: tenant
  defp tenant(changeset), do: Changeset.get_attribute(changeset, :site_id)
end
