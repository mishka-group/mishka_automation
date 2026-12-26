# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.PutUnpublished do
  @moduledoc """
  Keeps on a live `MishkaAutomation.Workflow` whether its draft has changes that are not published
  (`unpublished`), so the Workflows list marks and filters them with no read of their versions.

  The answer is the builder's own, `MishkaAutomation.Builder.Publishing.changed?/1`, asked again by every
  update that writes what a version is built of: the draft, the tries and the way it runs. It costs one
  read of the live version. A new live version is made of the draft, so nothing is left to publish.

  Its hook is added after the action's own, so it reads the draft the action put. A workflow that was
  live before this was kept is said by `fill/0`, which the workflow's `:mark_unpublished` asks when a
  node starts.
  """

  use Ash.Resource.Change

  require Ash.Query

  alias Ash.Changeset
  alias Ash.Error.Changes.StaleRecord
  alias Ash.Error.Invalid
  alias MishkaAutomation.Builder.Publishing
  alias MishkaAutomation.{Version, Workflow}

  @built_of [:draft, :step_retries, :run_mode]
  @batch 50

  @impl true
  def change(changeset, _opts, _context), do: Changeset.before_action(changeset, &put/1)

  defp put(changeset) do
    live = Changeset.get_attribute(changeset, :live_version_id)

    cond do
      Changeset.changing_attribute?(changeset, :live_version_id) ->
        Changeset.force_change_attribute(changeset, :unpublished, if(live, do: false))

      live != nil and Enum.any?(@built_of, &Changeset.changing_attribute?(changeset, &1)) ->
        Changeset.force_change_attribute(changeset, :unpublished, changed?(changeset, live))

      true ->
        changeset
    end
  end

  defp changed?(changeset, live) do
    {:ok, workflow} = Changeset.apply_attributes(changeset, force?: true)
    Publishing.changed?(%{workflow | live_version: version(changeset.data, live)})
  end

  defp version(%{live_version: %Version{id: id, definition: %{}} = version}, id), do: version

  defp version(%{site_id: site_id}, id) do
    Version
    |> Ash.Query.filter(id == ^id)
    |> Ash.Query.select([:id, :number, :definition])
    |> Ash.read_one!(tenant: site_id, authorize?: false)
  end

  @doc "Says it of every live workflow nothing was said of yet, of every site; a second call finds none."
  @spec fill() :: :ok
  def fill do
    Workflow
    |> Ash.Query.for_read(:engine_read, %{}, authorize?: false)
    |> Ash.Query.filter(not is_nil(live_version_id) and is_nil(unpublished))
    |> Ash.Query.load(live_version: [:number, :definition])
    |> Ash.stream!(authorize?: false, batch_size: @batch)
    |> Enum.each(fn workflow ->
      workflow
      |> Changeset.for_update(:keep_unpublished, %{unpublished: Publishing.changed?(workflow)},
        tenant: workflow.site_id,
        authorize?: false
      )
      |> Ash.update()
      |> kept()
    end)
  end

  defp kept({:ok, _workflow}), do: :ok
  defp kept({:error, %Invalid{errors: [%StaleRecord{} | _rest]}}), do: :ok
end
