# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.Publish do
  @moduledoc """
  Makes the next `MishkaAutomation.Version` of a workflow and lets it run, in the action's own
  transaction. With `source: :draft` it publishes the draft; with `source: :version` it publishes
  the version named by the `:version_id` argument again, which also becomes the draft.

  The definition is built with `MishkaAutomation.Workflow.Definition.builder/1`; when it does not
  build, the action fails with its problems, each an error on `:draft` so a form shows them where
  the Builder does, and nothing is made. A first publish makes a draft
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
         {:ok, definition} <- build(stored, changeset) do
      publish(changeset, Definition.dump(definition), note, context)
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

  defp build(stored, changeset), do: built(Definition.builder(stored), stored, changeset)

  defp built({:ok, definition}, _stored, _changeset), do: {:ok, definition}

  defp built({:error, _errors}, stored, changeset) do
    refused =
      stored
      |> Draft.problems()
      |> Enum.reduce(changeset, &Changeset.add_error(&2, field: :draft, message: message(&1)))

    {:error, refused}
  end

  defp message(%{"step" => step, "message" => message}),
    do: gettext("Step %{step}: %{message}", step: step, message: message)

  defp message(%{"message" => message}), do: message

  defp publish(changeset, stored, note, context) do
    number = next_number(changeset)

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
    |> live(changeset, stored)
  end

  defp live({:ok, version}, changeset, stored) do
    changeset
    |> Draft.put(stored)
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
