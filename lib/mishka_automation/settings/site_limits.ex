# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Settings.SiteLimits do
  @moduledoc """
  The limits a site keeps for its Automation, the rows of the Limits part of the Settings page
  (#31). Each row is one value in the core's settings (`MishkaCmsCore.Settings`), for one site, or
  for every site when a master sets it on All sites; `MishkaAutomation.Settings.Defaults` reads them between
  the app config and the `automation:limits` event, so the engine keeps them.

  Automation's own rows:

  | Row | Setting | Shown in | Read by |
  |---|---|---|---|
  | Longest run | `automation.runs.max_seconds` | hours, 0 is no limit | a run as it starts; a workflow's own limit wins |
  | Count time waiting for a person | `automation.runs.count_waiting` | on or off | a run as it starts |
  | Items in one loop | `automation.groups.max_items` | items | a workflow as it is published, for a group that sets none |
  | Starts in one workflow | `automation.groups.max_starts` | starts | a workflow as it is published: its triggers, each with its own line |
  | Keep the journal for | `automation.journal.days` | days | the nightly trim of `MishkaAutomation.RunEvent` |

  ## Another extension's row

  Another extension adds a row on the mishka_installer event `"automation:settings:limits"`,
  handed `%{site_id: site_id, rows: rows}`; a row is a `MishkaAutomation.Settings.SiteLimits.Row` or the map
  its builder takes, and its `key` starts with `automation.` so the same settings area gates it
  (`MishkaAutomation.Hooks.AutomationSettings`). Automation's rows come first, one per `name`:

      defmodule MyExtension.CardLimit do
        use MishkaInstaller.Event.Hook, event: "automation:settings:limits", initial: %{priority: 50}

        @impl true
        def call(%{rows: rows} = data) do
          row = %{name: "my_extension.card_hours", key: "automation.my_extension.card_hours",
                  type: :integer, label: gettext_noop("A decision card ends after"),
                  unit: gettext_noop("hours"), scale: 3600, min: 1, max: 720, default: 24, order: 50}

          {:reply, %{data | rows: rows ++ [row]}}
        end
      end

  A value is shown in the row's unit and stored as `value * scale` (seconds for a time in hours);
  `default` is in the row's unit.

  ## Telemetry

    * `[:mishka_cms, :automation_settings, :saved]` when a site's limits were saved or put back to
      their defaults, with the measurement `:rows` and the metadata `:site_id`, `:actor_id` and
      `:outcome` (`:saved`, `:refused` or `:reset`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Logger

  alias MishkaAutomation.Settings.Defaults
  alias MishkaCmsCore.Settings

  @event MishkaAutomation.Events.settings_limits()
  @saved [:mishka_cms, :automation_settings, :saved]
  @journal_days "automation.journal.days"
  @journal_shipped 90

  defmodule Row do
    @moduledoc """
    One limit of a site, as the Settings page draws it:

      * `name` - unique among the rows; an extension's starts with its name and a dot
      * `key` - the setting it is kept under, starting with `automation.`
      * `type` - `:integer` or `:boolean`
      * `label`, `note`, `unit` - marked with `gettext_noop/1`, translated where drawn
      * `scale` - what one of `unit` is in the stored value (`3600` for hours kept as seconds)
      * `min`, `max` - the range a person may type, in `unit`
      * `default` - the value the engine ships with, in `unit`
      * `order` - where it sits, low first
    """
    use GuardedStruct

    guardedstruct do
      field(:name, String.t(), enforce: true, derives: "validate(string, not_empty)")

      field(:key, String.t(),
        enforce: true,
        derives: "validate(string, not_empty)"
      )

      field(:type, atom(), enforce: true, derives: "validate(enum=Atom[integer::boolean])")
      field(:label, String.t(), enforce: true, derives: "validate(string, not_empty)")
      field(:note, String.t())
      field(:unit, String.t())
      field(:scale, integer(), default: 1, derives: "validate(integer, min_len=1)")
      field(:min, integer())
      field(:max, integer())
      field(:default, any())
      field(:order, integer(), default: 100, derives: "validate(integer)")
    end
  end

  @doc "The event another extension adds a row on."
  @spec event() :: String.t()
  def event, do: @event

  @doc "The telemetry event of a save, see the moduledoc."
  @spec saved_event() :: [atom()]
  def saved_event, do: @saved

  @doc "The settings key of how many days the journal is kept."
  @spec journal_key() :: String.t()
  def journal_key, do: @journal_days

  @doc "How many days `site_id` keeps a run's journal and its steps' logs."
  @spec journal_days(String.t() | nil) :: pos_integer()
  def journal_days(site_id) do
    case Settings.get(@journal_days, nil, site_id) do
      days when is_integer(days) and days > 0 -> days
      _unset -> @journal_shipped
    end
  end

  @doc "Every row of `site_id`'s limits: Automation's first, then each extension's, by `order`."
  @spec rows(String.t() | nil) :: [Row.t()]
  def rows(site_id \\ nil) do
    added =
      case MishkaInstaller.Event.Hook.call(@event, %{site_id: site_id, rows: []}) do
        %{rows: rows} when is_list(rows) -> rows
        _nothing -> []
      end

    (own() ++ Enum.flat_map(added, &built/1))
    |> Enum.uniq_by(& &1.name)
    |> Enum.sort_by(&{&1.order, &1.name})
  end

  defp built(%Row{} = row), do: row |> Map.from_struct() |> built()

  defp built(%{} = entry) do
    case Row.builder(entry) do
      {:ok, %Row{key: "automation." <> _rest} = row} ->
        [row]

      {:ok, row} ->
        Logger.warning("dropped a limit row whose key is not Automation's: #{inspect(row.key)}")
        []

      {:error, errors} ->
        Logger.warning("dropped a malformed limit row #{inspect(entry)}: #{inspect(errors)}")
        []
    end
  end

  defp built(entry) do
    Logger.warning("dropped a malformed limit row #{inspect(entry)}")
    []
  end

  defp own do
    shipped = Defaults.shipped()
    keys = Defaults.setting_keys()

    [
      %Row{
        name: "longest_run",
        key: keys.max_seconds,
        type: :integer,
        label: gettext_noop("Longest run"),
        note:
          gettext_noop(
            "0 is no limit. A workflow's own time limit wins over this one. A run keeps the limit it started with."
          ),
        unit: gettext_noop("hours"),
        scale: 3600,
        min: 0,
        max: 720,
        default: div(shipped.runs.max_seconds, 3600),
        order: 10
      },
      %Row{
        name: "count_waiting",
        key: keys.count_waiting,
        type: :boolean,
        label: gettext_noop("Count time waiting for a person"),
        note:
          gettext_noop(
            "Off: while a run waits for a person's answer its time stands still, and the card keeps its own end time."
          ),
        default: shipped.runs.count_waiting,
        order: 20
      },
      %Row{
        name: "loop_items",
        key: keys.max_items,
        type: :integer,
        label: gettext_noop("Items in one loop"),
        note:
          gettext_noop(
            "For a group that sets none. A workflow takes it when it is published; a group may set a stricter one."
          ),
        unit: gettext_noop("items"),
        min: 1,
        max: shipped.ceilings.max_items,
        default: shipped.groups.max_items,
        order: 30
      },
      %Row{
        name: "starts",
        key: keys.max_starts,
        type: :integer,
        label: gettext_noop("Starts in one workflow"),
        note:
          gettext_noop(
            "How many triggers, each starting its own line, one workflow may have. A workflow with more is not published."
          ),
        unit: gettext_noop("starts"),
        min: 1,
        max: shipped.ceilings.max_starts,
        default: shipped.groups.max_starts,
        order: 35
      },
      %Row{
        name: "journal_days",
        key: @journal_days,
        type: :integer,
        label: gettext_noop("Keep the journal for"),
        note: gettext_noop("Run rows stay; a run's journal and its steps' logs are trimmed."),
        unit: gettext_noop("days"),
        min: 7,
        max: 730,
        default: @journal_shipped,
        order: 60
      }
    ]
  end

  @doc "What each row holds for `site_id`, by name, in its unit: the set value, else its default."
  @spec values([Row.t()], String.t() | nil) :: %{String.t() => term()}
  def values(rows, site_id), do: Map.new(rows, &{&1.name, value(&1, site_id)})

  defp value(%Row{type: :boolean} = row, site_id) do
    case Settings.get(row.key, nil, site_id) do
      set when is_boolean(set) -> set
      _unset -> row.default == true
    end
  end

  defp value(%Row{} = row, site_id) do
    case Settings.get(row.key, nil, site_id) do
      set when is_integer(set) -> div(set, row.scale)
      _unset -> row.default
    end
  end

  @doc """
  What `typed` (by row name) holds, checked against `rows`: `{:ok, values}` in each row's unit, or
  `{:error, refused}`, a sentence for each row that was refused, by name. A row `typed` does not
  name is left out.
  """
  @spec check([Row.t()], map()) :: {:ok, map()} | {:error, %{String.t() => String.t()}}
  def check(rows, typed) do
    checked =
      for row <- rows, Map.has_key?(typed, row.name), into: %{} do
        {row.name, checked(row, typed[row.name])}
      end

    case for({name, {:error, message}} <- checked, into: %{}, do: {name, message}) do
      refused when map_size(refused) == 0 ->
        {:ok, Map.new(checked, fn {name, {:ok, value}} -> {name, value} end)}

      refused ->
        {:error, refused}
    end
  end

  defp checked(%Row{type: :boolean}, value), do: {:ok, value in [true, "true", "on"]}

  defp checked(%Row{} = row, value) do
    with {:ok, number} <- whole(value),
         :ok <- within(row, number) do
      {:ok, number}
    end
  end

  defp whole(value) when is_integer(value), do: {:ok, value}
  defp whole(value) when is_float(value) and trunc(value) == value, do: {:ok, trunc(value)}

  defp whole(value) when is_binary(value) do
    case Integer.parse(String.trim(value)) do
      {number, ""} -> {:ok, number}
      _not_whole -> {:error, gettext("A whole number is needed.")}
    end
  end

  defp whole(_value), do: {:error, gettext("A whole number is needed.")}

  defp within(%Row{min: min, max: max} = row, number)
       when (is_integer(min) and number < min) or (is_integer(max) and number > max),
       do:
         {:error,
          gettext("Between %{min} and %{max} %{unit}.",
            min: min,
            max: max,
            unit: text(row.unit)
          )}

  defp within(_row, _number), do: :ok

  @doc "A row's words (`label`, `note`, `unit`) in the reader's language."
  @spec text(String.t() | nil) :: String.t()
  def text(nil), do: ""
  def text(msgid), do: Gettext.gettext(MishkaCmsCore.Gettext, msgid)

  @doc """
  Saves `typed` (by row name) for `site_id` (nil: every site's) as `actor`, after `check/2`. Only
  the rows whose value changed are written. Answers `{:ok, values}`, `{:error, refused}` with a
  sentence per refused row, or the settings' own error when the actor may not write them.
  """
  @spec save(map(), String.t() | nil, [Row.t()], map()) ::
          {:ok, map()} | {:error, %{String.t() => String.t()} | term()}
  def save(actor, site_id, rows, typed) do
    case check(rows, typed) do
      {:ok, values} ->
        written = changed(rows, values, values(rows, site_id))
        outcome = write(actor, site_id, written)
        announce(site_id, actor, written, outcome(outcome, :saved))
        with :ok <- outcome, do: {:ok, values}

      {:error, refused} ->
        announce(site_id, actor, [], :refused)
        {:error, refused}
    end
  end

  defp changed(rows, values, before) do
    for row <- rows,
        Map.has_key?(values, row.name),
        values[row.name] != before[row.name],
        do: {row, stored(row, values[row.name])}
  end

  @doc """
  Puts every row of `site_id` back to what the engine ships with, as `actor`: each one's value is
  cleared, so the app config holds again.
  """
  @spec reset(map(), String.t() | nil, [Row.t()]) :: :ok | {:error, term()}
  def reset(actor, site_id, rows) do
    written = Enum.map(rows, &{&1, nil})
    outcome = write(actor, site_id, written)
    announce(site_id, actor, written, outcome(outcome, :reset))
    outcome
  end

  defp stored(%Row{type: :boolean}, value), do: value
  defp stored(%Row{scale: scale}, value), do: value * scale

  defp write(actor, site_id, written) do
    Enum.reduce_while(written, :ok, fn {row, value}, :ok ->
      case Settings.put_as(actor, row.key, value, site_id: site_id, category: "automation") do
        {:ok, _value} -> {:cont, :ok}
        {:error, error} -> {:halt, {:error, error}}
      end
    end)
  end

  defp outcome(:ok, done), do: done
  defp outcome(_error, _done), do: :refused

  defp announce(site_id, actor, written, outcome) do
    :telemetry.execute(@saved, %{rows: length(written)}, %{
      site_id: site_id,
      actor_id: actor && Map.get(actor, :id),
      outcome: outcome
    })
  end
end
