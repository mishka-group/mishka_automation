# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Learning.Evidence do
  @moduledoc """
  What lessons rest on (#423, `MishkaAutomation.LessonEvidence`): kept with the lesson in one write, and added to a
  lesson there is when the same thing happens again. Nothing takes a row away, so a lesson that once rested on words
  from outside the site says so for good.
  """

  require Ash.Query

  alias MishkaAutomation.Guard.Words
  alias MishkaAutomation.Knowledge.Enricher.PrivateShapes
  alias MishkaAutomation.LessonEvidence

  @longest 300

  @doc """
  Keeps `rows` as what `note` rests on: one insert, none for no row. A finding's sentence that holds a key, an
  address or a phone number is left out.
  """
  @spec keep(map(), [map()]) :: :ok | {:error, term()}
  def keep(_note, []), do: :ok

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
      return_errors?: true
    )
    |> case do
      %Ash.BulkResult{status: :success} -> :ok
      %Ash.BulkResult{errors: errors} -> {:error, errors}
    end
  end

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
