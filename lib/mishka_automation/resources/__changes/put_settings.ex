# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.PutSettings do
  @moduledoc """
  What a workflow's Settings tab (#56) saves in its draft (`MishkaAutomation.Workflow.Draft`), where the
  builder reads it. Its steps are never touched.

    * The name and the sentence of what it does, in the draft's `meta`; the sentence changes only when it
      was given. They leave `draft_revision`, as no save of an older draft can undo them.
    * Who answers its cards (`answered_by`), in the draft's `metadata.cards`
      (`MishkaAutomation.Workflow.Answerers`), when other people than the draft's are given. It is a change
      of the draft like one the builder saves: it holds from the next publish, moves `draft_revision`, so a
      save of an older draft is refused, and is itself refused (`Ash.Error.Changes.StaleRecord`) when the
      draft was saved since the workflow was read.
  """

  use Ash.Resource.Change

  require Ash.Expr

  alias Ash.Changeset
  alias MishkaAutomation.Resources.Changes.Draft
  alias MishkaAutomation.Workflow.Answerers

  @impl true
  def change(changeset, _opts, _context) do
    draft = changeset.data.draft || %{}

    meta =
      draft
      |> Draft.get(["meta"])
      |> then(&if(is_map(&1), do: &1, else: %{}))
      |> Map.put("name", Changeset.get_attribute(changeset, :name))
      |> described(Changeset.fetch_argument(changeset, :description))

    answered(
      changeset,
      Map.put(draft, "meta", meta),
      Changeset.get_argument(changeset, :answered_by)
    )
  end

  @doc "The ids of the people the workflow of `changeset` names now to answer its cards."
  @spec people(Changeset.t()) :: [String.t()]
  def people(%{data: %{draft: draft}}), do: Answerers.people(draft || %{})

  defp described(meta, {:ok, text}) when text in [nil, ""], do: Map.delete(meta, "description")
  defp described(meta, {:ok, text}), do: Map.put(meta, "description", text)
  defp described(meta, :error), do: meta

  defp answered(changeset, draft, nil), do: Draft.put(changeset, draft)

  defp answered(changeset, draft, ids) do
    ids = Enum.uniq(ids)

    case Enum.sort(ids) == Answerers.people(draft) do
      true -> Draft.put(changeset, draft)
      false -> changeset |> Draft.put(Answerers.put_people(draft, ids)) |> moved()
    end
  end

  defp moved(%{data: %{draft_revision: read}} = changeset) do
    changeset
    |> Changeset.filter(Ash.Expr.expr(draft_revision == ^read))
    |> Changeset.atomic_update(:draft_revision, Ash.Expr.expr(draft_revision + 1))
  end
end
