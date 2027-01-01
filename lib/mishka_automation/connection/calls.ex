# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Connection.Calls do
  @moduledoc """
  A connection's use (#72): the calls its steps make, kept as they are made, and what a
  connection's page reads of them.

  `record/4` is the engine's write: `MishkaAutomation.StepType.Http` keeps each request it sent
  with a connection as one `MishkaAutomation.ConnectionCall`, with its run, workflow and step. A
  test is kept by the connection's `:test` action (`MishkaAutomation.Resources.Changes.TestConnection`).

  The reads are the page's, for one connection the person already read
  (`MishkaAutomationWeb.Settings.Connections.fetch/2` holds the site and the permission), so they
  read as the system in the connection's site:

    * `numbers/1`, one aggregate query: the calls and the refused ones today, when it was last
      tested, how its newest call ended, and the 24 bars of the last 24 hours, each an hour of answered and refused calls;
    * `used_by/2`, one query (and its count): the workflows whose steps name the connection
      (`Workflow` `:holding_connection`), each with its latest call and how it ended;
    * `page/3`, one query: a page of its calls, newest first, with the workflow's name, the run's
      number and who tested it, all or only the refused and failed ones.

  ## Telemetry

    * `[:mishka_cms, :automation_connection, :called]` after a step's call was kept, with the
      measurement `:ms` and the metadata `:site_id`, `:connection_id` and `:outcome`.
  """

  require Ash.Expr
  require Ash.Query
  require Ash.Sort

  alias MishkaAutomation.{Connection, ConnectionCall, Workflow}
  alias MishkaAutomation.Helpers.Value
  alias MishkaAutomation.SiteClock

  @called [:mishka_cms, :automation_connection, :called]
  @engine %{private: %{ash_oban?: true}}
  @per 20
  @last [:at, :outcome, :status, :ms]

  @typedoc "The numbers of a connection's page."
  @type numbers :: %{
          calls_today: non_neg_integer(),
          refused_today: non_neg_integer(),
          last_test_at: DateTime.t() | nil,
          last_call:
            %{at: DateTime.t(), outcome: atom(), status: integer() | nil, ms: integer() | nil}
            | nil,
          first_hour: DateTime.t(),
          bars: [{non_neg_integer(), non_neg_integer()}]
        }

  @doc "The telemetry event of a step's call kept, see the moduledoc."
  @spec called_event() :: [atom()]
  def called_event, do: @called

  @doc "How many calls a page of calls holds."
  @spec per() :: pos_integer()
  def per, do: @per

  @doc """
  Keeps one request a step sent with `connection`: `response` is what
  `MishkaAutomation.StepType.Net.request/1` answered, `answer` what the step made of it, and
  `call` its `run_id`, `workflow_id`, `step_id`, `method`, `url` and `ms`; a message a person sent to
  test a channel (`MishkaAutomation.Channel.Trial`) says `source: :test` and `by_id`. A call that cannot be
  kept never stops the step.
  """
  @spec record(Connection.t(), {:ok, map()} | {:refused | :error, term()}, term(), map()) :: :ok
  def record(%Connection{} = connection, response, answer, call) do
    attributes = row(connection, response, answer, call)

    ConnectionCall
    |> Ash.Changeset.for_create(:record, attributes,
      tenant: connection.site_id,
      context: @engine
    )
    |> Ash.create()
    |> case do
      {:ok, _call} -> told(connection.site_id, attributes)
      {:error, _error} -> :ok
    end

    :ok
  end

  @doc """
  The row `record/4` keeps of a call, as a map of its attributes, for a call kept later
  (`record_all/2`): a memory run's (`MishkaAutomation.Memory.Connections`), which holds no response.
  """
  @spec row(Connection.t(), {:ok, map()} | {:refused | :error, term()}, term(), map()) :: map()
  def row(%Connection{} = connection, response, answer, call) do
    {outcome, status, message} = outcome(response, answer)

    %{
      connection_id: connection.id,
      run_id: call[:run_id],
      workflow_id: call[:workflow_id],
      step_id: call[:step_id],
      by_id: call[:by_id],
      source: call[:source] || :step,
      method: call[:method],
      path: path(call[:url]),
      status: status,
      outcome: outcome,
      ms: call[:ms],
      message: message
    }
  end

  @doc """
  Keeps the calls `rows` (`row/4`) of `site_id` in one write; one that cannot be kept is left
  out. Tells `[:mishka_cms, :automation_connection, :called]` for each kept.
  """
  @spec record_all(String.t(), [map()]) :: :ok
  def record_all(_site_id, []), do: :ok

  def record_all(site_id, rows) do
    rows
    |> Ash.bulk_create(ConnectionCall, :record,
      tenant: site_id,
      context: @engine,
      authorize?: false,
      return_records?: true,
      return_errors?: false,
      stop_on_error?: false
    )
    |> Map.get(:records)
    |> List.wrap()
    |> Enum.each(&told(site_id, Map.take(&1, [:connection_id, :outcome, :ms])))
  end

  defp told(site_id, call) do
    :telemetry.execute(@called, %{ms: call[:ms] || 0}, %{
      site_id: site_id,
      connection_id: call.connection_id,
      outcome: call.outcome
    })
  end

  defp outcome({:ok, %{status: status}}, _answer) when status in [401, 403],
    do: {:refused, status, nil}

  defp outcome({:ok, %{status: status}}, {:error, message}) when is_binary(message),
    do: {:failed, status, cut(message)}

  defp outcome({:ok, %{status: status}}, {:error, %{message: message}}),
    do: {:failed, status, cut(message)}

  defp outcome({:ok, %{status: status}}, _answer), do: {:answered, status, nil}
  defp outcome({_refused_or_error, reason}, _answer), do: {:failed, nil, cut(to_string(reason))}

  defp cut(text), do: String.slice(text, 0, 500)

  defp path(url) when is_binary(url), do: (URI.parse(url).path || "/") |> String.slice(0, 300)
  defp path(_url), do: nil

  ## Reads

  @doc "The numbers of `connection`'s page, see the moduledoc. One query."
  @spec numbers(Connection.t(), DateTime.t()) :: numbers()
  def numbers(%Connection{} = connection, now \\ DateTime.utc_now()) do
    today = SiteClock.day_start(connection.site_id, now)
    first = hour_start(now) |> DateTime.add(-23, :hour)

    bars = for hour <- 0..23, outcome <- [:ok, :bad], do: bar(first, hour, outcome)

    aggregates =
      [
        {:calls_today, :count, query: Ash.Query.filter(ConnectionCall, at >= ^today)},
        {:refused_today, :count,
         query: Ash.Query.filter(ConnectionCall, at >= ^today and outcome == :refused)},
        {:last_test_at, :max,
         field: :at, query: Ash.Query.filter(ConnectionCall, source == :test)}
      ] ++ Enum.map(@last, &last/1) ++ bars

    counts =
      ConnectionCall
      |> Ash.Query.filter(connection_id == ^connection.id)
      |> Ash.aggregate(aggregates, tenant: connection.site_id, authorize?: false)
      |> case do
        {:ok, counts} -> counts
        {:error, _error} -> %{}
      end

    %{
      calls_today: Map.get(counts, :calls_today, 0),
      refused_today: Map.get(counts, :refused_today, 0),
      last_test_at: counts[:last_test_at],
      last_call: counts[{:last, :at}] && Map.new(@last, &{&1, counts[{:last, &1}]}),
      bars:
        for(
          hour <- 0..23,
          do: {Map.get(counts, {hour, :ok}, 0), Map.get(counts, {hour, :bad}, 0)}
        ),
      first_hour: first
    }
  end

  # A field of the newest call, nil ones too, so every field is of the same call.
  defp last(field) do
    newest = Ash.Query.sort(ConnectionCall, at: :desc, id: :desc)
    {{:last, field}, :first, field: field, query: newest, include_nil?: true}
  end

  defp bar(first, hour, outcome) do
    from = DateTime.add(first, hour, :hour)
    to = DateTime.add(from, 1, :hour)
    query = Ash.Query.filter(ConnectionCall, at >= ^from and at < ^to)

    query =
      case outcome do
        :ok -> Ash.Query.filter(query, outcome != :refused)
        :bad -> Ash.Query.filter(query, outcome == :refused)
      end

    {{hour, outcome}, :count, query: query}
  end

  defp hour_start(now), do: %{now | minute: 0, second: 0, microsecond: {0, 6}}

  @doc """
  The workflows whose steps name `connection`, archived ones left out, the latest used first:
  `%{workflows: [used], count: n}`, each a map of the workflow's `id`, `name`, `state`, `level`,
  `draft` and `site_id`, with `last_call_at` and `last_outcome`.
  At most `limit` of them. One query and its count.
  """
  @spec used_by(Connection.t(), pos_integer()) :: %{workflows: [map()], count: integer()}
  def used_by(%Connection{} = connection, limit \\ @per) do
    id = connection.id

    Workflow
    |> Ash.Query.for_read(:holding_connection, %{name: Value.downcased(connection.name)},
      tenant: connection.site_id,
      authorize?: false
    )
    |> Ash.Query.select([:id, :name, :state, :level, :draft, :site_id])
    |> Ash.Query.unset([:load])
    |> Ash.Query.aggregate(:last_call_at, :max, :connection_calls,
      field: :at,
      query: [filter: Ash.Expr.expr(connection_id == ^id)]
    )
    |> Ash.Query.aggregate(:last_outcome, :first, :connection_calls,
      field: :outcome,
      query: [filter: Ash.Expr.expr(connection_id == ^id), sort: [at: :desc]]
    )
    |> Ash.Query.sort([{latest(id), :desc_nils_last}], prepend?: true)
    |> Ash.read(page: [limit: limit, count: true], tenant: connection.site_id, authorize?: false)
    |> case do
      {:ok, %{results: workflows, count: count}} ->
        %{workflows: Enum.map(workflows, &used/1), count: count}

      {:error, _error} ->
        %{workflows: [], count: 0}
    end
  end

  defp used(workflow) do
    workflow
    |> Map.take([:id, :name, :state, :level, :draft, :site_id])
    |> Map.merge(Map.take(workflow.aggregates, [:last_call_at, :last_outcome]))
  end

  defp latest(id) do
    Ash.Sort.expr_sort(
      max(connection_calls, field: :at, query: [filter: connection_id == ^id]),
      :utc_datetime_usec
    )
  end

  @doc """
  The names of the steps of `workflow`'s draft that name `connection`, with their type:
  `[{name, type}]`.
  """
  @spec steps(map(), Connection.t()) :: [{String.t(), String.t()}]
  def steps(%{draft: %{} = draft}, %Connection{name: name}) do
    name = Value.downcased(name)

    for step <- List.wrap(draft["steps"]),
        is_map(step),
        named = get_in(step, ["settings", "connection"]),
        is_binary(named) and Value.downcased(named) == name,
        do: {step["name"] || step["id"], step["type"]}
  end

  def steps(_workflow, _connection), do: []

  @doc """
  A page of `connection`'s calls, newest first, after `offset`: `%{calls: [call], more?: bool}`.
  `filter` is `"all"`, or `"bad"` for the refused and failed ones. One query.
  """
  @spec page(Connection.t(), String.t(), non_neg_integer()) :: %{calls: list(), more?: boolean()}
  def page(%Connection{} = connection, filter, offset \\ 0) do
    outcomes = if filter == "bad", do: [:refused, :failed], else: nil

    ConnectionCall
    |> Ash.Query.for_read(:of_connection, %{connection_id: connection.id, outcomes: outcomes},
      tenant: connection.site_id,
      authorize?: false
    )
    |> Ash.Query.load([:workflow_name, :run_number, :by_email])
    |> Ash.read(
      page: [limit: @per, offset: offset],
      tenant: connection.site_id,
      authorize?: false
    )
    |> case do
      {:ok, %{results: calls, more?: more?}} -> %{calls: calls, more?: more?}
      {:error, _error} -> %{calls: [], more?: false}
    end
  end

  @doc "One call of `connection` by its id, with the names `page/3` loads; nil when not its."
  @spec get(Connection.t(), String.t()) :: ConnectionCall.t() | nil
  def get(%Connection{} = connection, id) do
    ConnectionCall
    |> Ash.Query.filter(id == ^id and connection_id == ^connection.id)
    |> Ash.Query.load([:workflow_name, :run_number, :by_email])
    |> Ash.read_one(tenant: connection.site_id, authorize?: false)
    |> case do
      {:ok, call} -> call
      {:error, _error} -> nil
    end
  end
end
