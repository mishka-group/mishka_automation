# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.Publish do
  @moduledoc """
  Makes the next `MishkaAutomation.Version` of a workflow and lets it run, in the action's own
  transaction. With `source: :draft` it publishes the draft; with `source: :version` it publishes
  the version named by the `:version_id` argument again, which also becomes the draft.

  Neither moves the workflow's level: the version and the draft take the one the workflow has now, so
  an earlier version never brings back the level it was published at, up or down, past the ledger.

  A draft is compiled and built with `MishkaAutomation.Workflow.Draft.definition/3`, a step that
  sets no tries taking the workflow's `step_retries` ("When a step fails"), a version
  again with `MishkaAutomation.Workflow.Definition.builder/1`; when it does not build, the action
  fails with its problems, each an error on `:draft` so a form shows them where the Builder does,
  and nothing is made. The version stores the definition with its groups and pipes, and the
  workflow's draft becomes the draft it was compiled from (`MishkaAutomation.Workflow.Draft.of/1`). A first publish makes a draft
  workflow active; a paused one stays paused.

  A step that names a connection the site does not have is refused too, by the step's name
  (`MishkaAutomation.Connection.Missing`), and so is one that calls an address inside this network
  (`MishkaAutomation.StepType.Net.Inside`), one whose tool no run may use here, such as one
  turned off or set to Never, with the way to change it (`MishkaAutomation.Tools.Stopped`), and one that
  runs a workflow that is archived, gone or was never published (`MishkaAutomation.Workflow.Called`), and one
  that names a machine that takes no work of the workflow's project, where no API model may do the step
  instead (`MishkaAutomation.Coding.Machines.Named`), and an email none of the people it names could get
  (`MishkaAutomation.StepType.SendEmail.Recipients.nobody/3`): each for a draft and for a version published again. A version that is live already stays live.

  The workflow's `run_mode` is written into the version's `limits.run_mode` (a restored version
  keeps its own and the workflow takes it), and `live_mode` follows, so a version keeps the mode
  it was published with (ADR 0017). A memory version is refused, each finding an error on
  `:draft`, when the site does not run memory workflows (`MishkaAutomation.Memory.on?/1`) or a
  step may not run in memory (`MishkaAutomation.Memory.Plan.findings/3`); a published one's plan
  is kept at once (`MishkaAutomation.Memory.Plan.put/1`). One whose start answers a CMS event is
  refused with what keeps it from answering, or when another live workflow answers the event already
  (`MishkaAutomation.Triggers.Answering`).

  A draft that sends its models something else than the live version does waits for its examples
  (`MishkaAutomation.Evals.Publish`): one they stop, or one they did not check, is refused with a
  sentence on `:examples`, unless `unchecked` says to publish it without the check or `anyway` gives the
  reason of a master or the site's owner. The version keeps what they said (`evals`), and the run that
  tried it becomes its suite's own result. An earlier version published again waits for none. With
  `tell` the owner and the people who answer its cards hear of it
  (`MishkaAutomation.Workflow.PublishNotice`).

  A draft that is what the version with a share of the runs does (`MishkaAutomation.VersionShare`) makes that
  version live and no new one, so it keeps its number; any other publish ends the share.

  The version is made with `authorize?: false` inside this change: the workflow action has already
  been authorized for the actor, and `MishkaAutomation.Version`'s own `:create` refuses every
  caller, so a version exists only through a publish or a restore. The lookup of the next number
  and of a restored version reads the same way, for the same workflow.

  ## Telemetry

  `[:mishka_cms, :automation_publish, :start | :stop | :exception]` around each publish or
  restore, with `:site_id`, `:workflow_id` and `:source` (`:draft` or `:version`); `:stop` adds
  `:outcome`, `:published` or `:refused`.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext
  import MishkaCmsCore.Localized, only: [plain: 3]

  import Ash.Expr, only: [expr: 1]

  require Ash.Query

  alias Ash.Changeset
  alias MishkaAutomation.Coding.Machines.Named
  alias MishkaAutomation.Connection.Missing
  alias MishkaAutomation.Engine.ChangedAnswers
  alias MishkaAutomation.Evals.{Provide, Publish}
  alias MishkaAutomation.Learning.Share
  alias MishkaAutomation.Memory
  alias MishkaAutomation.Memory.Plan
  alias MishkaAutomation.Resources.Changes.{Draft, Helpers}
  alias MishkaAutomation.StepType.Net.Inside
  alias MishkaAutomation.StepType.SendEmail.Recipients
  alias MishkaAutomation.Tools.Stopped
  alias MishkaAutomation.Triggers.Answering
  alias MishkaAutomation.Version
  alias MishkaAutomation.Workflow
  alias MishkaAutomation.Workflow.{Called, Definition, Handed, PublishNotice}
  alias MishkaCmsCore.Activity.Behaviours.UnionSource

  @impl true
  def change(changeset, opts, context) do
    changeset
    |> AshStateMachine.transition_state(running(changeset.data.state))
    |> Helpers.foreseen(&foreseen(&1, opts[:source], context))
    |> Changeset.before_action(&span(&1, opts[:source], context))
  end

  defp span(changeset, source, context) do
    metadata = %{site_id: changeset.tenant, workflow_id: changeset.data.id, source: source}

    :telemetry.span([:mishka_cms, :automation_publish], metadata, fn ->
      published = run(changeset, source, context)
      {published, Map.put(metadata, :outcome, outcome(published))}
    end)
  end

  defp run(changeset, source, context) do
    with {:ok, definition, note} <- checked(changeset, source, context),
         newest = newest(changeset, definition),
         {:ok, looked} <- examples(source, changeset, definition, newest, context) do
      publish(
        changeset,
        %{definition: definition, note: note, newest: newest, looked: looked},
        context
      )
    else
      {:error, refused} -> refused
    end
  end

  @doc """
  The draft of `workflow` built as a publish by `actor` would build it, or the sentences of what refuses it. Its
  examples are not asked here.
  """
  @spec ready(Workflow.t(), map() | nil) :: {:ok, Definition.t()} | {:error, [String.t()]}
  def ready(workflow, actor) do
    workflow
    |> Changeset.new()
    |> Changeset.set_tenant(workflow.site_id)
    |> checked(:draft, %{actor: actor})
    |> case do
      {:ok, definition, _note} -> {:ok, definition}
      {:error, refused} -> {:error, Enum.map(refused.errors, & &1.message)}
    end
  end

  # The draft it would run on, with a version nobody keeps, so that the step types that are off
  # (`MishkaAutomation.Resources.Changes.StepTypesOn`) are read from it too.
  defp foreseen(changeset, source, context) do
    case checked(changeset, source, context) do
      {:ok, definition, _note} ->
        changeset
        |> Draft.put(Workflow.Draft.of(definition))
        |> Changeset.force_change_attribute(:live_version_id, Ash.UUID.generate())

      {:error, refused} ->
        refused
    end
  end

  # Everything that refuses a publish; it only reads.
  defp checked(changeset, source, context) do
    with {:ok, stored, note} <- source(source, changeset),
         {:ok, definition} <- build(source, stored, changeset),
         :ok <- connections(stored, changeset),
         :ok <- addresses(stored, changeset),
         :ok <- tools(stored, changeset, context),
         :ok <- called(stored, changeset),
         :ok <- handed(definition, changeset),
         :ok <- machines(stored, changeset),
         :ok <- mails(stored, changeset),
         :ok <- memory(definition, stored, changeset),
         :ok <- answering(definition, changeset, context),
         do: {:ok, definition, note}
  end

  defp outcome(%Changeset{valid?: true}), do: :published
  defp outcome(%Changeset{}), do: :refused

  defp source(:draft, changeset),
    do: {:ok, at_level(changeset.data.draft, changeset), Changeset.get_argument(changeset, :note)}

  defp source(:version, changeset) do
    version_id = Changeset.get_argument(changeset, :version_id)

    Version
    |> Ash.Query.filter(id == ^version_id and workflow_id == ^changeset.data.id)
    |> Ash.read_one(tenant: changeset.tenant, authorize?: false)
    |> restored(changeset)
  end

  # No publish moves the level: only its own recorded actions do.
  defp at_level(stored, changeset),
    do: Draft.in_block(stored, "limits", "level", Changeset.get_attribute(changeset, :level))

  defp restored({:ok, %Version{candidate: true}}, changeset) do
    message = gettext("This version was never live, so there is nothing to go back to.")
    {:error, Changeset.add_error(changeset, field: :version_id, message: message)}
  end

  defp restored({:ok, %Version{} = version}, changeset) do
    note =
      Changeset.get_argument(changeset, :note) ||
        plain("default", gettext_noop("Restored from version {$number}."), number: version.number)

    {:ok, at_level(version.definition, changeset), note}
  end

  defp restored(_read, changeset) do
    message = gettext("This version is not one of this workflow's.")
    refused = Changeset.add_error(changeset, field: :version_id, message: message)
    {:error, refused}
  end

  defp build(:draft, stored, changeset) do
    held = [
      step_retries: Changeset.get_attribute(changeset, :step_retries),
      run_mode: Changeset.get_attribute(changeset, :run_mode) || :durable
    ]

    stored |> Workflow.Draft.definition(changeset.tenant, held) |> built(stored, changeset)
  end

  defp build(:version, stored, changeset),
    do: built(Definition.builder(stored), stored, changeset)

  defp built({:ok, definition}, _stored, _changeset), do: {:ok, definition}

  # a group's problem is said with the group's name, which the admin sees on the canvas
  defp built({:error, errors}, stored, changeset) do
    names = names(stored)

    refused =
      errors
      |> Draft.listed()
      |> Enum.reduce(
        changeset,
        &Changeset.add_error(&2, field: :draft, message: message(&1, names))
      )

    {:error, refused}
  end

  # A step whose connection the site does not have would fail in every run, so it is not published.
  defp connections(stored, changeset) do
    case Missing.steps(stored, changeset.tenant || changeset.data.site_id) do
      [] -> :ok
      found -> {:error, refused(changeset, Enum.map(found, &finding/1))}
    end
  end

  # Nor is one whose own address every run would refuse.
  defp addresses(stored, changeset) do
    case Inside.steps(stored) do
      [] -> :ok
      found -> {:error, refused(changeset, Enum.map(found, &finding/1))}
    end
  end

  # A step whose tool is off, Never or a person's only would fail in every run too.
  defp tools(stored, changeset, context) do
    site_id = changeset.tenant || changeset.data.site_id

    case Stopped.of_workflow(stored, site_id, changeset.data.id, context.actor) do
      [] ->
        :ok

      found ->
        {:error, refused(changeset, Enum.map(found, &with_way_out/1))}
    end
  end

  # A step that runs a workflow that is archived, gone or was never published gets no run past it.
  defp called(stored, changeset) do
    site_id = changeset.tenant || changeset.data.site_id

    case stored |> Called.steps(site_id, changeset.data.id) |> Enum.filter(& &1.holds?) do
      [] -> :ok
      found -> {:error, refused(changeset, Enum.map(found, &with_way_out/1))}
    end
  end

  # A step that reads what its start never hands would fail in each of its runs.
  defp handed(definition, changeset) do
    case definition |> Handed.findings() |> Enum.filter(& &1.holds?) do
      [] -> :ok
      found -> {:error, refused(changeset, Enum.map(found, &with_way_out/1))}
    end
  end

  # A step whose machine takes no work of this project any more gets nothing done, unless an API model may.
  defp machines(stored, changeset) do
    site_id = changeset.tenant || changeset.data.site_id

    case stored
         |> Named.steps(site_id, Changeset.get_attribute(changeset, :project_id))
         |> Enum.filter(& &1.holds?) do
      [] -> :ok
      found -> {:error, refused(changeset, Enum.map(found, &finding/1))}
    end
  end

  # An email that none of the people it names could get would fail in every run.
  defp mails(stored, changeset) do
    site_id = changeset.tenant || changeset.data.site_id

    case Recipients.nobody(stored, site_id, changeset.data.id) do
      [] -> :ok
      found -> {:error, refused(changeset, Enum.map(found, &with_way_out/1))}
    end
  end

  defp with_way_out(step),
    do: finding(%{step | message: step.message <> ". " <> step.suggestion})

  # A memory version is published only on a site that runs them, and only when every step may
  # run in memory at the workflow's level (`MishkaAutomation.Memory.Plan.findings/3`, the
  # Audit's "Run mode" rules).
  defp memory(%{limits: %{run_mode: "memory"}} = definition, stored, changeset) do
    site_id = changeset.tenant || changeset.data.site_id

    found =
      definition
      |> Definition.dump()
      |> Plan.findings(site_id,
        level: Changeset.get_attribute(changeset, :level),
        retry: own_retries(stored),
        workflow_id: changeset.data.id
      )

    case {Memory.on?(site_id), found} do
      {true, []} -> :ok
      {false, _found} -> {:error, refused(changeset, [off()])}
      {true, found} -> {:error, refused(changeset, Enum.map(found, &finding/1))}
    end
  end

  defp memory(_definition, _stored, _changeset), do: :ok

  # A version whose start answers a CMS event is held to what the action that waits for it can bear
  # (`MishkaAutomation.Triggers.Answering`), for the triggers added beside the builder's too.
  defp answering(definition, changeset, context) do
    %{id: id, state: state} = changeset.data
    site_id = changeset.tenant || changeset.data.site_id
    triggers = Answering.triggers(site_id, id)

    extra =
      for %{workflow_id: ^id, from_draft: false, settings: settings} <- triggers, do: settings

    events = Answering.events(definition) ++ Enum.map(extra, & &1["event"])

    twice =
      if running(state) == :active,
        do: Answering.twice(events, triggers, id, context.actor),
        else: []

    case Answering.refusals(Answering.findings(definition, site_id, extra)) ++ twice do
      [] -> :ok
      found -> {:error, refused(changeset, Enum.map(found, &finding(named(&1, definition))))}
    end
  end

  defp named(%{step: id} = found, definition) do
    %{name: name} = Enum.find(definition.steps, &(&1.id == id))
    %{found | step: name || id}
  end

  defp named(found, _definition), do: found

  defp own_retries(%{"steps" => steps}) when is_list(steps),
    do:
      for(
        %{"id" => id, "retry" => %{"max_attempts" => _tries} = retry} <- steps,
        into: %{},
        do: {id, retry}
      )

  defp own_retries(_stored), do: %{}

  defp off,
    do:
      gettext(
        "Memory runs are off for this site: a master turns them on in Automation's Settings, Memory runs."
      )

  defp finding(%{id: id, name: name, message: message}),
    do: finding(%{step: name || id, message: message})

  defp finding(%{step: step, message: message}) when is_binary(step),
    do: plain("default", gettext_noop("Step {$step}: {$message}"), step: step, message: message)

  defp finding(%{message: message}), do: message

  defp refused(changeset, messages),
    do: Enum.reduce(messages, changeset, &Changeset.add_error(&2, field: :draft, message: &1))

  defp names(%{"groups" => groups}) when is_list(groups),
    do:
      for(%{"key" => key, "name" => name} <- groups, is_binary(name), into: %{}, do: {key, name})

  defp names(_draft), do: %{}

  defp message(%{"step" => step, "message" => message}, _names),
    do: plain("default", gettext_noop("Step {$step}: {$message}"), step: step, message: message)

  defp message(%{"group" => group, "message" => message}, names),
    do:
      plain("default", gettext_noop("Group {$group}: {$message}"),
        group: Map.get(names, group, group),
        message: message
      )

  defp message(%{"pipe" => pipe, "message" => message}, _names),
    do: plain("default", gettext_noop("Pipe {$pipe}: {$message}"), pipe: pipe, message: message)

  defp message(%{"message" => message}, _names), do: message

  # What its examples say of the draft, and the sentence that holds it when they do.
  defp examples(:version, _changeset, _definition, _newest, _context), do: {:ok, nil}

  defp examples(:draft, changeset, definition, newest, context) do
    given = %{
      unchecked: Changeset.get_argument(changeset, :unchecked),
      anyway: Changeset.get_argument(changeset, :anyway)
    }

    looked = Publish.look(changeset.data, definition, live_steps(newest))

    case Publish.refusal(looked, given, context.actor) do
      nil -> {:ok, {looked, given}}
      sentence -> {:error, Changeset.add_error(changeset, field: :examples, message: sentence)}
    end
  end

  # Not read for a draft with no step that asks a model (`newest/2`).
  defp live_steps(%{definition: %{"steps" => _steps} = definition}), do: definition
  defp live_steps(_none), do: nil

  defp publish(changeset, %{definition: definition, looked: looked} = made, context) do
    said = %{note: made.note, published_by_id: actor_id(context), evals: kept(looked)}

    changeset
    |> version(Definition.dump(definition), said, made.newest)
    |> live(changeset, definition)
    |> own_result(looked)
    |> told(looked)
  end

  defp version(changeset, stored, said, newest) do
    opts = [tenant: changeset.tenant, authorize?: false]

    case candidate(changeset.data, opts) do
      %Version{definition: ^stored} = version ->
        version |> Changeset.for_update(:go_live, said, opts) |> Ash.update()

      _another ->
        made = %{
          workflow_id: changeset.data.id,
          number: if(newest, do: newest.last + 1, else: 1),
          definition: stored
        }

        Version |> Changeset.for_create(:create, Map.merge(said, made), opts) |> Ash.create()
    end
  end

  defp candidate(%{candidate_version_id: nil}, _opts), do: nil
  defp candidate(%{candidate_version_id: id}, opts), do: Ash.get!(Version, id, opts)

  defp kept(nil), do: nil
  defp kept({looked, given}), do: Publish.kept(looked, given)

  # The run that tried the draft is what its suite says of the version that is live now.
  defp own_result(
         %{valid?: true} = changeset,
         {%{run: %{state: :apart, why: why} = run}, _given}
       )
       when why in ["publish", "model"] do
    Changeset.after_action(changeset, fn _changeset, workflow ->
      with {:ok, _run} <-
             run
             |> Changeset.for_update(:published, %{}, tenant: run.site_id, authorize?: false)
             |> Ash.update(),
           do: {:ok, workflow}
    end)
  end

  defp own_result(changeset, _looked), do: changeset

  # The open activity logs of the site hear of one that went live anyway
  # (`MishkaAutomation.Activity.PublishedAnyway`).
  defp told(changeset, looked) do
    case kept(looked) do
      %{"anyway" => _reason} ->
        Changeset.after_action(changeset, fn _changeset, workflow ->
          UnionSource.changed(workflow.site_id)
          {:ok, workflow}
        end)

      _in_order ->
        changeset
    end
  end

  # "Tell the owner and the people who answer its cards" (`MishkaAutomation.Workflow.PublishNotice`).
  defp tell(changeset, version) do
    case Changeset.get_argument(changeset, :tell) do
      true ->
        Changeset.after_action(changeset, fn _changeset, workflow ->
          :ok = PublishNotice.tell(workflow, version)
          {:ok, workflow}
        end)

      _silent ->
        changeset
    end
  end

  defp live({:ok, version}, changeset, definition) do
    mode = mode(definition)
    cached(mode, version)

    changeset
    |> Changeset.after_action(fn _changeset, workflow ->
      :ok = ChangedAnswers.published(workflow.id, workflow.site_id)
      :ok = shared(changeset.data, version)
      {:ok, workflow}
    end)
    |> tell(version)
    |> Draft.put(Workflow.Draft.of(definition))
    |> Changeset.force_change_attributes(%{
      live_version_id: version.id,
      candidate_version_id: nil,
      candidate_share: nil,
      live_mode: mode,
      run_mode: mode,
      unreadable_since: nil,
      unreadable_why: nil
    })
  end

  defp live({:error, error}, changeset, _stored), do: Changeset.add_error(changeset, error)

  defp shared(%{candidate_version_id: nil}, _version), do: :ok
  defp shared(workflow, version), do: Share.published(workflow.id, version.id, workflow.site_id)

  defp mode(%{limits: %{run_mode: "memory"}}), do: :memory
  defp mode(_definition), do: :durable

  # A memory version's plan is kept as it is published, so its first run builds nothing.
  defp cached(:memory, version) do
    case Plan.build(version) do
      {:ok, plan} -> Plan.put(plan)
      {:error, _found} -> nil
    end
  end

  defp cached(:durable, _version), do: nil

  defp running(:draft), do: :active
  defp running(state), do: state

  # The newest that was live, with its steps when a model is asked, and the newest number of all (`last`).
  defp newest(changeset, definition) do
    fields = if(asks_model?(definition), do: [:number, :definition], else: [:number])

    Version
    |> Ash.Query.filter(workflow_id == ^changeset.data.id and not candidate)
    |> Ash.Query.sort(number: :desc)
    |> Ash.Query.limit(1)
    |> Ash.Query.select([:id | fields])
    |> Ash.Query.calculate(:last, :integer, expr(max(workflow.versions, field: :number)))
    |> Ash.read_one!(tenant: changeset.tenant, authorize?: false)
    |> case do
      nil -> nil
      newest -> Map.put(newest, :last, newest.calculations.last)
    end
  end

  defp asks_model?(definition) do
    types = Provide.step_types()
    Enum.any?(definition.steps, &(&1.type in types))
  end

  defp actor_id(%{actor: %{id: id}}), do: id
  defp actor_id(_context), do: nil
end
