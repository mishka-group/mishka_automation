# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Tools.Use do
  @moduledoc """
  How much a tool of the Library (`MishkaAutomation.Tools`) is used on one site, read from the
  step runs of its "Use a CMS tool" steps (`cms.tool_call`): each keeps the tool it calls
  (`MishkaAutomation.StepRun` `tool`, `tool_of/1`), and each workflow the tools its steps call
  (`MishkaAutomation.Workflow` `tools`); and from the MCP hub's call log
  (`MishkaAutomation.HubCall`), the calls agents and pages made through the hub. A hub call a
  workflow's step made (its `run_id` is set) is that step's own run of the tool, so it is counted
  once, as the step.

    * `library/3`, four queries for every tool at once: its calls today (the steps' and the
      hub's), the workflows that call it and the agents (MCP clients) that called it through the
      hub in the last 30 days, the Library's "Calls today" and "Used by";
    * `numbers/3`, two queries, one of each log: a tool's calls today, how many asked a person
      first and how many were refused (a step that failed: the tool was off, Never, blocked, a
      person said no or the call itself failed; a hub call refused or failed), the usual time of
      one answered call in the last 7 days (the median of each log, weighed by how many answered)
      and its calls in each of the last 24 hours;
    * `used_by/4`, one query and its count: the workflows that call it, each with its steps that
      do and its calls today;
    * `agents/4`, one query and its count: the agents that called it through the hub in the
      last 30 days, the ones `library/3` counts, each with its calls and its last call;
    * `calls/2`, one query: its latest calls, each with its workflow, its run and the person it
      acts as.

  A call is one step's visit: a call that waited for a person or was tried again goes on in a new
  row of the same piece (`MishkaAutomation.StepRun` `superseded?`), and only its last row counts.
  The day is UTC. `numbers/3` counts every site at once for a master on All sites; the others
  read one site, and a site of nil has nothing to count there. A call an agent step makes is in the
  hub's log with its run, so it is counted nowhere yet (#296); bots do not exist yet.

  ## Telemetry

    * `[:mishka_cms, :automation_tool, :used]` after `numbers/3`, with the measurement `:calls`
      and the metadata `:tool` and `:site_id`.
  """

  require Ash.Expr
  require Ash.Query
  require Ash.Sort

  alias MishkaAutomation.Helpers.Reads
  alias MishkaAutomation.{HubCall, HubClient, StepRun, Workflow}
  alias MishkaAutomation.StepType.Page.Numbers.Median

  @step "cms.tool_call"
  @agent_days 30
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

  @doc "How many days back `library/3` counts the agents that called a tool."
  @spec agent_days() :: pos_integer()
  def agent_days, do: @agent_days

  @doc """
  Every tool in `names` on `site_id`: `%{name => %{calls: today, workflows: n, agents: n}}`, a
  tool nobody uses left out; its calls are its steps' and the hub's, its agents the MCP clients
  that called it through the hub in the last `agent_days/0` days (a workflow step's own hub call
  is the workflow's). Four queries, whatever the number of tools.
  """
  @spec library([String.t()], String.t() | nil, DateTime.t()) :: %{
          String.t() => %{
            calls: non_neg_integer(),
            workflows: non_neg_integer(),
            agents: non_neg_integer()
          }
        }
  def library(names, site_id, now \\ DateTime.utc_now())
  def library(_names, nil, _now), do: %{}
  def library([], _site_id, _now), do: %{}

  def library(names, site_id, now) do
    today = day(now)

    steps =
      StepRun
      |> Ash.Query.filter(tool in ^names and inserted_at >= ^today and not superseded?)
      |> counts(names, site_id, &Ash.Query.filter(StepRun, tool == ^&1))

    hub =
      HubCall
      |> Ash.Query.filter(tool in ^names and inserted_at >= ^today and is_nil(run_id))
      |> counts(names, site_id, &Ash.Query.filter(HubCall, tool == ^&1))

    calls = Map.merge(steps, hub, fn _name, step_calls, hub_calls -> step_calls + hub_calls end)

    workflows =
      Workflow
      |> Ash.Query.filter(state != :archived)
      |> counts(
        names,
        site_id,
        &Ash.Query.filter(Workflow, fragment("? @> ARRAY[?]::text[]", tools, ^&1))
      )

    agents = agent_counts(names, site_id, DateTime.add(now, -@agent_days, :day))

    for name <- names,
        use = %{
          calls: calls[name] || 0,
          workflows: workflows[name] || 0,
          agents: agents[name] || 0
        },
        use != %{calls: 0, workflows: 0, agents: 0},
        into: %{},
        do: {name, use}
  end

  # The distinct MCP clients that called each tool through the hub since `since`, one query.
  defp agent_counts(names, site_id, since) do
    HubCall
    |> Ash.Query.filter(
      tool in ^names and inserted_at >= ^since and is_nil(run_id) and not is_nil(client_id)
    )
    |> counts(names, site_id, &Ash.Query.filter(HubCall, tool == ^&1),
      field: :client_id,
      uniq?: true
    )
  end

  # One count of each tool in one query; `field:` and `uniq?:` count a field's distinct values.
  defp counts(query, names, site_id, of, count \\ []) do
    query
    |> Ash.aggregate(
      Enum.map(names, &{&1, :count, [query: of.(&1)] ++ count}),
      tenant: site_id,
      authorize?: false
    )
    |> case do
      {:ok, counts} -> counts
      {:error, _error} -> %{}
    end
  end

  @doc """
  The numbers of the tool `name` in `scope`, see the moduledoc: one site's id, or a master for
  every site at once (`MishkaAutomation.Hub.Numbers.scope/2`, through the logs' reads held to
  masters); nil counts nothing. Two queries.
  """
  @spec numbers(String.t(), MishkaAutomation.Hub.Numbers.scope(), DateTime.t()) ::
          {:ok, numbers()} | {:error, term()}
  def numbers(name, scope, now \\ DateTime.utc_now())
  def numbers(_name, nil, _now), do: {:ok, none()}

  def numbers(name, scope, now) do
    first = now |> hour_start() |> DateTime.add(-23, :hour)
    week = DateTime.add(now, -7, :day)

    from = min_time(first, week)
    today = day(now)

    steps =
      StepRun
      |> scoped(:every_site, scope)
      |> Ash.Query.filter(tool == ^name and inserted_at >= ^from and not superseded?)
      |> Ash.aggregate(aggregates(StepRun, today, week, first), counted_as(scope))

    hub =
      HubCall
      |> scoped(:master_numbers, scope)
      |> Ash.Query.filter(tool == ^name and inserted_at >= ^from and is_nil(run_id))
      |> Ash.aggregate(aggregates(HubCall, today, week, first), counted_as(scope))

    case {steps, hub} do
      {{:ok, steps}, {:ok, hub}} ->
        numbers = numbers_of(steps, hub)
        site_id = if is_binary(scope), do: scope
        :telemetry.execute(@event, %{calls: numbers.calls}, %{tool: name, site_id: site_id})
        {:ok, numbers}

      {{:error, error}, _hub} ->
        {:error, error}

      {_steps, {:error, error}} ->
        {:error, error}
    end
  end

  # A site's rows on its tenant; a master's every site's rows, through the log's read held to
  # masters.
  defp scoped(resource, _master_read, site_id) when is_binary(site_id),
    do: Ash.Query.new(resource)

  defp scoped(resource, master_read, master),
    do: Ash.Query.for_read(resource, master_read, %{}, actor: master, authorize?: false)

  defp counted_as(site_id) when is_binary(site_id), do: [tenant: site_id, authorize?: false]
  defp counted_as(master), do: [actor: master, authorize?: false]

  # The same numbers of each log: a step that failed or was cancelled is refused, as a hub call
  # refused or failed; a step answered when it succeeded, a hub call when it ran.
  defp aggregates(resource, today, week, first) do
    of_today = Ash.Query.filter(resource, inserted_at >= ^today)
    {field, answered} = timed(resource, week)

    [
      {:calls, :count, query: of_today},
      {:asked, :count, query: asked(of_today)},
      {:refused, :count, query: refused(of_today)},
      {:usual, :custom,
       field: field, type: :float, implementation: {Median, field: field}, query: answered},
      {:answered, :count, query: Ash.Query.filter(answered, not is_nil(^Ash.Expr.ref(field)))}
    ] ++ for(hour <- 0..23, do: bar(resource, first, hour))
  end

  defp timed(StepRun, week),
    do: {:run_ms, Ash.Query.filter(StepRun, inserted_at >= ^week and state == :succeeded)}

  defp timed(HubCall, week),
    do: {:ms, Ash.Query.filter(HubCall, inserted_at >= ^week and outcome == :ok)}

  defp asked(%{resource: StepRun} = query), do: Ash.Query.filter(query, asked?)
  defp asked(query), do: Ash.Query.filter(query, not is_nil(card_id))

  defp refused(%{resource: StepRun} = query),
    do: Ash.Query.filter(query, state in [:failed, :cancelled])

  defp refused(query), do: Ash.Query.filter(query, outcome in [:refused, :failed])

  defp numbers_of(steps, hub) do
    %{
      calls: sum(steps, hub, :calls),
      asked: sum(steps, hub, :asked),
      refused: sum(steps, hub, :refused),
      usual_ms: usual(steps, hub),
      bars: for(hour <- 0..23, do: sum(steps, hub, {:hour, hour}))
    }
  end

  defp sum(steps, hub, key), do: (steps[key] || 0) + (hub[key] || 0)

  # The median of each log, weighed by how many calls each answered.
  defp usual(steps, hub) do
    weighed =
      for counts <- [steps, hub],
          is_number(counts[:usual]) and (counts[:answered] || 0) > 0,
          do: {counts[:usual], counts[:answered]}

    case weighed do
      [] ->
        nil

      weighed ->
        total = Enum.sum_by(weighed, &elem(&1, 1))
        Reads.whole(Enum.sum_by(weighed, fn {ms, count} -> ms * count end) / total)
    end
  end

  defp bar(resource, first, hour) do
    from = DateTime.add(first, hour, :hour)
    to = DateTime.add(from, 1, :hour)

    {{:hour, hour}, :count,
     query: Ash.Query.filter(resource, inserted_at >= ^from and inserted_at < ^to)}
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

  @doc """
  The agents (MCP clients, a key or an agent's sign-in) of `site_id` that called the tool `name`
  through the hub in the last `agent_days/0` days, the ones `library/3` counts (a workflow step's
  own hub call is the workflow's), the busiest first, at most `limit`: `%{agents: [agent], count:
  n}`, each a map of the client's `id`, `name`, `kind`, its `calls` in those days and its last
  call (`last_at`). One query and its count.
  """
  @spec agents(String.t(), String.t() | nil, pos_integer(), DateTime.t()) ::
          {:ok, %{agents: [map()], count: non_neg_integer()}} | {:error, term()}
  def agents(name, site_id, limit \\ 20, now \\ DateTime.utc_now())
  def agents(_name, nil, _limit, _now), do: {:ok, %{agents: [], count: 0}}

  def agents(name, site_id, limit, now) do
    since = DateTime.add(now, -@agent_days, :day)
    of_tool = [filter: Ash.Expr.expr(tool == ^name and inserted_at >= ^since and is_nil(run_id))]

    HubClient
    |> Ash.Query.filter(exists(calls, tool == ^name and inserted_at >= ^since and is_nil(run_id)))
    |> Ash.Query.select([:id, :name, :kind])
    |> Ash.Query.aggregate(:tool_calls, :count, :calls, query: of_tool)
    |> Ash.Query.aggregate(:last_call_at, :max, :calls, field: :inserted_at, query: of_tool)
    |> Ash.Query.sort(busiest_first(name, since))
    |> Ash.read(page: [limit: limit, offset: 0, count: true], tenant: site_id, authorize?: false)
    |> case do
      {:ok, %{results: clients, count: count}} ->
        {:ok, %{agents: Enum.map(clients, &agent/1), count: count}}

      {:error, error} ->
        {:error, error}
    end
  end

  # The agents with the most calls of the tool since `since` first, then the latest called.
  defp busiest_first(name, since) do
    [
      {Ash.Sort.expr_sort(
         count(calls,
           query: [filter: tool == ^name and inserted_at >= ^since and is_nil(run_id)]
         ),
         :integer
       ), :desc},
      {Ash.Sort.expr_sort(
         max(calls,
           field: :inserted_at,
           query: [filter: tool == ^name and inserted_at >= ^since and is_nil(run_id)]
         ),
         :utc_datetime_usec
       ), :desc}
    ]
  end

  defp agent(client) do
    %{
      id: client.id,
      name: client.name,
      kind: client.kind,
      calls: client.aggregates[:tool_calls] || 0,
      last_at: client.aggregates[:last_call_at]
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
  The latest calls agents and pages made of the tool `name` through the MCP hub on `site_id`
  (`MishkaAutomation.HubCall`, a workflow step's own left out: `calls/2` has it), newest first,
  at most `per/0`, in the shape of `calls/2`: the
  client's name stands where a workflow's would (`workflow_name`, nil for none), with no run
  (`run_id` and `run_number` nil) and `via: :hub`. One query.
  """
  @spec hub_calls(String.t(), String.t() | nil) :: {:ok, [map()]} | {:error, term()}
  def hub_calls(_name, nil), do: {:ok, []}

  def hub_calls(name, site_id) do
    HubCall
    |> Ash.Query.filter(tool == ^name and is_nil(run_id))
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
