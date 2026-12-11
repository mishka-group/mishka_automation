# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.Helpers do
  @moduledoc """
  Small pure functions the changes of the resources share: a card's end and reminder times, the
  refusal of a level answer, and whether a person asks inside their own site.
  """

  @doc """
  The earlier of a time and a limit; with no limit (`nil`) the time stays.

      iex> at = ~U[2026-12-09 10:00:00Z]
      iex> MishkaAutomation.Resources.Changes.Helpers.earliest(at, nil)
      ~U[2026-12-09 10:00:00Z]
      iex> MishkaAutomation.Resources.Changes.Helpers.earliest(at, ~U[2026-12-09 09:00:00Z])
      ~U[2026-12-09 09:00:00Z]
  """
  @spec earliest(DateTime.t(), DateTime.t() | nil) :: DateTime.t()
  def earliest(at, nil), do: at
  def earliest(at, limit), do: if(DateTime.compare(at, limit) == :gt, do: limit, else: at)

  @doc """
  When a card's reminder is due: the card's settings (`remind_after`, in minutes) after `now`;
  `nil` when the settings ask for no reminder (`0`).

      iex> now = ~U[2026-12-09 10:00:00Z]
      iex> MishkaAutomation.Resources.Changes.Helpers.remind_at(now, %{remind_after: 30})
      ~U[2026-12-09 10:30:00Z]
      iex> MishkaAutomation.Resources.Changes.Helpers.remind_at(now, %{remind_after: 0})
      nil
  """
  @spec remind_at(DateTime.t(), %{:remind_after => non_neg_integer(), optional(atom()) => term()}) ::
          DateTime.t() | nil
  def remind_at(_now, %{remind_after: 0}), do: nil
  def remind_at(now, %{remind_after: minutes}), do: DateTime.add(now, minutes * 60, :second)

  @doc "The error a change returns when a level answer is refused, with the sentence the person reads."
  @spec refuse_answer(String.t()) :: {:error, Exception.t()}
  def refuse_answer(message) do
    {:error, Ash.Error.Changes.InvalidAttribute.exception(field: :answer, message: message)}
  end

  @doc """
  Whether a person may act in a site: nobody may not, a master (no `site_id`) may in every site,
  and a site's person only in their own.

      iex> alias MishkaAutomation.Resources.Changes.Helpers
      iex> Helpers.own_site?(nil, "site-1")
      false
      iex> Helpers.own_site?(%{site_id: nil}, "site-1")
      true
      iex> Helpers.own_site?(%{site_id: "site-1"}, "site-2")
      false
  """
  @spec own_site?(%{:site_id => term(), optional(atom()) => term()} | nil, term()) :: boolean()
  def own_site?(nil, _tenant), do: false
  def own_site?(%{site_id: nil}, _tenant), do: true
  def own_site?(%{site_id: site_id}, tenant), do: site_id == tenant
end
