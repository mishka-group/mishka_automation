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

  require Ash.Query

  alias Ash.Changeset
  alias MishkaAutomation.Resources.Changes.Draft
  alias MishkaAutomation.Version
  alias MishkaAutomation.Workflow
  alias MishkaAutomation.Workflow.Definition

  @impl true
  def change(changeset, opts, context),
    do: Changeset.before_action(changeset, &span(&1, opts[:source], context))

  defp span(changeset, source, context) do
    metadata = %{site_id: changeset.tenant, workflow_id: changeset.data.id, source: source}

    :telemetry.span([:mishka_cms, :automation_publish], metadata, fn ->
      published = run(changeset, source, context)
      {published, Map.put(metadata, :outcome, outcome(published))}
    end)
  end

  defp run(changeset, source, context) do
    with {:ok, stored, note} <- source(source, changeset),
         {:ok, definition} <- build(source, stored, changeset) do
      publish(changeset, definition, note, context)
    else
      {:error, changeset} -> changeset
    end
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
        gettext("Restored from version %{number}.", number: version.number)

    {:ok, version.definition, note}
  end

  defp restored(_read, changeset) do
    message = gettext("This version is not one of this workflow's.")
    refused = Changeset.add_error(changeset, field: :version_id, message: message)
    {:error, refused}
  end

  defp build(:draft, stored, changeset) do
    retries = Changeset.get_attribute(changeset, :step_retries)

    built(
      Workflow.Draft.definition(stored, changeset.tenant, step_retries: retries),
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

  defp names(%{"groups" => groups}) when is_list(groups),
    do:
      for(%{"key" => key, "name" => name} <- groups, is_binary(name), into: %{}, do: {key, name})

  defp names(_draft), do: %{}

  defp message(%{"step" => step, "message" => message}, _names),
    do: gettext("Step %{step}: %{message}", step: step, message: message)

  defp message(%{"group" => group, "message" => message}, names),
    do:
      gettext("Group %{group}: %{message}", group: Map.get(names, group, group), message: message)

  defp message(%{"pipe" => pipe, "message" => message}, _names),
    do: gettext("Pipe %{pipe}: %{message}", pipe: pipe, message: message)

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
    changeset
    |> Draft.put(Workflow.Draft.of(definition))
    |> Changeset.force_change_attributes(%{
      live_version_id: version.id,
      state: running(changeset.data.state)
    })
  end

  defp live({:error, error}, changeset, _stored), do: Changeset.add_error(changeset, error)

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
