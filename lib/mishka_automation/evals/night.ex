# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Night do
  @moduledoc """
  When a site's suites run by themselves (#329, "When they run" on the Evals page,
  `MishkaAutomation.Evals.Page.WhenForm`): each night, at which hour of the site's own time zone, and after a
  tool or a plugin changed (`MishkaAutomation.Evals.AfterChange`). All on, the night at 02:00 for $3 at most,
  unless the site says otherwise. `tell` says who hears of a night that fell
  (`MishkaAutomation.Evals.NightNotice`): the owner of the part unless changed. Kept as one of Automation's settings
  (`MishkaAutomation.Settings.Store`), read from memory.

  `MishkaAutomation.EvalSuite :nightly` looks each hour which sites' night it is (`due?/2`) and starts
  their full run (`MishkaAutomation.Evals.FullRuns.nights/1`).
  """

  alias MishkaAutomation.Settings.Store
  alias MishkaAutomation.Triggers.Defaults

  @key "automation.evals.night"
  @hours 0..23
  @shipped 2
  @cap Decimal.new(3)
  @stale_days 7

  @tells ~w(owner site both)a

  @typedoc "A site's night: whether its suites run, the hour they start at, what they may cost together, in US dollars, and who is told when one fell; and whether they run after a tool (`on_tool?`) or a plugin (`on_plugin?`) changed."
  @type night :: %{
          on?: boolean(),
          hour: 0..23,
          cap: Decimal.t(),
          tell: :owner | :site | :both,
          on_tool?: boolean(),
          on_plugin?: boolean()
        }

  @doc "The settings key a site's night is kept under."
  @spec key() :: String.t()
  def key, do: @key

  @doc "The night of `site_id`: its own, else All sites', else what Automation ships with."
  @spec of(String.t() | nil) :: night()
  def of(site_id) do
    kept = Store.map(@key, site_id)

    %{
      on?: kept["on"] != false,
      hour: hour(kept["hour"]),
      cap: cap(kept["cap"]),
      tell: Enum.find(@tells, :owner, &(to_string(&1) == kept["tell"])),
      on_tool?: kept["tool"] != false,
      on_plugin?: kept["plugin"] != false
    }
  end

  defp cap(kept) when is_binary(kept) do
    case Decimal.parse(kept) do
      {%Decimal{coef: number} = cap, ""} when is_integer(number) -> cap
      _none -> @cap
    end
  end

  defp cap(_unset), do: @cap

  defp hour(hour) when hour in @hours, do: hour
  defp hour(_unset), do: @shipped

  @doc "Keeps `night` for `site_id` as `actor`, who must hold Automation's settings area."
  @spec put(map(), String.t() | nil, map()) :: {:ok, term()} | {:error, term()}
  def put(actor, site_id, %{on?: on?, hour: hour} = night) when hour in @hours do
    cap = night |> Map.get(:cap, @cap) |> Decimal.to_string(:normal)
    tell = night |> Map.get(:tell, :owner) |> to_string()

    Store.put(actor, site_id, @key, %{
      "on" => on?,
      "hour" => hour,
      "cap" => cap,
      "tell" => tell,
      "tool" => Map.get(night, :on_tool?, true),
      "plugin" => Map.get(night, :on_plugin?, true)
    })
  end

  @doc "After how many days a night asks again although nothing changed: a provider can change a model behind its name."
  @spec stale_days() :: pos_integer()
  def stale_days, do: @stale_days

  @doc "The time zone the hour is said in: the site's own."
  @spec zone(String.t() | nil) :: String.t()
  def zone(site_id), do: Defaults.get("timezone", site_id)

  @doc "Whether the night run of `site_id` starts in the hour of `now`."
  @spec due?(String.t(), DateTime.t()) :: boolean()
  def due?(site_id, now) do
    case of(site_id) do
      %{on?: true, hour: hour} -> hour(site_id, now) == hour
      _off -> false
    end
  end

  @doc "The hour it is on `site_id` at `now`, in its own time zone."
  @spec hour(String.t() | nil, DateTime.t()) :: 0..23
  def hour(site_id, now), do: local(now, zone(site_id)).hour

  defp local(now, zone) do
    case DateTime.shift_zone(now, zone) do
      {:ok, local} -> local
      {:error, _unknown} -> now
    end
  end

  @doc """
  An hour as the page says it.

      iex> MishkaAutomation.Evals.Night.clock(2)
      "02:00"
  """
  @spec clock(0..23) :: String.t()
  def clock(hour), do: "#{hour |> to_string() |> String.pad_leading(2, "0")}:00"
end
