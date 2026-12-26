# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.StaleVersion do
  @moduledoc """
  Live versions of a day before an update of Automation: one of an older shape (`older!/1`), one
  whose step type is gone (`gone!/2`), and one that no longer builds (`make!/1`), as one published before its definition's shape dropped a
  key: its stored `limits` keeps `card_hours`, which `MishkaAutomation.Workflow.Definition` no
  longer reads, so a run of it is refused before it starts.
  """

  # What came to a definition with updates, by its block: the block's own keys, or each item's.
  @later %{
    "limits" => ~w(memory run_mode),
    "groups" => ~w(budget level runs_on),
    "steps" => ~w(checks group_budgets),
    "edges" => ~w(ends_at_cap)
  }

  @doc """
  Writes the live version of `workflow` as it was kept before the fields of `@later` and the
  knowledge block came, past its actions. The workflow and its draft are as they were.
  """
  @spec older!(map()) :: :ok
  def older!(%{live_version_id: id}) when is_binary(id) do
    %{rows: [[definition]]} =
      MishkaAutomation.Repo.query!(
        "SELECT definition FROM mishka_automation_versions WHERE id = $1",
        [Ecto.UUID.dump!(id)]
      )

    MishkaAutomation.Repo.query!(
      "UPDATE mishka_automation_versions SET definition = $2 WHERE id = $1",
      [Ecto.UUID.dump!(id), older(definition)]
    )

    :ok
  end

  defp older(definition) do
    Enum.reduce(@later, Map.delete(definition, "knowledge"), fn {block, keys}, older ->
      Map.update!(older, block, &without(&1, keys))
    end)
  end

  defp without(items, keys) when is_list(items), do: Enum.map(items, &Map.drop(&1, keys))
  defp without(block, keys), do: Map.drop(block, keys)

  @doc "Writes the step type `type` as one no extension adds any more, in `workflow`'s draft and live version."
  @spec gone!(map(), String.t()) :: :ok
  def gone!(%{id: id, live_version_id: version_id}, type) do
    for {table, column, id} <- [
          {"mishka_automation_workflows", "draft", id},
          {"mishka_automation_versions", "definition", version_id}
        ] do
      MishkaAutomation.Repo.query!(
        "UPDATE #{table} SET #{column} = replace(#{column}::text, $2, 'test.gone')::jsonb WHERE id = $1",
        [Ecto.UUID.dump!(id), type]
      )
    end

    :ok
  end

  @doc "Writes the dropped key into the live version of `workflow`, past its actions."
  @spec make!(map()) :: :ok
  def make!(%{live_version_id: id}) when is_binary(id) do
    MishkaAutomation.Repo.query!(
      "UPDATE mishka_automation_versions SET definition = " <>
        "jsonb_set(definition, '{limits,card_hours}', 'null') WHERE id = $1",
      [Ecto.UUID.dump!(id)]
    )

    :ok
  end

  @doc "What the Run now window says for such a version: the problem, in the Audit's words."
  @spec refusal() :: String.t()
  def refusal,
    do: "is not part of a workflow. Remove it from the draft. Correct it in the builder"
end
