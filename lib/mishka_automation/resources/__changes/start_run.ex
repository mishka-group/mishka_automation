# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.StartRun do
  @moduledoc """
  What a new `MishkaAutomation.Run` copies when it starts: the version it is pinned to (the live
  one, or for a sandbox run of a never-published draft the draft compiled with `MishkaAutomation.Workflow.Draft.definition/1`, which must build), the
  workflow's level, the number of steps, its time limit (the workflow's own `max_run_seconds`,
  else the site's, `MishkaAutomation.Settings.Defaults.run_limit/2`) and whether waiting for a person counts against it, and the input, checked by the workflow's own input shape
  (`MishkaAutomation.Schema.cast/2`). Each name the shape refuses is an error on that name of the
  input (`path: [:input]`), so a form draws it under that name. A paused or archived workflow starts
  nothing; a draft starts only in the sandbox. With `draft: true` (the builder's Preview) a
  sandbox run of a published workflow runs its draft, not its live version, and keeps that draft
  as a never-published one's does; a run that is not in the sandbox is refused, so the draft never
  acts outside. Before anything is written, the checks before a
  start (`MishkaAutomation.Engine.BeforeStart`: the site switch, plugins) may
  refuse it with their sentence.

  A run begins at one start (`start_key`): the `start_key` argument (Preview, a run by hand), else
  the one its trigger fired (`MishkaAutomation.Resources.Changes.PutTriggerStart`), else the main
  one. Its cursor (`current_step_id`) is put on that start's entry, and `steps_total` counts the
  steps of that start's line (`MishkaAutomation.Workflow.Definition.line/2`). A start the
  definition does not have is refused.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias MishkaAutomation.Schema
  alias MishkaAutomation.Settings.Defaults
  alias MishkaAutomation.Workflow.{Definition, Draft, Trigger}

  @impl true
  def change(changeset, _opts, context) do
    Changeset.before_action(changeset, &start(&1, context))
  end

  defp start(changeset, context) do
    workflow_id = Changeset.get_attribute(changeset, :workflow_id)
    sandbox = Changeset.get_attribute(changeset, :sandbox) == true
    draft? = Changeset.get_argument(changeset, :draft) == true

    with {:ok, workflow} <- workflow(workflow_id, changeset, context),
         {:ok, stored, version_id} <- pinned(workflow, sandbox, draft?),
         :ok <- before_start(workflow, changeset, context, sandbox),
         {:ok, definition} <- stored |> build(version_id, workflow) |> built(),
         defaults = Defaults.get(workflow.site_id),
         {:ok, key, entry} <- start_key(definition, changeset),
         {:ok, input} <-
           input(definition.inputs, Changeset.get_attribute(changeset, :input) || %{}) do
      Changeset.force_change_attributes(changeset, %{
        version_id: version_id,
        definition: snapshot(version_id, definition),
        level_at_start: workflow.level,
        start_key: key,
        current_step_id: entry.id,
        steps_total: definition |> Definition.line(key) |> MapSet.size(),
        deadline_at: deadline(workflow.max_run_seconds, defaults),
        waiting_counts: defaults.runs.count_waiting,
        input: input
      })
    else
      {:error, field, message} -> Changeset.add_error(changeset, field: field, message: message)
      {:error, errors} -> Changeset.add_error(changeset, errors)
    end
  end

  defp start_key(definition, changeset) do
    key =
      Changeset.get_argument(changeset, :start_key) ||
        Changeset.get_attribute(changeset, :start_key) || Trigger.main_key()

    case Definition.start(definition, key) do
      %{} = entry -> {:ok, key, entry}
      nil -> {:error, :start_key, gettext("This workflow has no start %{key}.", key: key)}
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

    case MishkaAutomation.Engine.BeforeStart.check(workflow, start) do
      :ok -> :ok
      {:error, sentence} -> {:error, :workflow_id, sentence}
    end
  end

  # The workflow's own limit, else the site's (`MishkaAutomation.Settings.Defaults.run_limit/2`).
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
      tenant: changeset.tenant,
      load: [:live_version]
    )
    |> found()
  end

  defp found({:ok, workflow}), do: {:ok, workflow}

  defp found({:error, _error}),
    do: {:error, :workflow_id, gettext("This workflow is not one you may run.")}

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

  defp built({:ok, definition}), do: {:ok, definition}

  defp built({:error, _errors}),
    do: {:error, :workflow_id, gettext("Its draft has problems; fix them in the builder first.")}

  defp input(nil, given), do: {:ok, given}

  defp input(shape, given) do
    case Schema.cast(shape, given) do
      {:ok, input} -> {:ok, input}
      {:error, errors} -> {:error, Enum.map(errors, &input_error/1)}
    end
  end

  defp input_error(%{field: "", message: message}), do: [field: :input, message: message]

  defp input_error(%{field: path, message: message}) do
    [name | _inner] = String.split(path, ".")
    [field: name, path: [:input], message: message]
  end
end
