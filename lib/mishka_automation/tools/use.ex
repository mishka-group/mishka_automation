# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Tools.Use do
  @moduledoc """
  How much a tool of the Library (`MishkaAutomation.Tools`) is used on one site, read from the
  step runs of its "Use a CMS tool" steps (`cms.tool_call`): each keeps the tool it calls
  (`MishkaAutomation.StepRun` `tool`, `tool_of/1`), and each workflow the tools its steps call
  (`MishkaAutomation.Workflow` `tools`).

    * `library/3`, two queries for every tool at once: its calls today and the workflows that
      call it, the Library's "Calls today" and "Used by";
    * `numbers/3`, one query: a tool's calls today, how many asked a person first and how many
      were refused (a step that failed: the tool was off, Never, blocked, a person said no or the
      call itself failed), the usual time of one answered call in the last 7 days and its calls in
      each of the last 24 hours;
    * `used_by/4`, one query and its count: the workflows that call it, each with its steps that
      do and its calls today;
    * `calls/2`, one query: its latest calls, each with its workflow, its run and the person it
      acts as.

  A call is one step's visit: a call that waited for a person or was tried again goes on in a new
  row of the same piece (`MishkaAutomation.StepRun` `superseded?`), and only its last row counts.
  The day is UTC. A site of nil (a master on All sites) has nothing to count. AI steps, bots and
  the MCP hub do not call tools yet; their calls will join these once they do.

  ## Telemetry

    * `[:mishka_cms, :automation_tool, :used]` after `numbers/3`, with the measurement `:calls`
      and the metadata `:tool` and `:site_id`.
  """

  require Ash.Expr
  require Ash.Query

  alias MishkaAutomation.Helpers.Reads
  alias MishkaAutomation.{StepRun, Workflow}
  alias MishkaAutomation.StepType.Page.Numbers.Median

  @step "cms.tool_call"
  @event [:mishka_cms, :automation_tool, :used]
  @per 50

  @typedoc "A tool's numbers, see the moduledoc."
  @type numbers :: %{
          calls: non_neg_integer(),
          asked: non_neg_integer(),
          refused: non_neg_integer(),
          usual_ms: non_neg_integer() | nil,
          bars: [non_neg_integer()]
        }

  @doc "The telemetry event of `numbers/3`, see the moduledoc."
  @spec event() :: [atom()]
  def event, do: @event

  @doc "How many calls `calls/2` reads at most."
  @spec per() :: pos_integer()
  def per, do: @per

  @doc "The numbers of a tool nobody called."
  @spec none() :: numbers()
  def none, do: %{calls: 0, asked: 0, refused: 0, usual_ms: nil, bars: List.duplicate(0, 24)}

  @doc """
  The tool a draft step calls: its `tool` setting when it is a "Use a CMS tool" step, else nil.
  """
  @spec tool_of(map() | nil) :: String.t() | nil
  def tool_of(%{"type" => @step, "settings" => %{"tool" => name}})
      when is_binary(name) and name != "",
      do: name |> String.trim() |> String.downcase() |> String.slice(0, 160)

  def tool_of(_step), do: nil

  @doc "Whether a step run's notification is a tool call: its step run keeps a tool."
  @spec call?(Ash.Notifier.Notification.t()) :: boolean()
  def call?(%{data: %{tool: tool}}), do: is_binary(tool)
  def call?(_notification), do: false

  @doc """
  Every tool in `names` on `site_id`: `%{name => %{calls: today, workflows: n}}`, a tool nobody
  calls left out. Two queries, whatever the number of tools.
  """
  @spec library([String.t()], String.t() | nil, DateTime.t()) :: %{
          String.t() => %{calls: non_neg_integer(), workflows: non_neg_integer()}
        }
  def library(names, site_id, now \\ DateTime.utc_now())
  def library(_names, nil, _now), do: %{}
  def library([], _site_id, _now), do: %{}

  def library(names, site_id, now) do
    today = day(now)

    calls =
      StepRun
      |> Ash.Query.filter(tool in ^names and inserted_at >= ^today and not superseded?)
      |> counts(names, site_id, &Ash.Query.filter(StepRun, tool == ^&1))

    workflows =
      Workflow
      |> Ash.Query.filter(state != :archived)
      |> counts(
        names,
        site_id,
        &Ash.Query.filter(Workflow, fragment("? @> ARRAY[?]::text[]", tools, ^&1))
      )

    for name <- names,
        use = %{calls: Map.get(calls, name, 0), workflows: Map.get(workflows, name, 0)},
        use.calls > 0 or use.workflows > 0,
        into: %{},
        do: {name, use}
  end

  defp counts(query, names, site_id, of) do
    query
    |> Ash.aggregate(
      Enum.map(names, &{&1, :count, query: of.(&1)}),
      tenant: site_id,
      authorize?: false
    )
    |> case do
      {:ok, counts} -> counts
      {:error, _error} -> %{}
    end
  end

  @doc "The numbers of the tool `name` on `site_id`, see the moduledoc. One query."
  @spec numbers(String.t(), String.t() | nil, DateTime.t()) :: {:ok, numbers()} | {:error, term()}
  def numbers(name, site_id, now \\ DateTime.utc_now())
  def numbers(_name, nil, _now), do: {:ok, none()}

  def numbers(name, site_id, now) do
    first = now |> hour_start() |> DateTime.add(-23, :hour)
    week = DateTime.add(now, -7, :day)

    StepRun
    |> Ash.Query.filter(
      tool == ^name and inserted_at >= ^min_time(first, week) and not superseded?
    )
    |> Ash.aggregate(aggregates(day(now), week, first), tenant: site_id, authorize?: false)
    |> case do
      {:ok, counts} ->
        numbers = numbers_of(counts)
        :telemetry.execute(@event, %{calls: numbers.calls}, %{tool: name, site_id: site_id})
        {:ok, numbers}

      {:error, error} ->
        {:error, error}
    end
  end

  defp aggregates(today, week, first) do
    of_today = Ash.Query.filter(StepRun, inserted_at >= ^today)

    [
      {:calls, :count, query: of_today},
      {:asked, :count, query: Ash.Query.filter(of_today, asked?)},
      {:refused, :count, query: Ash.Query.filter(of_today, state in [:failed, :cancelled])},
      {:usual, :custom,
       field: :run_ms,
       type: :float,
       implementation: {Median, field: :run_ms},
       query: Ash.Query.filter(StepRun, inserted_at >= ^week and state == :succeeded)}
    ] ++ for(hour <- 0..23, do: bar(first, hour))
  end

  defp numbers_of(counts) do
    %{
      calls: counts[:calls] || 0,
      asked: counts[:asked] || 0,
      refused: counts[:refused] || 0,
      usual_ms: Reads.whole(counts[:usual]),
      bars: for(hour <- 0..23, do: Map.get(counts, {:hour, hour}) || 0)
    }
  end

  defp bar(first, hour) do
    from = DateTime.add(first, hour, :hour)
    to = DateTime.add(from, 1, :hour)

    {{:hour, hour}, :count,
     query: Ash.Query.filter(StepRun, inserted_at >= ^from and inserted_at < ^to)}
  end

  defp min_time(one, other), do: if(DateTime.before?(one, other), do: one, else: other)

  @doc """
  The workflows of `site_id` that call the tool `name`, archived ones left out, the latest changed
  `limit` of them, the busiest today first: `%{workflows: [used], count: n}`, each a map of the workflow's `id`, `name`, `state`,
  its steps that call the tool (`steps`, their names) and its calls today (`calls`). One query and
  its count.
  """
  @spec used_by(String.t(), String.t() | nil, pos_integer(), DateTime.t()) ::
          {:ok, %{workflows: [map()], count: non_neg_integer()}} | {:error, term()}
  def used_by(name, site_id, limit \\ 20, now \\ DateTime.utc_now())
  def used_by(_name, nil, _limit, _now), do: {:ok, %{workflows: [], count: 0}}

  def used_by(name, site_id, limit, now) do
    today = day(now)

    Workflow
    |> Ash.Query.for_read(:holding_tool, %{name: name}, tenant: site_id, authorize?: false)
    |> Ash.Query.select([:id, :name, :state, :draft])
    |> Ash.Query.unset([:load])
    |> Ash.Query.aggregate(:tool_calls_today, :count, [:runs, :step_runs],
      query: [filter: Ash.Expr.expr(tool == ^name and inserted_at >= ^today)]
    )
    |> Ash.read(page: [limit: limit, count: true], tenant: site_id, authorize?: false)
    |> case do
      {:ok, %{results: workflows, count: count}} ->
        used =
          workflows
          |> Enum.map(&used(&1, name))
          |> Enum.sort_by(& &1.calls, :desc)

        {:ok, %{workflows: used, count: count || 0}}

      {:error, error} ->
        {:error, error}
    end
  end

  defp used(workflow, name) do
    %{
      id: workflow.id,
      name: workflow.name,
      state: workflow.state,
      steps: steps(workflow.draft, name),
      calls: workflow.aggregates[:tool_calls_today] || 0
    }
  end

  @doc "The names of the steps of a draft that call the tool `name`."
  @spec steps(map() | nil, String.t()) :: [String.t()]
  def steps(%{"steps" => steps}, name) when is_list(steps) do
    for step <- steps, is_map(step), tool_of(step) == name, do: step["name"] || step["id"]
  end

  def steps(_draft, _name), do: []

  @doc """
  The latest calls of the tool `name` on `site_id`, newest first, at most `per/0`: each a map of
  its step run's `id`, when it started (`at`), its workflow (`workflow_id`, `workflow_name`), its
  run (`run_id`, `run_number`), whom it acts as (`acts_as`, the person's address, or what started
  the run), its `result` (`:answered`, `:asked` while a person has not answered yet, `:refused`
  when it failed), whether a person was asked (`asked?`), how long it took (`ms`, nil while it
  runs or waits), what it was sent (`sent`, its settings, secrets hidden) and what came back (`back`, its
  output or its error). One query.
  """
  @spec calls(String.t(), String.t() | nil) :: {:ok, [map()]} | {:error, term()}
  def calls(_name, nil), do: {:ok, []}

  def calls(name, site_id) do
    StepRun
    |> Ash.Query.filter(tool == ^name and not superseded?)
    |> Ash.Query.select([
      :id,
      :run_id,
      :inserted_at,
      :state,
      :outcome,
      :run_ms,
      :finished_at,
      :input,
      :output,
      :error
    ])
    |> Ash.Query.load([
      :workflow_id,
      :workflow_name,
      :run_number,
      :acts_as_email,
      :started_by_kind,
      :asked?
    ])
    |> Ash.Query.sort(inserted_at: :desc)
    |> Ash.Query.limit(@per)
    |> Ash.read(tenant: site_id, authorize?: false)
    |> case do
      {:ok, step_runs} -> {:ok, Enum.map(step_runs, &call/1)}
      {:error, error} -> {:error, error}
    end
  end

  @doc """
  The latest calls agents made of the tool `name` through the MCP hub on `site_id`
  (`MishkaAutomation.HubCall`), newest first, at most `per/0`, in the shape of `calls/2`: the
  client's name stands where a workflow's would (`workflow_name`, nil for none), with no run
  (`run_id` and `run_number` nil) and `via: :hub`. One query.
  """
  @spec hub_calls(String.t(), String.t() | nil) :: {:ok, [map()]} | {:error, term()}
  def hub_calls(_name, nil), do: {:ok, []}

  def hub_calls(name, site_id) do
    MishkaAutomation.HubCall
    |> Ash.Query.filter(tool == ^name)
    |> Ash.Query.select([:id, :inserted_at, :outcome, :ms, :args, :answer, :card_id, :user_id])
    |> Ash.Query.load(client: [:name], user: [:email])
    |> Ash.Query.sort(inserted_at: :desc)
    |> Ash.Query.limit(@per)
    |> Ash.read(tenant: site_id, authorize?: false)
    |> case do
      {:ok, hub_calls} -> {:ok, Enum.map(hub_calls, &hub_call/1)}
      {:error, error} -> {:error, error}
    end
  end

  @doc "The calls of `calls/2` and `hub_calls/2` together, newest first, at most `per/0`."
  @spec merged([map()], [map()]) :: [map()]
  def merged(steps, hub),
    do: (steps ++ hub) |> Enum.sort_by(& &1.at, {:desc, DateTime}) |> Enum.take(@per)

  defp hub_call(hub_call) do
    %{
      id: hub_call.id,
      at: hub_call.inserted_at,
      via: :hub,
      workflow_id: nil,
      workflow_name: client_name(hub_call.client),
      run_id: nil,
      run_number: nil,
      acts_as: hub_call.user && hub_call.user.email,
      result: hub_result(hub_call.outcome),
      asked?: not is_nil(hub_call.card_id),
      ms: hub_call.ms,
      sent: pretty(hub_call.args),
      back: pretty(hub_call.answer)
    }
  end

  defp client_name(%{name: name}) when is_binary(name), do: name
  defp client_name(_none), do: nil

  defp hub_result(:ok), do: :answered
  defp hub_result(:asked), do: :asked
  defp hub_result(_refused_or_failed), do: :refused

  defp call(step_run) do
    %{
      id: step_run.id,
      at: step_run.inserted_at,
      workflow_id: step_run.workflow_id,
      workflow_name: step_run.workflow_name,
      run_id: step_run.run_id,
      run_number: step_run.run_number,
      acts_as: step_run.acts_as_email || step_run.started_by_kind,
      result: result(step_run.state),
      asked?: step_run.asked? == true,
      ms: took(step_run),
      via: :workflow,
      sent: pretty(get_in(step_run.input || %{}, ["settings"])),
      back: pretty(step_run.error || step_run.output)
    }
  end

  defp took(%{state: state}) when state in [:running, :waiting], do: nil
  defp took(step_run), do: step_run.run_ms

  defp result(state) when state in [:failed, :cancelled, :skipped], do: :refused
  defp result(:waiting), do: :asked
  defp result(_state), do: :answered

  defp pretty(nil), do: "—"
  defp pretty(text) when is_binary(text), do: text

  defp pretty(data) do
    case Jason.encode(data, pretty: true) do
      {:ok, json} -> json
      {:error, _error} -> inspect(data, pretty: true, limit: 50)
    end
  end

  defp day(now), do: DateTime.new!(DateTime.to_date(now), ~T[00:00:00])

  defp hour_start(now), do: %{now | minute: 0, second: 0, microsecond: {0, 6}}
end
