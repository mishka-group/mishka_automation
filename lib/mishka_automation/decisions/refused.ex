# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Decisions.Refused do
  @moduledoc """
  What an answer of the page editor's assistant says of a card of it that nobody said yes to (#412): who said
  no to what and why, or that nobody answered in time.
  """
  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias MishkaAutomation.{People, Wait}

  @doc "The reason of a No pressed in the talk, which asks for none: a refusal needs words, and the model reads them."
  @spec sentence() :: String.t()
  def sentence, do: plain("default", gettext_noop("The person said no to this."), [])

  @doc """
  Why a part of the run `run_id` of the site `site_id` was not done: its newest card nobody said yes to, in a
  sentence, or nil. At most two reads.
  """
  @spec why_not(String.t(), String.t()) :: String.t() | nil
  def why_not(run_id, site_id) do
    Wait
    |> Ash.Query.for_read(:engine_read, %{}, tenant: site_id, authorize?: false)
    |> Ash.Query.filter(run_id == ^run_id and kind == :decision)
    |> Ash.Query.filter(state == :expired or answer_kind == :rejected)
    |> Ash.Query.sort(inserted_at: :desc)
    |> Ash.Query.limit(1)
    |> Ash.read_one!()
    |> why()
  end

  defp why(nil), do: nil

  defp why(%{state: :expired} = card),
    do:
      plain("default", gettext_noop("Nobody answered in time, so this was not done: {$what}."),
        what: what(card)
      )

  defp why(%{answered_by_id: id, answer: answer} = card) do
    said = sentence()

    case {[id] |> People.by_id(nil) |> Map.get(id), answer["note"]} do
      {nil, _note} ->
        plain("default", gettext_noop("A person said no, so this was not done: {$what}."),
          what: what(card)
        )

      {%{name: name}, ^said} ->
        plain("default", gettext_noop("{$name} said no, so this was not done: {$what}."),
          name: name,
          what: what(card)
        )

      {%{name: name}, note} ->
        plain(
          "default",
          gettext_noop("{$name} said no, so this was not done: {$what}. The reason: {$why}"),
          name: name,
          what: what(card),
          why: note |> to_string() |> String.slice(0, 500)
        )
    end
  end

  # What a yes would have run, as the card said it.
  defp what(%{decision: decision, title: title}) do
    case for %{"text" => text} <- List.wrap(decision["next"]), do: text do
      [] -> title
      texts -> Enum.join(texts, ", ")
    end
  end
end
