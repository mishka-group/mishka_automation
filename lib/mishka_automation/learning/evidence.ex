# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Learning.Evidence do
  @moduledoc """
  What lessons rest on (#423, `MishkaAutomation.LessonEvidence`): kept with the lesson in one write, and added to a
  lesson there is when the same thing happens again. Nothing takes a row away, so a lesson that once rested on words
  from outside the site says so for good.

  `tie/2` names that lesson on the findings of the repair, so each leads to the other.
  """

  require Ash.Query

  alias MishkaAutomation.{Finding, LessonEvidence}
  alias MishkaAutomation.Guard.Words
  alias MishkaAutomation.Knowledge.Enricher.PrivateShapes

  @longest 300

  @doc """
  Keeps `rows` as what `note` rests on: one insert, none for no row. A finding's sentence that holds a key, an
  address or a phone number is left out.
  """
  @spec keep(map(), [map()]) :: {:ok, [LessonEvidence.t()]} | {:error, term()}
  def keep(_note, []), do: {:ok, []}

  def keep(%{id: note_id, site_id: site_id}, rows) do
    rows
    |> Enum.map(
      &(&1
        |> Map.put(:note_id, note_id)
        |> Map.update(:said, nil, fn said -> said(said) end))
    )
    |> Ash.bulk_create(LessonEvidence, :keep,
      tenant: site_id,
      authorize?: false,
      return_records?: true,
      return_errors?: true
    )
    |> case do
      %Ash.BulkResult{status: :success, records: kept} -> {:ok, kept}
      %Ash.BulkResult{errors: errors} -> {:error, errors}
    end
  end

  @doc """
  Names `evidence` on the findings its check had repaired in its run, each one on its newest repair. One update for the
  repair of a run, none for any other.
  """
  @spec tie(LessonEvidence.t(), String.t()) :: :ok | {:error, term()}
  def tie(%{kind: :check, run_id: run_id} = evidence, site_id) when is_binary(run_id) do
    Finding
    |> Ash.Query.filter(
      last_run_id == ^run_id and step_id == ^evidence.step_id and check == ^evidence.check and
        check_name == ^evidence.check_name and state == :over and over_why == :fixed
    )
    |> Ash.bulk_update(:tie, %{evidence_id: evidence.id},
      tenant: site_id,
      authorize?: false,
      strategy: [:atomic, :stream],
      notify?: true,
      return_errors?: true
    )
    |> case do
      %Ash.BulkResult{status: :success} -> :ok
      %Ash.BulkResult{errors: errors} -> {:error, errors}
    end
  end

  def tie(_of_no_finding, _site_id), do: :ok

  defp said(text) when is_binary(text) and text != "" do
    case PrivateShapes.shapes(text) do
      [] -> String.slice(text, 0, @longest)
      _private -> nil
    end
  end

  defp said(_none), do: nil

  @doc "What a person's answer on `card` is as evidence, `step_id` the step whose answer it judged."
  @spec of_card(map(), String.t() | nil) :: map()
  def of_card(card, step_id),
    do: %{
      kind: :answer,
      run_id: card.run_id,
      card_id: card.id,
      step_id: step_id,
      outside: Words.from((card.decision || %{})["touched"]) != []
    }

  @doc "Which lessons of `ids` rest on work that had read words from outside the site. One read, none for no lesson."
  @spec outside([String.t()], String.t()) :: MapSet.t(String.t())
  def outside([], _site_id), do: MapSet.new()

  def outside(ids, site_id) do
    LessonEvidence
    |> Ash.Query.filter(outside and note_id in ^ids)
    |> Ash.Query.select([:id, :note_id])
    |> Ash.Query.distinct(:note_id)
    |> Ash.read!(tenant: site_id, authorize?: false)
    |> MapSet.new(& &1.note_id)
  end
end
