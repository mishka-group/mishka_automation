# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Bots.Quiet do
  @moduledoc """
  The quiet hours of a team (`quiet` of `MishkaAutomation.BotTeam`): what nobody wrote, a schedule or a signal, waits
  until they end. A person, a guest of a chat and a part another bot handed on still wake a bot.
  """

  alias MishkaAutomation.Knowledge.Sources, as: Clock

  @doc """
  When the quiet hours that hold at `now` end, in UTC, or nil when none do. `:night` is 22:00 to 07:00 and `:weekend`
  Saturday and Sunday, in `zone`.

      iex> until(:night, ~U[2026-12-21 23:10:00Z], "Etc/UTC")
      ~U[2026-12-22 07:00:00Z]
      iex> until(:night, ~U[2026-12-22 05:00:00Z], "Etc/UTC")
      ~U[2026-12-22 07:00:00Z]
      iex> until(:night, ~U[2026-12-22 07:00:00Z], "Etc/UTC")
      nil
      iex> until(:weekend, ~U[2026-12-26 09:00:00Z], "Etc/UTC")
      ~U[2026-12-28 00:00:00Z]
      iex> until(:weekend, ~U[2026-12-28 09:00:00Z], "Etc/UTC")
      nil
      iex> until(:none, ~U[2026-12-26 23:00:00Z], "Etc/UTC")
      nil
  """
  @spec until(atom(), DateTime.t(), String.t()) :: DateTime.t() | nil
  def until(quiet, now, zone), do: ends(quiet, local(now, zone), zone)

  defp ends(:night, %{hour: hour} = at, zone) when hour >= 22, do: morning(at, zone, 1)
  defp ends(:night, %{hour: hour} = at, zone) when hour < 7, do: morning(at, zone, 0)

  defp ends(:weekend, at, zone) do
    case Date.day_of_week(at) do
      day when day >= 6 -> Clock.day_start(at, zone, 8 - day)
      _workday -> nil
    end
  end

  defp ends(_none, _at, _zone), do: nil

  defp morning(at, zone, days) do
    at
    |> DateTime.to_date()
    |> Date.add(days)
    |> DateTime.new(~T[07:00:00], zone)
    |> case do
      {:ok, morning} -> DateTime.shift_zone!(morning, "Etc/UTC")
      _no_such_hour -> at |> Clock.day_start(zone, days) |> DateTime.add(7, :hour)
    end
  end

  defp local(now, zone) do
    case DateTime.shift_zone(now, zone) do
      {:ok, local} -> local
      {:error, _unknown} -> now
    end
  end
end
