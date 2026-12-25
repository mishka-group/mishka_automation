# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.StartRun do
  @moduledoc """
  What a new `MishkaAutomation.Run` copies when it starts: the version it is pinned to (the live
  one, the one that takes a share of the runs when this run is picked for it by its id,
  `MishkaAutomation.Learning.Share`, or for a sandbox run of a never-published draft the draft compiled with `MishkaAutomation.Workflow.Draft.definition/1`, which must build), the
  workflow's level, the number of steps, its time limit (the shorter of the workflow's own
  `max_run_seconds` and the site's, `MishkaAutomation.Settings.Defaults.run_limit/2`) and whether waiting for a person counts against it, and the input, checked by the workflow's own input shape
  (`MishkaAutomation.Schema.cast/2`). Each name the shape refuses is an error on that name of the
  input (`path: [:input]`), so a form draws it under that name. The `file_id` argument (a file picked
  on the form) goes in under the shape's field of the format `file` (`MishkaAutomation.Schema.with_file/3`). A paused or archived workflow starts
  nothing; a draft starts only in the sandbox. With `draft: true` (the builder's Preview) a
  sandbox run of a published workflow runs its draft, not its live version, and keeps that draft
  as a never-published one's does; a run that is not in the sandbox is refused, so the draft never
  acts outside. Before anything is written, the checks before a
  start (`MishkaAutomation.Engine.BeforeStart`: the site switch, plugins) may
  refuse it with their sentence. A live version that no longer builds (its stored definition
  holds what this release of Automation does not read) refuses with a sentence that asks to
  publish the workflow again, and logs a warning naming the workflow, the version and why, once
  (`MishkaAutomation.Workflow.Unreadable`).

  Stand-in answers (`stand_ins`, a step id to `%{"outcome" => ..., "output" => ...}`) are taken
  only by a sandbox run. Each names a step of the definition and one of its step type's outcomes
  or `"error"` (its failure path), and its output is a map (empty when not given); anything else
  is refused on `stand_ins` with a sentence that names the step. They are kept with text keys, as the sandbox reads them
  (`MishkaAutomation.Engine.Sandbox`). With the `ask_people` argument (the builder's "Answer
  people's steps: Ask me") a sandbox run also keeps `%{"mode" => "ask"}` for each step that asks
  a person and has neither a stand-in given nor its own "Answer with my outcome": the sandbox then
  opens its card for the person who started the run, and the run waits for the answer.

  A run begins at one start (`start_key`): the `start_key` argument (Preview, a run by hand), else
  the one its trigger fired (`MishkaAutomation.Resources.Changes.PutTriggerStart`), else the main
  one. Its cursor (`current_step_id`) is put on that start's entry, and `steps_total` counts the
  steps a person made on that start's line (`MishkaAutomation.Workflow.Draft.own_steps/2`). A start the
  definition does not have is refused.

  A run a person starts outside the sandbox takes the site's start lock
  (`MishkaAutomation.Resources.Actions.Fire.lock!/1`) for the rest of its transaction and waits its
  turn (`held`, with `held_for` saying which limit, `Fire.hold/2`) when older runs of the workflow
  wait, or the workflow or the site has no free slot, as a trigger's fire does, emitting
  `Fire.held_event/0` with `trigger_id: nil`, and keeps its place in the workflow's held spell
  in the changeset's `held_spell` context (`:first` or `:behind`), for
  `MishkaAutomation.Resources.Notifiers.TellOwner`. A trigger's run was counted under the same lock by
  its fire.

  Every run made `held` keeps what its start surely needs (`needs`, `MishkaAutomation.Engine.Needs`), and
  one held since that is missing (`held_for: :needs`) marks its workflow as waiting for it.

  The events a trigger gathered and will never start (`MishkaAutomation.Triggers.Gather`) become a
  run that is cancelled in the same transaction (`given_up` in its `automation_trigger` context):
  nothing of it runs, so neither the workflow's state nor the checks before a start refuse it.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext
  import MishkaCmsCore.Localized, only: [plain: 3]

  require Logger

  alias Ash.Changeset
  alias MishkaAutomation.Connection.Skips
  alias MishkaAutomation.Engine.Needs
  alias MishkaAutomation.Learning.Share
  alias MishkaAutomation.Resources.Actions.Fire
  alias MishkaAutomation.Resources.Changes.Draft, as: DraftChange
  alias MishkaAutomation.Resources.Changes.Helpers
  alias MishkaAutomation.Schema
  alias MishkaAutomation.Settings.Defaults
  alias MishkaAutomation.Version
  alias MishkaAutomation.Workflow.{Definition, Draft, Trigger, Unreadable}

  @impl true
  def change(changeset, _opts, context) do
    changeset
    |> Helpers.foreseen(&(&1 |> arranged(context) |> elem(1)))
    |> Changeset.before_action(&start(&1, context))
    |> Changeset.after_action(&told/2)
  end

  defp start(changeset, context) do
    case arranged(changeset, context) do
      {:ok, arranged, workflow, key} ->
        arranged
        |> held(workflow, Changeset.get_attribute(changeset, :sandbox) == true, key)
        |> needing(workflow, key)

      {:error, refused} ->
        refused
    end
  end

  # What the run copies, or why it does not start; it only reads.
  defp arranged(changeset, context) do
    workflow_id = Changeset.get_attribute(changeset, :workflow_id)
    sandbox = Changeset.get_attribute(changeset, :sandbox) == true
    draft? = Changeset.get_argument(changeset, :draft) == true

    with {:ok, found} <- workflow(workflow_id, changeset, context),
         {workflow, changeset} = shared(found, changeset, sandbox or draft?),
         {:ok, stored, version_id} <- pinned(changeset, workflow, sandbox, draft?),
         :ok <- before_start(workflow, changeset, context, sandbox),
         {:ok, definition} <-
           stored |> build(version_id, workflow) |> built(stored, version_id, workflow),
         defaults = Defaults.get(workflow.site_id),
         {:ok, key, entry} <- start_key(definition, changeset),
         :ok <- rights(workflow, definition, key, changeset, context, sandbox),
         {:ok, input} <- input(definition, typed(changeset, definition.inputs), changeset),
         {:ok, stand_ins} <-
           (Changeset.get_attribute(changeset, :stand_ins) || %{})
           |> stand_ins(sandbox, definition)
           |> asked(sandbox and asks?(changeset), definition) do
      arranged =
        Changeset.force_change_attributes(changeset, %{
          version_id: version_id,
          definition: snapshot(version_id, definition),
          level_at_start: workflow.level,
          start_key: key,
          current_step_id: entry.id,
          steps_total: definition |> Draft.own_steps(key) |> length(),
          deadline_at: deadline(workflow.max_run_seconds, defaults),
          waiting_counts: defaults.runs.count_waiting,
          input: input,
          stand_ins: stand_ins
        })

      {:ok, arranged, workflow, key}
    else
      {:error, field, message} ->
        {:error, Changeset.add_error(changeset, field: field, message: message)}

      {:unreadable, message} ->
        {:error, Changeset.add_error(changeset, Unreadable.error(message))}

      {:error, errors} ->
        {:error, Changeset.add_error(changeset, errors)}
    end
  end

  defp held(%{context: %{automation_trigger: %{}}} = changeset, _workflow, _sandbox, _key),
    do: changeset

  defp held(changeset, _workflow, true, _key), do: changeset

  defp held(changeset, workflow, false, key) do
    :ok = Fire.lock!(workflow)

    case Fire.hold(workflow, key) do
      nil ->
        changeset

      {why, spell} ->
        changeset
        |> Changeset.force_change_attributes(%{state: :held, held_for: why, started_at: nil})
        |> Changeset.set_context(%{held_spell: spell})
    end
  end

  # A start that waits, whatever holds it, keeps what it needs; the first that waits for something
  # missing opens the spell its owner is told of.
  defp needing(changeset, workflow, key) do
    case Changeset.get_attribute(changeset, :state) == :held and not given_up?(changeset) do
      true ->
        needs = Needs.of_workflow(workflow, key) ++ refused(changeset, workflow)

        changeset
        |> Changeset.force_change_attribute(:needs, needs)
        |> spell(workflow, needs, Changeset.get_attribute(changeset, :held_for))

      false ->
        changeset
    end
  end

  # Only a trigger's start waits for a refused connection: a person's runs, as ever.
  defp refused(%{context: %{automation_trigger: %{}}}, workflow), do: Skips.needs(workflow)
  defp refused(_changeset, _workflow), do: []

  defp spell(changeset, workflow, needs, :needs) do
    first? = Needs.begin(workflow, waited_for(needs, workflow.site_id))
    Changeset.set_context(changeset, %{held_spell: if(first?, do: :first, else: :behind)})
  end

  defp spell(changeset, _workflow, _needs, _held_for), do: changeset

  # What it needs may be back since the start was held for it, or for those before it. It is kept as
  # waited for all the same: the pass that lets it go finds a workflow by that alone.
  defp waited_for(needs, site_id) do
    case Needs.missing(needs, site_id) do
      missing when missing == %{} -> Map.new(needs, &{&1, :back})
      missing -> missing
    end
  end

  defp told(changeset, %{state: :held} = run) do
    if is_nil(changeset.context[:automation_trigger]) do
      :telemetry.execute(Fire.held_event(), %{}, %{
        site_id: run.site_id,
        workflow_id: run.workflow_id,
        run_id: run.id,
        trigger_id: nil,
        held_for: run.held_for
      })
    end

    {:ok, run}
  end

  defp told(_changeset, run), do: {:ok, run}

  defp start_key(definition, changeset) do
    key =
      Changeset.get_argument(changeset, :start_key) ||
        Changeset.get_attribute(changeset, :start_key) || Trigger.main_key()

    case Definition.start(definition, key) do
      %{} = entry ->
        {:ok, key, entry}

      nil ->
        {:error, :start_key,
         plain("default", gettext_noop("This workflow has no start {$key}."), key: key)}
    end
  end

  # The checks before a run starts (`MishkaAutomation.Engine.BeforeStart`).
  defp before_start(workflow, changeset, context, sandbox) do
    start = %{
      actor: context.actor,
      sandbox: sandbox,
      started_by_kind: Changeset.get_attribute(changeset, :started_by_kind),
      input: Changeset.get_attribute(changeset, :input) || %{}
    }

    case given_up?(changeset) or MishkaAutomation.Engine.BeforeStart.check(workflow, start) do
      passed when passed in [true, :ok] -> :ok
      {:error, sentence} -> {:error, :workflow_id, sentence}
    end
  end

  defp rights(workflow, definition, key, changeset, context, sandbox) do
    who = if changeset.context[:automation_trigger], do: :runs_as, else: :you
    start = %{actor: context.actor, start_key: key, sandbox: sandbox, who: who}

    case given_up?(changeset) or
           MishkaAutomation.Engine.BeforeStart.rights(workflow, definition, start) do
      passed when passed in [true, :ok] -> :ok
      {:error, sentence} -> {:error, :workflow_id, sentence}
    end
  end

  # The shorter of the workflow's own limit and the site's (`MishkaAutomation.Settings.Defaults.run_limit/2`).
  defp deadline(own, defaults) do
    case Defaults.run_limit(own, defaults) do
      nil -> nil
      seconds -> DateTime.add(DateTime.utc_now(), seconds, :second)
    end
  end

  defp build(draft, nil, workflow),
    do: Draft.definition(draft, workflow.site_id, step_retries: workflow.step_retries)

  defp build(stored, _version_id, _workflow), do: Definition.builder(stored)

  defp snapshot(nil, definition), do: Definition.dump(definition)
  defp snapshot(_version_id, _definition), do: nil

  defp workflow(id, changeset, context) do
    id
    |> MishkaAutomation.get_workflow(
      actor: context.actor,
      authorize?: context.authorize? != false,
      tenant: changeset.tenant,
      load: [:live_version]
    )
    |> found()
  end

  defp found({:ok, workflow}), do: {:ok, workflow}

  defp found({:error, _error}),
    do: {:error, :workflow_id, gettext("This workflow is not one you may run.")}

  # A run picked for the version with a share of them starts as if that one were live. One that this release
  # cannot build any more takes no run.
  defp shared(%{state: :active, candidate_version_id: id} = workflow, changeset, false)
       when is_binary(id) do
    changeset = numbered(changeset)

    with false <- given_up?(changeset),
         true <-
           changeset |> Changeset.get_attribute(:id) |> Share.picked?(workflow.candidate_share),
         {:ok, version} <- Ash.get(Version, id, tenant: workflow.site_id, authorize?: false),
         {:ok, _definition} <- Definition.builder(version.definition) do
      {%{workflow | live_version_id: id, live_version: version}, changeset}
    else
      _live -> {workflow, changeset}
    end
  end

  defp shared(workflow, changeset, _sandbox), do: {workflow, changeset}

  # Its id says which version it runs on, so it has one before it is written.
  defp numbered(changeset) do
    case Changeset.get_attribute(changeset, :id) do
      nil -> Changeset.force_change_attribute(changeset, :id, Ash.UUIDv7.generate())
      _id -> changeset
    end
  end

  defp pinned(changeset, workflow, sandbox, draft?) do
    case {given_up?(changeset), workflow.live_version} do
      {true, %{id: id, definition: stored}} -> {:ok, stored, id}
      _starts -> pinned(workflow, sandbox, draft?)
    end
  end

  # A run made only to be kept as one that never started.
  defp given_up?(%{context: %{automation_trigger: %{given_up: true}}}), do: true
  defp given_up?(_changeset), do: false

  defp pinned(_workflow, false, true),
    do: {:error, :sandbox, gettext("Only a sandbox run tries the draft.")}

  defp pinned(%{state: state, draft: draft}, true, true) when state in [:draft, :active, :paused],
    do: {:ok, draft, nil}

  defp pinned(%{state: :active, live_version: %{id: id, definition: stored}}, _sandbox, false),
    do: {:ok, stored, id}

  defp pinned(%{state: :draft, draft: draft}, true, false), do: {:ok, draft, nil}

  defp pinned(%{state: :draft}, false, false),
    do: {:error, :workflow_id, gettext("A draft runs only in the sandbox until it is published.")}

  defp pinned(%{state: :paused}, _sandbox, _draft?),
    do: {:error, :workflow_id, gettext("A paused workflow starts nothing. Turn it on first.")}

  defp pinned(_workflow, _sandbox, _draft?),
    do: {:error, :workflow_id, gettext("An archived workflow starts nothing.")}

  defp stand_ins(given, _sandbox, _definition) when map_size(given) == 0, do: {:ok, %{}}

  defp stand_ins(_given, false, _definition),
    do: {:error, :stand_ins, gettext("Stand-in answers are for a sandbox run only.")}

  defp stand_ins(given, true, definition) do
    Enum.reduce_while(given, {:ok, %{}}, fn {id, answer}, {:ok, kept} ->
      case stand_in(to_string(id), answer, definition) do
        {:ok, checked} -> {:cont, {:ok, Map.put(kept, to_string(id), checked)}}
        {:error, message} -> {:halt, {:error, :stand_ins, message}}
      end
    end)
  end

  defp read_before(step, reads) do
    case Definition.step_type_info(step).kind do
      kind when kind in [:ai, :agent] -> {:ok, %{"mode" => "run", "reads" => reads}}
      _other -> {:error, no_outcome(step.id, [])}
    end
  end

  defp asks?(changeset), do: Changeset.get_argument(changeset, :ask_people) == true

  # Each step that asks a person, with no stand-in given and no answer of its own, asks the person
  # who started the try.
  defp asked({:ok, stand_ins}, true, definition) do
    asked =
      for step <- definition.steps,
          Definition.step_type_info(step).kind == :human,
          not Map.has_key?(stand_ins, step.id),
          not answers?(step.sandbox),
          into: stand_ins,
          do: {step.id, %{"mode" => "ask"}}

    {:ok, asked}
  end

  defp asked(checked, _ask?, _definition), do: checked

  defp answers?(%{mode: "answer"}), do: true
  defp answers?(_sandbox), do: false

  # What a trial's agent is told instead of reading it again; its model is asked (`MishkaAutomation.Evals.Trial`).
  defp stand_in(id, %{"mode" => "run", "reads" => %{} = reads}, definition) do
    case Enum.find(definition.steps, &(&1.id == id)) do
      nil -> {:error, no_step(id)}
      %{} = step -> read_before(step, reads)
    end
  end

  defp stand_in(id, answer, definition) when is_map(answer) do
    outcome = answer |> given(:outcome) |> then(&(&1 && to_string(&1)))
    output = given(answer, :output) || %{}

    with %{} = step <- Enum.find(definition.steps, &(&1.id == id)) || {:error, no_step(id)},
         {:ok, outcomes} <- outcomes(step),
         true <- outcome in outcomes || {:error, no_outcome(id, outcomes)},
         true <-
           is_map(output) ||
             {:error,
              plain("default", gettext_noop("The stand-in output of {$step} must be a map."),
                step: id
              )} do
      {:ok, %{"outcome" => outcome, "output" => output}}
    end
  end

  defp stand_in(id, _answer, _definition),
    do:
      {:error,
       plain(
         "default",
         gettext_noop("The stand-in of {$step} must give an outcome and an output."),
         step: id
       )}

  defp given(answer, key), do: Map.get(answer, Atom.to_string(key), Map.get(answer, key))

  defp outcomes(%{type: type, settings: settings}) do
    {:ok, module} = MishkaAutomation.Plugins.fetch(:step_types, type)
    {:ok, MishkaAutomation.StepType.outcomes(module, settings) ++ ["error"]}
  end

  defp no_step(id),
    do:
      plain("default", gettext_noop("This workflow has no step {$step} to stand in for."),
        step: id
      )

  defp no_outcome(id, outcomes),
    do:
      plain("default", gettext_noop("The stand-in of {$step} must answer one of: {$outcomes}."),
        step: id,
        outcomes: Enum.join(outcomes, ", ")
      )

  # The first problem stands in it, so who has no builder open, an agent, knows what to change.
  defp problems(errors) do
    case DraftChange.listed(errors) do
      [%{"message" => problem} | _more] when is_binary(problem) ->
        plain(
          "default",
          gettext_noop(
            "Its draft has problems; fix them in the builder first. The first one: {$problem}"
          ),
          problem: String.trim_trailing(problem, ".")
        )

      _unsaid ->
        gettext("Its draft has problems; fix them in the builder first.")
    end
  end

  defp built({:ok, definition}, _stored, _version_id, _workflow), do: {:ok, definition}

  defp built({:error, errors}, stored, nil, _workflow),
    do: {:error, :workflow_id, Unreadable.no_step_type(errors, stored) || problems(errors)}

  defp built({:error, errors}, stored, version_id, workflow) do
    if is_nil(workflow.unreadable_since),
      do:
        Logger.warning(
          "workflow #{workflow.id} started nothing: its live version #{version_id} does not build: " <>
            inspect(errors, limit: 8)
        )

    {:unreadable, Unreadable.why(errors, stored)}
  end

  # The input as given, with the file picked on the form under the name that takes one.
  defp typed(changeset, shape) do
    file_id = Changeset.get_argument(changeset, :file_id)
    Schema.with_file(shape, Changeset.get_attribute(changeset, :input) || %{}, file_id)
  end

  # What a trigger heard is kept as it came; what a person typed is read as JSON where the steps
  # read into it.
  defp input(%{inputs: nil}, given, %{context: %{automation_trigger: %{}}}), do: {:ok, given}

  defp input(%{inputs: nil} = definition, given, _changeset) do
    groups = definition |> Definition.dump() |> Definition.input_groups()
    given |> Schema.read_groups(groups) |> input_read()
  end

  defp input(%{inputs: shape}, given, _changeset),
    do: shape |> Schema.cast(given) |> input_read()

  defp input_read({:ok, input}), do: {:ok, input}
  defp input_read({:error, errors}), do: {:error, Enum.map(errors, &input_error/1)}

  defp input_error(%{field: "", message: message}), do: [field: :input, message: message]

  defp input_error(%{field: path, message: message}) do
    [name | _inner] = String.split(path, ".")
    [field: name, path: [:input], message: message]
  end
end
