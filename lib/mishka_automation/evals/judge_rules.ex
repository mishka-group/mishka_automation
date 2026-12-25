# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.JudgeRules do
  @moduledoc """
  What a site lets its judge do (#333, "Rules for a judge" on the Checks page):

    * `mark`: the share of its judged rules an answer must meet, 0.5 to 1; under it is a fail;
    * `stops_from`: how sure the judge's record must be before its word counts, in 100. It starts at
      `least/0`, 80, and can be raised to 95, never set lower.

  Kept as one of Automation's settings (`MishkaAutomation.Settings.Store`), read from memory.
  """

  alias MishkaAutomation.Settings.Store

  @key "automation.evals.judge"
  @mark 0.8
  @least 80
  @most 95

  @typedoc "The rules of a site's judge."
  @type t :: %{mark: float(), stops_from: 80..95}

  @doc "The settings key they are kept under."
  @spec key() :: String.t()
  def key, do: @key

  @doc "The lowest `stops_from` a site may set."
  @spec least() :: 80
  def least, do: @least

  @doc "The rules of the judge of `site_id`: its own, else All sites', else what Automation ships with."
  @spec of(String.t() | nil) :: t()
  def of(site_id) do
    kept = Store.map(@key, site_id)
    %{mark: mark(kept["mark"]), stops_from: stops_from(kept["stops_from"])}
  end

  defp mark(mark) when is_number(mark) and mark >= 0.5 and mark <= 1, do: mark / 1
  defp mark(_unset), do: @mark

  defp stops_from(share) when is_integer(share) and share in @least..@most, do: share
  defp stops_from(_unset), do: @least

  @doc "Keeps the rules for `site_id` as `actor`, who must hold Automation's settings area."
  @spec put(map(), String.t() | nil, t()) :: {:ok, term()} | {:error, term()}
  def put(actor, site_id, %{mark: mark, stops_from: share})
      when mark >= 0.5 and mark <= 1 and share in @least..@most,
      do: Store.put(actor, site_id, @key, %{"mark" => mark, "stops_from" => share})
end
