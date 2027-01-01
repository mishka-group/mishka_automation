# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepType.Delay do
  @moduledoc """
  Waits, then goes on. The engine keeps the wake time on the run, so a restart in between loses
  nothing; when the time comes it calls the step again with `:resume` in the context, and the
  step goes on as `ok`. Nothing runs while it waits: the run is parked on a `MishkaAutomation.Wait`
  whose own job wakes it (`MishkaAutomation.Engine.Walk`).

  It waits in one of two ways (`mode`):

    * `"for"` (the default): `seconds`, from one second to 30 days.
    * `"until"`: until a time on the site's clock, read in the site's time zone
      (`MishkaAutomation.Run.List.zone/1`): `"HH:MM"` is the next time the clock reads it (today
      when it is still ahead, else tomorrow), `"YYYY-MM-DD HH:MM"` that day and time. A time
      already passed goes on at once. A time a clock change skips is the first moment after it,
      one it repeats is the first of the two (`until_at/3`).

  Either wait still ends by the run's own time limit (`MishkaAutomation.Settings.Defaults`,
  `runs.max_seconds`) when that comes first.
  """

  use MishkaAutomation.StepType,
    key: "delay",
    label: "Wait",
    summary: "Waits for a while, or until a time on the site's clock, then goes on.",
    kind: :auto,
    waits: true,
    effect: :none,
    repeat: :harmless,
    memory: true,
    outcomes: ["ok"],
    settings: MishkaAutomation.StepType.Delay.Settings

  alias MishkaCmsCoreWeb.Forms.GuardedKeys

  @impl MishkaAutomation.StepType
  @doc "Other names people know it by."
  def asked_by, do: "sleep, pause, timer, later, hold"

  defmodule Settings do
    @moduledoc """
    How a delay step waits: for `seconds` (at least a second, at most 30 days), or, with `mode`
    `"until"`, until the clock time `until` (`"HH:MM"` or `"YYYY-MM-DD HH:MM"`) in the site's
    time zone.
    """
    use GuardedStruct
    use Gettext, backend: MishkaCmsCore.Gettext

    guardedstruct authorized_fields: true, main_validator: {__MODULE__, :check} do
      field :mode, String.t(),
        default: "for",
        derives: "sanitize(trim, downcase) validate(enum=String[for::until])"

      field :seconds, integer(),
        derives:
          "sanitize(string_integer) validate(optional=[integer, min_len=1, max_len=2592000])"

      field :until, String.t(),
        derives:
          "sanitize(trim) validate(optional=[string, regex=^(\\d{4}-\\d{2}-\\d{2}[ T])?\\d{2}:\\d{2}$])"
    end

    @doc false
    def check(attrs) do
      case {mode(attrs), Map.get(attrs, :seconds), Map.get(attrs, :until)} do
        {"until", _seconds, until} -> until(attrs, until)
        {_for, seconds, _until} when seconds not in [nil, ""] -> {:ok, attrs}
        _none -> refused(:seconds, gettext("Give how many seconds to wait."))
      end
    end

    defp mode(%{mode: mode}) when is_binary(mode), do: mode |> String.trim() |> String.downcase()
    defp mode(_attrs), do: "for"

    defp until(attrs, until) when is_binary(until) do
      case MishkaAutomation.StepType.Delay.clock(String.trim(until)) do
        {:ok, _clock} -> {:ok, attrs}
        :error -> until(attrs, nil)
      end
    end

    defp until(_attrs, _none),
      do:
        refused(
          :until,
          gettext("Give a time as HH:MM, or a day and time as YYYY-MM-DD HH:MM.")
        )

    defp refused(field, message), do: {:error, %{field: field, action: field, message: message}}
  end

  @impl MishkaAutomation.StepType
  @doc "The words of its Setup's fields."
  def labels,
    do: %{
      mode: gettext("Wait"),
      seconds: gettext("Wait for (seconds)"),
      until: gettext("Wait until (HH:MM, or YYYY-MM-DD HH:MM, on the site's clock)")
    }

  @impl MishkaAutomation.StepType
  @doc "Its Setup: the keys of its settings, its two ways to wait named in words."
  def setup_keys(_context), do: Enum.map(GuardedKeys.keys(Settings), &worded/1)

  defp worded(key) do
    case key[:name] do
      :mode ->
        Keyword.put(key, :options, [
          {gettext("For a while"), "for"},
          {gettext("Until a time"), "until"}
        ])

      _other ->
        key
    end
  end

  @impl MishkaAutomation.StepType
  @doc """
  Whether a step with these stored settings runs in a memory run: a wait for some seconds does
  (held to the site's `memory.max_delay_ms`, `MishkaAutomation.Memory.Plan`); a wait until a time
  on the site's clock does not.
  """
  def memory_of(%{"mode" => "until"}),
    do: {false, gettext("A wait until a clock time does not run in memory: wait some seconds.")}

  def memory_of(_settings), do: true

  @impl MishkaAutomation.StepType
  @doc "Nothing beside the `{{path}}` texts of its settings."
  def reads(_settings), do: []

  @impl Jido.Action
  def run(_params, %{resume: _resume}), do: {:ok, %{outcome: "ok", output: %{}}}

  def run(%{settings: %{mode: "until", until: until}}, context) do
    now = Map.get(context, :now) || DateTime.utc_now()
    at = until_at(until, MishkaAutomation.Run.List.zone(context[:site_id]), now)

    case DateTime.compare(at, now) do
      :gt -> {:ok, %{wait: %{until: at}}}
      _passed -> {:ok, %{outcome: "ok", output: %{}}}
    end
  end

  def run(%{settings: %{seconds: seconds}}, context) do
    now = Map.get(context, :now) || DateTime.utc_now()
    {:ok, %{wait: %{until: DateTime.add(now, seconds, :second)}}}
  end

  @doc """
  The time in UTC a wait until `until` ends, read in `zone` at `now`: `"HH:MM"` is the next time
  the clock reads it after `now` (today, else tomorrow), `"YYYY-MM-DD HH:MM"` (or with a `T`) that
  day and time, which may be past. A zone the server does not know is read as UTC; a time a clock
  change skips is the first moment after it, one it repeats is the first.
  """
  @spec until_at(String.t(), String.t(), DateTime.t()) :: DateTime.t()
  def until_at(until, zone, now) do
    {local, zone} =
      case DateTime.shift_zone(now, zone) do
        {:ok, local} -> {local, zone}
        {:error, _unknown} -> {now, "Etc/UTC"}
      end

    case clock(until) do
      {:ok, {nil, time}} ->
        today = utc(DateTime.to_date(local), time, zone)

        case DateTime.compare(today, now) do
          :gt -> today
          _passed -> utc(Date.add(DateTime.to_date(local), 1), time, zone)
        end

      {:ok, {date, time}} ->
        utc(date, time, zone)
    end
  end

  @doc """
  Reads `until` as `{date or nil, time}`, `:error` when it is not a real `"HH:MM"` or
  `"YYYY-MM-DD HH:MM"`.
  """
  @spec clock(term()) :: {:ok, {Date.t() | nil, Time.t()}} | :error
  def clock(until) when is_binary(until) do
    case String.split(until, ["T", " "]) do
      [time] ->
        with {:ok, time} <- time(time), do: {:ok, {nil, time}}

      [date, time] ->
        with {:ok, date} <- date(date), {:ok, time} <- time(time), do: {:ok, {date, time}}

      _other ->
        :error
    end
  end

  def clock(_until), do: :error

  defp date(text) do
    case Date.from_iso8601(text) do
      {:ok, date} -> {:ok, date}
      {:error, _bad} -> :error
    end
  end

  defp time(text) do
    case Time.from_iso8601(text <> ":00") do
      {:ok, time} when byte_size(text) == 5 -> {:ok, time}
      _bad -> :error
    end
  end

  defp utc(date, time, zone) do
    at =
      case DateTime.new(date, time, zone) do
        {:ok, at} -> at
        {:ambiguous, first, _second} -> first
        {:gap, _before, just_after} -> just_after
      end

    DateTime.shift_zone!(at, "Etc/UTC")
  end
end
