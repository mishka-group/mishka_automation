# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Run.Export do
  @moduledoc """
  The file of a `MishkaAutomation.RunExport`: one line for each run of its range that its maker
  reads, newest first, as CSV (with a header line) or JSON lines (one object for each run).

  Every line holds the run's own columns, `run`, `workflow`, `project`, `state`, `started_at`,
  `finished_at` and `time`, then the columns of each group the maker chose:

  | Group | Columns |
  |---|---|
  | `steps` "Steps" | `steps_done`, `steps_total`, `at_step` |
  | `cost` "Cost" | `cost` in US dollars, `model_calls`, `unpriced_calls` |
  | `started_by` "Who started it" | `started_by`, `started_by_kind` |
  | `io` "Inputs and outputs" | `input`, `output` (as JSON) |

  A call to a model with no known price adds nothing to `cost`: with `unpriced_calls` above 0 it is
  the least the run cost.

  ## Column groups of other extensions

  A plugin on `"automation:export:columns"` adds a group to the list it is handed, a
  `MishkaAutomation.Run.Export.Group` or the map `Group.builder/1` takes; its key starts with its
  extension's name and a dot, and the first group of a key wins:

      defmodule MyExtension.ExportColumns do
        use MishkaInstaller.Event.Hook, event: "automation:export:columns", initial: %{priority: 50}

        @impl true
        def call(%{groups: groups} = data) do
          group = %{
            key: "my_extension.channel",
            label: "Channel",
            columns: ["channel"],
            values: {MyExtension.ExportColumns, :values}
          }

          {:reply, %{data | groups: groups ++ [group]}}
        end

        def values(run), do: [run.started_by_label]
      end

  `values` is called with each run and answers one value for each of its `columns`; `loads` is
  what the runs load for it. A run comes with its own columns but `definition`, `input`, `data`
  and `error`, which a group names in its `loads` when it shows them.

  A spreadsheet runs a cell that starts with `=`, `+`, `-` or `@` as a formula, so such a cell of
  the CSV is written with a `'` before it.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Engine.Lines
  alias MishkaAutomation.{People, Project, Run, Workflow}
  alias MishkaAutomation.Resources.Calculations.StartedByText
  alias MishkaAutomation.Run.List, as: RunList
  alias MishkaAutomation.SiteClock
  alias MishkaAutomationWeb.Run.Words

  @event MishkaAutomation.Events.export_columns()
  @kept_days 7
  @batch 1_000
  @heavy [:definition, :input, :data, :error]

  defmodule Group do
    @moduledoc """
    One group of columns of a runs file (`MishkaAutomation.Run.Export`): its `key`, its `label`
    (marked with `gettext_noop/1`, translated where it is drawn), its `columns`, what the runs
    load for it (`loads`) and `values`, `{module, function}` called with a run.
    """

    use GuardedStruct

    guardedstruct do
      field(:key, String.t(),
        enforce: true,
        derives: "sanitize(trim) validate(string, not_empty)"
      )

      field(:label, String.t(),
        enforce: true,
        derives: "sanitize(trim) validate(string, not_empty)"
      )

      field(:columns, list(), enforce: true, derives: "validate(list)")
      field(:loads, list(), default: [], derives: "validate(list)")
      field(:values, {module(), atom()}, enforce: true)
    end
  end

  @doc "The mishka_installer event another extension adds a column group on."
  @spec event() :: String.t()
  def event, do: @event

  @types %{csv: "text/csv", jsonl: "application/jsonl"}

  @doc """
  The file of a made `export`, for the core's `MishkaCmsCoreWeb.DownloadController` (the route in
  `MishkaAutomationWeb.Routes`): its body, `runs-<range>-<day>.<format>` and its type; `:error`
  while it is being made or once it failed.
  """
  @spec file(MishkaAutomation.RunExport.t()) ::
          {:ok, %{body: binary(), filename: String.t(), content_type: String.t()}} | :error
  def file(%MishkaAutomation.RunExport{state: :ready, body: body} = export)
      when is_binary(body) do
    day = SiteClock.text(export.inserted_at, "%Y-%m-%d", export.site_id)

    {:ok,
     %{
       body: body,
       filename: "runs-#{export.range}-#{day}.#{export.format}",
       content_type: Map.fetch!(@types, export.format)
     }}
  end

  def file(_export), do: :error

  @doc "When a file made now is deleted: in 7 days."
  @spec expires_at() :: DateTime.t()
  def expires_at, do: DateTime.add(DateTime.utc_now(), @kept_days, :day)

  @doc "The keys of the groups that are on until the maker picks others: the steps and the cost."
  @spec usual() :: [String.t()]
  def usual, do: ["steps", "cost"]

  @doc "Every column group, the core's first, one per key."
  @spec groups() :: [Group.t()]
  def groups do
    added =
      case MishkaInstaller.Event.Hook.call(@event, %{groups: []}) do
        %{groups: groups} when is_list(groups) -> groups
        _nothing -> []
      end

    (core() ++ Enum.flat_map(added, &built/1))
    |> Enum.uniq_by(& &1.key)
  end

  defp built(%Group{} = group), do: [group]

  defp built(%{} = entry) do
    case Group.builder(entry) do
      {:ok, group} -> [group]
      _error -> []
    end
  end

  defp built(_entry), do: []

  defp core do
    [
      %Group{
        key: "steps",
        label: gettext_noop("Steps"),
        columns: ["steps_done", "steps_total", "at_step"],
        values: {__MODULE__, :steps}
      },
      %Group{
        key: "cost",
        label: gettext_noop("Cost"),
        columns: ["cost", "model_calls", "unpriced_calls"],
        loads: [:cost, :model_calls, :unpriced_calls],
        values: {__MODULE__, :cost}
      },
      %Group{
        key: "started_by",
        label: gettext_noop("Who started it"),
        columns: ["started_by", "started_by_kind"],
        values: {__MODULE__, :started_by}
      },
      %Group{
        key: "io",
        label: gettext_noop("Inputs and outputs"),
        columns: ["input", "output"],
        loads: [:input, :data],
        values: {__MODULE__, :io}
      }
    ]
  end

  @doc "The groups as the export form's \"With\" offers them."
  @spec options() :: [{String.t(), String.t()}]
  def options, do: Enum.map(groups(), &{Gettext.gettext(MishkaCmsCore.Gettext, &1.label), &1.key})

  @doc false
  def steps(run), do: [run.steps_done, run.steps_total, run.current_step_name]

  @doc false
  def cost(run),
    do: [Decimal.to_string(run.cost, :normal), run.model_calls, run.unpriced_calls]

  @doc false
  def started_by(run), do: [run.started_by_text, run.started_by_kind]

  @doc false
  def io(run), do: Enum.map([run.input, run.data], &(&1 |> shown() |> Jason.encode!()))

  @doc """
  A run's data as it leaves the engine, in a file or a hub tool's answer: a value under a name that
  reads like a secret is `"[hidden]"` (`MishkaAutomation.Engine.Lines.received/1`).
  """
  @spec shown(term()) :: term()
  def shown(data), do: Lines.received(data)

  @doc """
  The file of `export` for `actor` (its maker): `{body, count}`. The runs are read as the maker:
  a site user's through `:export` on their site, a master's through `:master_export`, kept to the
  export's site, or every site's for an export made on All sites. They come a thousand at a
  time, each page with what the file shows and nothing else: the run's own columns (its heavy
  `definition`, `input`, `data` and `error` only when a group names them in its `loads`), its
  workflow with its project, its step and who started it. So a page is four queries, whatever
  its size, and a fifth when a master started one of its runs and the file says who started them.
  """
  @spec make(MishkaAutomation.RunExport.t(), map()) :: {binary(), non_neg_integer()}
  def make(export, actor) do
    groups = Enum.filter(groups(), &(&1.key in export.columns))
    header = own_columns() ++ Enum.flat_map(groups, & &1.columns)

    lines =
      Run
      |> Ash.Query.sort(inserted_at: :desc, id: :desc)
      |> Ash.Query.for_read(RunList.read(actor, :export), %{range: to_string(export.range)},
        actor: actor,
        tenant: actor.site_id
      )
      |> on_site(actor, export.site_id)
      |> Ash.Query.deselect(@heavy)
      |> Ash.Query.load(loads(actor) ++ Enum.flat_map(groups, & &1.loads))
      |> Ash.stream!(batch_size: @batch)
      |> Stream.chunk_every(@batch)
      |> Stream.flat_map(&named(&1, export, actor))
      |> Enum.map(&(own(&1) ++ Enum.flat_map(groups, fn group -> values(group, &1) end)))

    body = encode(export.format, header, lines)
    {body, length(lines)}
  end

  # Who started each run, as the maker may read them (`MishkaAutomation.People.names/3`): a master's
  # account is in no site, so the runs' own load finds none. One more query for a page that holds such
  # a run, none when the file does not say who started it.
  defp named(runs, export, actor) do
    case "started_by" in export.columns do
      true ->
        names = People.names(runs, :started_by, actor)
        Enum.zip_with(runs, names, &%{&1 | started_by_text: StartedByText.text(&1, nil, &2)})

      false ->
        runs
    end
  end

  defp loads(actor) do
    workflow =
      Workflow
      |> Ash.Query.for_read(:read_any, %{}, actor: actor)
      |> Ash.Query.select([:id, :name, :project_id, :site_id])
      |> Ash.Query.load(project: Ash.Query.select(Project, [:id, :name]))

    [:shown_state, :current_step_name, started_by: [:email, :name], workflow: workflow]
  end

  # A master reads through the master's read of every site, kept to the export's site when it was
  # made in one; a site user's read is their own site's already.
  defp on_site(query, %{site_id: nil}, site_id) when is_binary(site_id),
    do: Ash.Query.filter(query, site_id == ^site_id)

  defp on_site(query, _actor, _site_id), do: query

  defp own_columns, do: ~w(run workflow project state started_at finished_at time)

  defp own(run) do
    [
      run.number,
      run.workflow && run.workflow.name,
      run.workflow && run.workflow.project && run.workflow.project.name,
      run.shown_state,
      run.inserted_at,
      run.finished_at,
      Words.duration(run)
    ]
  end

  defp values(%Group{values: {module, function}, columns: columns}, run) do
    module
    |> apply(function, [run])
    |> List.wrap()
    |> Enum.take(length(columns))
  end

  defp encode(:jsonl, header, lines) do
    Enum.map_join(lines, fn line ->
      header
      |> Enum.zip(Enum.map(line, &plain/1))
      |> Map.new()
      |> Jason.encode!()
      |> Kernel.<>("\n")
    end)
  end

  defp encode(_csv, header, lines), do: csv(header, lines)

  @doc """
  A CSV body of `header` and `lines`, each line ended with CRLF: a cell with a comma, a quote or a
  line break is quoted, a date is ISO 8601, and a cell a spreadsheet would run as a formula gets a
  `'` before it. The ledger's file is written with it too (`MishkaAutomation.Trust.LedgerFile`).
  """
  @spec csv([String.t()], [list()]) :: binary()
  def csv(header, lines) do
    Enum.map_join([header | lines], fn line ->
      Enum.map_join(line, ",", &(&1 |> plain() |> cell())) <> "\r\n"
    end)
  end

  defp plain(nil), do: nil
  defp plain(%DateTime{} = at), do: DateTime.to_iso8601(at)
  defp plain(value) when is_atom(value), do: Atom.to_string(value)
  defp plain(value), do: value

  defp cell(nil), do: ""
  defp cell(value) when is_integer(value), do: Integer.to_string(value)

  defp cell(value) do
    text = guarded(to_string(value))

    case String.contains?(text, [",", "\"", "\n", "\r"]) do
      true -> "\"" <> String.replace(text, "\"", "\"\"") <> "\""
      false -> text
    end
  end

  defp guarded(<<first, _rest::binary>> = text) when first in [?=, ?+, ?-, ?@], do: "'" <> text
  defp guarded(text), do: text
end
