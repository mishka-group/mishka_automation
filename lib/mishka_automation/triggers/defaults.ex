# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Triggers.Defaults do
  @moduledoc """
  What a new trigger starts with on a site, and the rules every trigger of the site keeps (#31,
  "Defaults for triggers"). Each value is one key of the core's settings (`MishkaCmsCore.Settings`)
  for the site, under `automation.` so Automation's settings area gates it
  (`MishkaAutomation.Hooks.AutomationSettings`):

  | Name | Setting | Default | Range |
  |---|---|---|---|
  | `timezone` | `automation.triggers.timezone` | `site` | `site`, the site's own time zone, or a zone the server knows (`MishkaAutomation.SiteClock`) |
  | `missed` | `automation.triggers.missed` | `once` | `once`, `skip`, `each` |
  | `signed` | `automation.triggers.signed` | on | a new webhook may not choose "Nothing" |
  | `dedupe_hours` | `automation.triggers.dedupe_hours` | 24 | 1 to 168 |
  | `per_minute` | `automation.triggers.per_minute` | 60 | 1 to 6000 starts of one workflow a minute |
  | `starts_wait_most` | `automation.triggers.starts_wait_most` | 5000 | 100 to 50000 starts of one workflow that wait; past them events and calls are turned away (`MishkaAutomation.Triggers.Waiting`) |
  | `starts_wait_hours` | `automation.triggers.starts_wait_hours` | 24 | 1 to 168 hours a start waits at most |
  | `signal_days` | `automation.triggers.signal_days` | 30 | 1 to 365 days a signal is kept |

  "Same as the site" (`site`) is what a new schedule keeps, so it follows the site when that changes its
  time zone. With a core that has no time zone of a site it is `Etc/UTC`, and the zone named here is the
  one the site's day is read in too.

  ## Telemetry

    * `[:mishka_cms, :automation_triggers, :defaults_saved]` when a site's defaults were saved,
      with the metadata `:site_id` and `:actor_id`.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.SiteClock
  alias MishkaCmsCore.Settings

  @prefix "automation.triggers."
  @saved [:mishka_cms, :automation_triggers, :defaults_saved]

  @shipped %{
    "missed" => "once",
    "signed" => true,
    "dedupe_hours" => 24,
    "per_minute" => 60,
    "starts_wait_most" => 5000,
    "starts_wait_hours" => 24,
    "signal_days" => 30
  }

  @ranges %{
    "dedupe_hours" => 1..168,
    "per_minute" => 1..6000,
    "starts_wait_most" => 100..50_000,
    "starts_wait_hours" => 1..168,
    "signal_days" => 1..365
  }

  @doc "The telemetry event of a save, see the moduledoc."
  @spec saved_event() :: [atom()]
  def saved_event, do: @saved

  @doc "The settings key of one default (`key(\"missed\")` is `automation.triggers.missed`)."
  @spec key(String.t()) :: String.t()
  def key(name), do: @prefix <> name

  @doc "What Automation ships with, by name."
  @spec shipped() :: %{String.t() => term()}
  def shipped, do: Map.put(@shipped, "timezone", timezone())

  defp timezone, do: if(SiteClock.of_core?(), do: SiteClock.same(), else: "Etc/UTC")

  @doc "Every default of `site_id`, by name: its own value, else what Automation ships with."
  @spec all(String.t() | nil) :: %{String.t() => term()}
  def all(site_id), do: Map.new(shipped(), fn {name, _value} -> {name, get(name, site_id)} end)

  @doc "One default of `site_id`."
  @spec get(String.t(), String.t() | nil) :: term()
  def get(name, site_id) do
    shipped = Map.fetch!(shipped(), name)

    case Settings.get(key(name), nil, site_id) do
      nil -> shipped
      value -> kept(name, value, shipped)
    end
  end

  defp kept("signed", value, _shipped) when is_boolean(value), do: value

  defp kept(name, value, _shipped) when name in ["timezone", "missed"] and is_binary(value),
    do: value

  defp kept(name, value, shipped) when is_map_key(@ranges, name) do
    case value in @ranges[name] do
      true -> value
      false -> shipped
    end
  end

  defp kept(_name, _value, shipped), do: shipped

  @doc """
  Checks `typed` (by name) against each default's range: `{:ok, values}` or `{:error, refused}`, a
  sentence for each value that was refused, by name.
  """
  @spec check(map()) :: {:ok, map()} | {:error, %{String.t() => String.t()}}
  def check(typed) do
    {values, refused} =
      typed
      |> Enum.filter(fn {name, _value} -> name == "timezone" or is_map_key(@shipped, name) end)
      |> Enum.reduce({%{}, %{}}, fn {name, value}, {values, refused} ->
        case checked(name, value) do
          {:ok, kept} -> {Map.put(values, name, kept), refused}
          {:error, message} -> {values, Map.put(refused, name, message)}
        end
      end)

    if refused == %{}, do: {:ok, values}, else: {:error, refused}
  end

  defp checked("signed", value), do: {:ok, value in [true, "true", "on"]}

  defp checked("missed", value) when value in ["once", "skip", "each"], do: {:ok, value}
  defp checked("missed", _value), do: {:error, gettext("Pick one of the choices.")}

  defp checked("timezone", value) do
    case SiteClock.known?(value) do
      true -> {:ok, value}
      false -> {:error, gettext("This server does not know that time zone.")}
    end
  end

  defp checked(name, value) do
    range = @ranges[name]

    with {number, ""} <- Integer.parse(to_string(value) |> String.trim()),
         true <- number in range do
      {:ok, number}
    else
      _refused ->
        {:error, gettext("Between {$min} and {$max}.", min: range.first, max: range.last)}
    end
  end

  @doc """
  Saves `typed` for `site_id` as `actor`, after `check/1`; only the values that changed are
  written. Answers `{:ok, values}`, `{:error, refused}`, or the settings' own error when the actor
  may not write them.
  """
  @spec save(map(), String.t() | nil, map()) :: {:ok, map()} | {:error, term()}
  def save(actor, site_id, typed) do
    with {:ok, values} <- check(typed),
         :ok <- write(actor, site_id, values) do
      :telemetry.execute(@saved, %{}, %{site_id: site_id, actor_id: actor && Map.get(actor, :id)})
      {:ok, values}
    end
  end

  defp write(actor, site_id, values) do
    before = all(site_id)

    values
    |> Enum.reject(fn {name, value} -> before[name] == value end)
    |> Enum.reduce_while(:ok, fn {name, value}, :ok ->
      case Settings.put_as(actor, key(name), value, site_id: site_id, category: "automation") do
        {:ok, _value} -> {:cont, :ok}
        {:error, error} -> {:halt, {:error, error}}
      end
    end)
  end
end
