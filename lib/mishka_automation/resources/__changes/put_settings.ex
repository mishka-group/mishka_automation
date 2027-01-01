# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.PutSettings do
  @moduledoc """
  What a workflow's Settings tab (#56) saves in its draft (`MishkaAutomation.Workflow.Draft`), where the
  builder reads it. Its steps are never touched: the draft is read again, and held, as the save begins, so one
  the builder saved since the workflow was read is kept.

    * The name and the sentence of what it does, in the draft's `meta`; the sentence changes only when it
      was given. They leave `draft_revision`, as no save of an older draft can undo them.
    * Who answers its cards (`answered_by`), in the draft's `metadata.cards`
      (`MishkaAutomation.Workflow.Answerers`), when other people than the draft's are given. It is a change
      of the draft like one the builder saves: it holds from the next publish, moves `draft_revision`, so a
      save of an older draft is refused, and is itself refused (`Ash.Error.Changes.StaleRecord`) when the
      draft was saved since the workflow was read.

  A save that changed something keeps one line of the activity log in the same transaction
  (`MishkaAutomation.TriggerChange`): who saved it and which settings changed, never their values.
  """

  use Ash.Resource.Change

  require Ash.Query

  alias Ash.Changeset
  alias Ash.Resource.Change.OptimisticLock
  alias MishkaAutomation.Resources.Changes.Draft
  alias MishkaAutomation.Workflow.Answerers
  alias MishkaAutomation.Workflow.Page.SettingsForm

  @impl true
  def change(changeset, _opts, context) do
    draft = changeset.data.draft || %{}
    ids = other_people(Changeset.get_argument(changeset, :answered_by), draft)
    name = {:ok, Changeset.get_attribute(changeset, :name)}

    changeset
    |> Draft.put(draft |> told(name, changeset) |> answered(ids))
    |> stamped(ids, context)
    |> Changeset.before_action(&on_newest(&1, ids))
    |> Changeset.after_action(&logged(&1, &2, ids, context.actor))
  end

  @doc "The ids of the people the workflow of `changeset` names now to answer its cards."
  @spec people(Changeset.t()) :: [String.t()]
  def people(%{data: %{draft: draft}}), do: Answerers.people(draft || %{})

  defp on_newest(%{data: %{draft: read}} = changeset, ids) do
    case newest(changeset) do
      ^read ->
        changeset

      newest ->
        name = Map.fetch(changeset.attributes, :name)
        Draft.put(changeset, (newest || %{}) |> told(name, changeset) |> answered(ids))
    end
  end

  defp newest(%{data: %{id: id, site_id: site_id}, resource: resource}) do
    resource
    |> Ash.Query.filter(id == ^id)
    |> Ash.Query.select([:draft])
    |> Ash.Query.lock(:for_update)
    |> Ash.read_one!(tenant: site_id, authorize?: false)
    |> case do
      nil -> nil
      %{draft: draft} -> draft
    end
  end

  defp logged(changeset, workflow, ids, actor) do
    case changed(changeset, ids) do
      [] -> {:ok, workflow}
      fields -> log(workflow, fields, actor)
    end
  end

  defp log(workflow, fields, actor) do
    line = %{
      workflow_id: workflow.id,
      title: workflow.name,
      kind: :settings_changed,
      fields: fields,
      by_id: actor && Map.get(actor, :id)
    }

    with {:ok, _line} <-
           MishkaAutomation.TriggerChange
           |> Changeset.for_create(:record, line, tenant: workflow.site_id, authorize?: false)
           |> Ash.create() do
      MishkaCmsCore.Activity.Behaviours.UnionSource.changed(workflow.site_id)
      {:ok, workflow}
    end
  end

  defp changed(%{attributes: attributes} = changeset, ids) do
    told = [answered_by: ids != nil, description: new_description?(changeset)]

    for name <- SettingsForm.fields(),
        Keyword.get(told, name, is_map_key(attributes, name)),
        do: to_string(name)
  end

  defp new_description?(%{data: %{draft: draft}} = changeset) do
    case Changeset.fetch_argument(changeset, :description) do
      {:ok, text} -> (text || "") != (Draft.get(draft || %{}, ["meta", "description"]) || "")
      :error -> false
    end
  end

  defp told(draft, name, changeset) do
    meta =
      draft
      |> Draft.get(["meta"])
      |> then(&if(is_map(&1), do: &1, else: %{}))
      |> named(name)
      |> described(Changeset.fetch_argument(changeset, :description))

    Map.put(draft, "meta", meta)
  end

  # An emptied name goes in too, so the workflow's own is not put back and the save is refused.
  defp named(meta, {:ok, name}), do: Map.put(meta, "name", name)
  defp named(meta, :error), do: meta

  defp described(meta, {:ok, text}) when text in [nil, ""], do: Map.delete(meta, "description")
  defp described(meta, {:ok, text}), do: Map.put(meta, "description", text)
  defp described(meta, :error), do: meta

  # nil when nobody was given, or only the people the draft has.
  defp other_people(nil, _draft), do: nil

  defp other_people(ids, draft) do
    ids = Enum.uniq(ids)
    if Enum.sort(ids) != Answerers.people(draft), do: ids
  end

  defp answered(draft, nil), do: draft
  defp answered(draft, ids), do: Answerers.put_people(draft, ids)

  defp stamped(changeset, nil, _context), do: changeset

  defp stamped(changeset, _ids, context),
    do: OptimisticLock.change(changeset, [attribute: :draft_revision], context)
end
