# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.KnowledgeCaptureStart do
  @moduledoc """
  What `MishkaAutomation.KnowledgeCapture :start` (and `:master_start`) does before a capture is
  kept: the source must capture and take the input (`MishkaAutomation.Knowledge.Capture.checked/2`,
  no fetch is made), only the keys a source reads are kept, the person is its `by`, and the kind is
  the source's. Before it is written, one read: a capture of the person that still runs refuses
  it ("It is being captured. One moment."), and the memory and the workflow it offers first must
  be of its site (`one_at_a_time: false` leaves the first read out, for a source's captures,
  which queue behind each other). Once written its job is queued
  (`AshOban.run_trigger/3`), with the person as its actor.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias Ash.Changeset
  alias MishkaAutomation.Knowledge.Capture
  alias MishkaAutomation.KnowledgeCapture

  @impl true
  def change(changeset, opts, %{actor: %{id: actor_id} = actor}) do
    key = Changeset.get_attribute(changeset, :source)
    given = Changeset.get_argument(changeset, :input) || %{}

    case Capture.checked(key, given) do
      {:ok, %{source: source}} ->
        changeset
        |> Changeset.force_change_attribute(
          :input,
          given
          |> Capture.input(source.inputs)
          |> Map.new(fn {k, v} -> {Atom.to_string(k), v} end)
        )
        |> Changeset.force_change_attribute(:kind, source.kind)
        |> Changeset.force_change_attribute(:by_id, actor_id)
        |> one_at_a_time(Keyword.get(opts, :one_at_a_time, true), actor_id)
        |> Changeset.before_action(&offered_here/1)
        |> Changeset.after_action(fn _changeset, capture ->
          AshOban.run_trigger(capture, :run, tenant: capture.site_id, actor: actor)
          {:ok, capture}
        end)

      {:error, sentence} ->
        Changeset.add_error(changeset, field: field(key), message: sentence)
    end
  end

  def change(changeset, _opts, _context),
    do: Changeset.add_error(changeset, field: :source, message: gettext("Sign in to capture."))

  defp one_at_a_time(changeset, true, actor_id),
    do: Changeset.before_action(changeset, &one_at_a_time(&1, actor_id))

  defp one_at_a_time(changeset, false, _actor_id), do: changeset

  defp one_at_a_time(changeset, actor_id) do
    KnowledgeCapture
    |> Ash.Query.filter(by_id == ^actor_id and state == :running and is_nil(knowledge_source_id))
    |> Ash.exists?(tenant: changeset.tenant, authorize?: false)
    |> case do
      true ->
        Changeset.add_error(changeset,
          field: :source,
          message: gettext("It is being captured. One moment.")
        )

      false ->
        changeset
    end
  end

  # The memory and the workflow a capture offers first are of its own site, or it is refused:
  # one read each, only when one is named.
  defp offered_here(%{valid?: false} = changeset), do: changeset

  defp offered_here(changeset) do
    [
      {:memory_id, MishkaAutomation.KnowledgeMemory,
       gettext("Pick a project memory of this site.")},
      {:workflow_id, MishkaAutomation.Workflow, gettext("Pick a workflow of this site.")}
    ]
    |> Enum.reduce(changeset, fn {field, resource, sentence}, changeset ->
      case Changeset.get_attribute(changeset, field) do
        nil -> changeset
        id -> here(changeset, resource, id, field, sentence)
      end
    end)
  end

  defp here(changeset, resource, id, field, sentence) do
    resource
    |> Ash.Query.filter(id == ^id)
    |> Ash.exists?(tenant: changeset.tenant, authorize?: false)
    |> case do
      true -> changeset
      false -> Changeset.add_error(changeset, field: field, message: sentence)
    end
  end

  defp field("link"), do: :url
  defp field("file"), do: :media_id
  defp field(key) when key in ["text", "chat_message"], do: :text
  defp field(_key), do: :source
end
