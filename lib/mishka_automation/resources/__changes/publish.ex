# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.Publish do
  @moduledoc """
  Makes the next `MishkaAutomation.Version` of a workflow and lets it run, in the action's own
  transaction. With `source: :draft` it publishes the draft; with `source: :version` it publishes
  the version named by the `:version_id` argument again, which also becomes the draft.

  A draft is compiled and built with `MishkaAutomation.Workflow.Draft.definition/3`, a step that
  sets no tries taking the workflow's `step_retries` ("When a step fails"), a version
  again with `MishkaAutomation.Workflow.Definition.builder/1`; when it does not build, the action
  fails with its problems, each an error on `:draft` so a form shows them where the Builder does,
  and nothing is made. The version stores the definition with its groups and pipes, and the
  workflow's draft becomes the draft it was compiled from (`MishkaAutomation.Workflow.Draft.of/1`). A first publish makes a draft
  workflow active; a paused one stays paused.

  A step that names a connection the site does not have is refused too, by the step's name
  (`MishkaAutomation.Connection.Missing`), and so is one whose tool no run may use here, such as one
  turned off or set to Never, with the way to change it (`MishkaAutomation.Tools.Stopped`): both for
  a draft and for a version published again. A version that is live already stays live.

  The workflow's `run_mode` is written into the version's `limits.run_mode` (a restored version
  keeps its own and the workflow takes it), and `live_mode` follows, so a version keeps the mode
  it was published with (ADR 0017). A memory version is refused, each finding an error on
  `:draft`, when the site does not run memory workflows (`MishkaAutomation.Memory.on?/1`) or a
  step may not run in memory (`MishkaAutomation.Memory.Plan.findings/3`); a published one's plan
  is kept at once (`MishkaAutomation.Memory.Plan.put/1`).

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

  require Ash.Query

  alias Ash.Changeset
  alias MishkaAutomation.Connection.Missing
  alias MishkaAutomation.Memory
  alias MishkaAutomation.Memory.Plan
  alias MishkaAutomation.Resources.Changes.{Draft, Helpers}
  alias MishkaAutomation.Tools.Stopped
  alias MishkaAutomation.Version
  alias MishkaAutomation.Workflow
  alias MishkaAutomation.Workflow.Definition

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
    case checked(changeset, source, context) do
      {:ok, definition, note} -> publish(changeset, definition, note, context)
      {:error, refused} -> refused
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
         :ok <- tools(stored, changeset, context),
         :ok <- memory(definition, stored, changeset),
         do: {:ok, definition, note}
  end

  defp outcome(%Changeset{valid?: true}), do: :published
  defp outcome(%Changeset{}), do: :refused

  defp source(:draft, changeset),
    do: {:ok, changeset.data.draft, Changeset.get_argument(changeset, :note)}

  defp source(:version, changeset) do
    version_id = Changeset.get_argument(changeset, :version_id)

    Version
    |> Ash.Query.filter(id == ^version_id and workflow_id == ^changeset.data.id)
    |> Ash.read_one(tenant: changeset.tenant, authorize?: false)
    |> restored(changeset)
  end

  defp restored({:ok, %Version{} = version}, changeset) do
    note =
      Changeset.get_argument(changeset, :note) ||
        plain("default", gettext_noop("Restored from version {$number}."), number: version.number)

    {:ok, version.definition, note}
  end

  defp restored(_read, changeset) do
    message = gettext("This version is not one of this workflow's.")
    refused = Changeset.add_error(changeset, field: :version_id, message: message)
    {:error, refused}
  end

  defp build(:draft, stored, changeset) do
    retries = Changeset.get_attribute(changeset, :step_retries)
    moded = moded(stored, Changeset.get_attribute(changeset, :run_mode))

    built(
      Workflow.Draft.definition(moded, changeset.tenant, step_retries: retries),
      stored,
      changeset
    )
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

  defp moded(%{} = stored, mode) do
    limits = Map.get(stored, "limits") || %{}
    Map.put(stored, "limits", Map.put(limits, "run_mode", Atom.to_string(mode || :durable)))
  end

  defp moded(stored, _mode), do: stored

  # A step whose connection the site does not have would fail in every run, so it is not published.
  defp connections(stored, changeset) do
    case Missing.steps(stored, changeset.tenant || changeset.data.site_id) do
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
        said =
          for step <- found,
              do: finding(%{step | message: step.message <> ". " <> step.suggestion})

        {:error, refused(changeset, said)}
    end
  end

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
        retry: own_retries(stored)
      )

    case {Memory.on?(site_id), found} do
      {true, []} -> :ok
      {false, _found} -> {:error, refused(changeset, [off()])}
      {true, found} -> {:error, refused(changeset, Enum.map(found, &finding/1))}
    end
  end

  defp memory(_definition, _stored, _changeset), do: :ok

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

  defp publish(changeset, definition, note, context) do
    number = next_number(changeset)
    stored = Definition.dump(definition)

    Version
    |> Changeset.for_create(
      :create,
      %{
        workflow_id: changeset.data.id,
        number: number,
        definition: stored,
        note: note,
        published_by_id: actor_id(context)
      },
      tenant: changeset.tenant,
      authorize?: false
    )
    |> Ash.create()
    |> live(changeset, definition)
  end

  defp live({:ok, version}, changeset, definition) do
    mode = mode(definition)
    cached(mode, version)

    changeset
    |> Draft.put(Workflow.Draft.of(definition))
    |> Changeset.force_change_attributes(%{
      live_version_id: version.id,
      live_mode: mode,
      run_mode: mode,
      unreadable_since: nil,
      unreadable_why: nil
    })
  end

  defp live({:error, error}, changeset, _stored), do: Changeset.add_error(changeset, error)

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

  defp next_number(changeset) do
    Version
    |> Ash.Query.filter(workflow_id == ^changeset.data.id)
    |> Ash.max(:number, tenant: changeset.tenant, authorize?: false)
    |> case do
      {:ok, nil} -> 1
      {:ok, number} -> number + 1
    end
  end

  defp actor_id(%{actor: %{id: id}}), do: id
  defp actor_id(_context), do: nil
end
