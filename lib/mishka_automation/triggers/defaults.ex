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
  | `writer_day` | `automation.triggers.writer_day` | 20 | 0 to 100000 messages of one writer from outside a day |
  | `known_day` | `automation.triggers.known_day` | 200 | 0 to 100000 messages a day of a writer the site knows |
  | `door_day` | `automation.triggers.door_day` | 1000 | 0 to 1000000 messages through one door a day |
  | `letters` | `automation.triggers.letters` | 50000 | 0 to 50000 letters of one message |
  | `same_text` | `automation.triggers.same_text` | 3 | 0 to 1000 times one writer's same text is taken in a day |
  | `new_account_days` | `automation.triggers.new_account_days` | 0 | 0 to 365 days an account must be old |
  | `money_day` | `automation.triggers.money_day` | 0 | 0 to 100000 US dollars a door may spend on models a day |

  The last seven are of words from outside (`MishkaAutomation.Guard.Limits`): 0 is no limit, and a trigger may hold its own.

  "Same as the site" (`site`) is what a new schedule keeps, so it follows the site when that changes its
  time zone.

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
    "timezone" => SiteClock.same(),
    "missed" => "once",
    "signed" => true,
    "dedupe_hours" => 24,
    "per_minute" => 60,
    "starts_wait_most" => 5000,
    "starts_wait_hours" => 24,
    "signal_days" => 30,
    "writer_day" => 20,
    "known_day" => 200,
    "door_day" => 1000,
    "letters" => 50_000,
    "same_text" => 3,
    "new_account_days" => 0,
    "money_day" => 0
  }

  @ranges %{
    "dedupe_hours" => 1..168,
    "per_minute" => 1..6000,
    "starts_wait_most" => 100..50_000,
    "starts_wait_hours" => 1..168,
    "signal_days" => 1..365,
    "writer_day" => 0..100_000,
    "known_day" => 0..100_000,
    "door_day" => 0..1_000_000,
    "letters" => 0..50_000,
    "same_text" => 0..1000,
    "new_account_days" => 0..365,
    "money_day" => 0..100_000
  }

  @doc "The telemetry event of a save, see the moduledoc."
  @spec saved_event() :: [atom()]
  def saved_event, do: @saved

  @doc "The settings key of one default (`key(\"missed\")` is `automation.triggers.missed`)."
  @spec key(String.t()) :: String.t()
  def key(name), do: @prefix <> name

  @doc "What Automation ships with, by name."
  @spec shipped() :: %{String.t() => term()}
  def shipped, do: @shipped

  @doc "Every default of `site_id`, by name: its own value, else what Automation ships with."
  @spec all(String.t() | nil) :: %{String.t() => term()}
  def all(site_id), do: Map.new(@shipped, fn {name, _value} -> {name, get(name, site_id)} end)

  @doc "One default of `site_id`."
  @spec get(String.t(), String.t() | nil) :: term()
  def get(name, site_id) do
    shipped = Map.fetch!(@shipped, name)

    case Settings.get(key(name), nil, site_id) do
      nil -> shipped
      value -> kept(name, value, shipped)
    end
  end

  defp kept("signed", value, _shipped) when is_boolean(value), do: value

  defp kept(name, value, _shipped) when name in ["timezone", "missed"] and is_binary(value),
    do: value

  defp kept("money_day", value, _shipped) when is_number(value) and value >= 0, do: value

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
      |> Enum.filter(fn {name, _value} -> is_map_key(@shipped, name) end)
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

    with {number, ""} <- value |> to_string() |> String.trim() |> parsed(name),
         true <- number >= range.first and number <= range.last do
      {:ok, number}
    else
      _refused ->
        {:error, gettext("Between {$min} and {$max}.", min: range.first, max: range.last)}
    end
  end

  # Money may have cents; a whole number of dollars stays whole.
  defp parsed(text, "money_day") do
    with {number, rest} <- Float.parse(text),
         do: {if(trunc(number) == number, do: trunc(number), else: number), rest}
  end

  defp parsed(text, _name), do: Integer.parse(text)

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
