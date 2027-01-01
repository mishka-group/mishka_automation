# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Tools.Use do
  @moduledoc """
  How much a tool of the Library (`MishkaAutomation.Tools`) is used, on one site or on every site for a
  master on All sites, read from two logs:
  the step runs of its "Use a CMS tool" steps (`cms.tool_call`), each with the tool it calls
  (`MishkaAutomation.StepRun` `tool`, `tool_of/1`), and the MCP hub's call log
  (`MishkaAutomation.HubCall`), the calls that passed the hub's door: agents' and pages', and those
  a run makes for its AI agent steps and scripts. A hub call a "Use a CMS tool" step made is that
  step's own run of the tool, so it is counted once, as the step (`HubCall` `counted?`).

  A workflow keeps the tools its steps may call (`MishkaAutomation.Workflow` `tools`, `tools_of/1`):
  the one of a "Use a CMS tool" step, and each a step names in a list, as an AI agent step does.

  A call of an agent step counts once it is decided: with a card, when the person answered. A yes
  that ran is asked and answered, a no is asked and refused. A call its step's own cap stopped, or
  one a sandbox try does not make, never reached the tool and is not counted.

    * `library/3`, four queries for every tool at once: its calls today (the steps' and the
      hub's), the workflows that call it and the agents (MCP clients) that called it through the
      hub in the last 30 days, the Library's "Calls today" and "Used by";
    * `numbers/3`, two queries, one of each log: a tool's calls today, how many asked a person
      first and how many were refused (a step that failed: the tool was off, Never, blocked, a
      person said no or the call itself failed; a hub call refused or failed), the usual time of
      one answered call in the last 7 days (the median of each log, weighed by how many answered)
      and its calls in each of the last 24 hours;
    * `used_by/4`, one query and its counts in a second: the workflows that call it, each with its
      steps that do and its calls today, and how many AI steps name it;
    * `agents/4`, one query and its count: the agents that called it through the hub in the
      last 30 days, the ones `library/3` counts, each with its calls and its last call;
    * `calls/2`, one query: its latest calls, each with its workflow, its run and the person it
      acts as.

  A call is one step's visit: a call that waited for a person or was tried again goes on in a new
  row of the same piece (`MishkaAutomation.StepRun` `superseded?`), and only its last row counts.
  The day is the site's (`MishkaAutomation.SiteClock`).

  ## Where they look

  Each takes a *scope* (`MishkaAutomation.Hub.Numbers.scope/2`): one site's id, or a master for every site
  at once, through the reads held to masters. Nil has nothing to read. A row says whose it is: its
  `site_id`, and with every site its `site` with the name, read in one query more.

  ## Telemetry

    * `[:mishka_cms, :automation_tool, :used]` after `numbers/3`, with the measurement `:calls`
      and the metadata `:tool` and `:site_id`.
  """

  require Ash.Expr
  require Ash.Query
  require Ash.Sort

  alias MishkaAutomation.{Bot, Bots, HubCall, HubClient, People, StepRun, Workflow}
  alias MishkaAutomation.Helpers.Reads
  alias MishkaAutomation.Hub.Numbers
  alias MishkaAutomation.SiteClock
  alias MishkaAutomation.StepType.Page.Numbers.Median
  alias MishkaAutomation.Workflow.Readable

  @step "cms.tool_call"
  @agent_days 30
  @event [:mishka_cms, :automation_tool, :used]
  @per 50

  # Each log's or record's read of every site, which is held to masters.
  @every_site %{
    StepRun => :every_site,
    HubCall => :master_numbers,
    HubClient => :master_of_calls,
    Bot => :master_list,
    Workflow => :master_list
  }

  @typedoc "A tool's numbers, see the moduledoc."
  @type numbers :: %{
          calls: non_neg_integer(),
          asked: non_neg_integer(),
          refused: non_neg_integer(),
          usual_ms: non_neg_integer() | nil,
          bars: [non_neg_integer()]
        }

  @typedoc "What `used_by/4` answers."
  @type used_by :: %{
          workflows: [map()],
          count: non_neg_integer(),
          tool_steps: non_neg_integer(),
          ai_steps: non_neg_integer()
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
  The tool a draft step, or a step of a built definition, calls: its `tool` setting when it is a
  "Use a CMS tool" step, else nil.
  """
  @spec tool_of(map() | nil) :: String.t() | nil
  def tool_of(%{type: type, settings: %{tool: name}}),
    do: tool_of(%{"type" => type, "settings" => %{"tool" => name}})

  def tool_of(%{"type" => @step, "settings" => %{"tool" => name}})
      when is_binary(name) and name != "",
      do: name |> String.trim() |> String.downcase() |> String.slice(0, 160)

  def tool_of(_step), do: nil

  @doc """
  The tools a draft step may call, each once: `tool_of/1`'s, or the ones its `tools` setting lists
  (an AI agent step gives them to its model).
  """
  @spec tools_of(map() | nil) :: [String.t()]
  def tools_of(%{"settings" => %{"tools" => [_one | _more] = names}} = step) do
    listed = for name <- names, is_binary(name), name != "", do: String.slice(name, 0, 160)
    Enum.uniq(List.wrap(tool_of(step)) ++ listed)
  end

  def tools_of(step), do: step |> tool_of() |> List.wrap()

  @doc "Whether a step run's notification is a tool call: its step run keeps a tool."
  @spec call?(Ash.Notifier.Notification.t()) :: boolean()
  def call?(%{data: %{tool: tool}}), do: is_binary(tool)
  def call?(_notification), do: false

  @doc "How many days back `library/3` counts the agents that called a tool."
  @spec agent_days() :: pos_integer()
  def agent_days, do: @agent_days

  @doc """
  Every tool in `names` in `scope`, see the moduledoc: `%{name => %{calls: today, workflows: n, agents: n}}`, a
  tool nobody uses left out; its calls are its steps' and the hub's, its agents the MCP clients
  that called it through the hub in the last `agent_days/0` days. Four queries, whatever the number
  of tools.
  """
  @spec library([String.t()], Numbers.scope(), DateTime.t()) :: %{
          String.t() => %{
            calls: non_neg_integer(),
            workflows: non_neg_integer(),
            agents: non_neg_integer()
          }
        }
  def library(names, scope, now \\ DateTime.utc_now())
  def library(_names, nil, _now), do: %{}
  def library([], _scope, _now), do: %{}

  def library(names, scope, now) do
    today = SiteClock.day_start(scope, now)

    steps =
      StepRun
      |> scoped(scope)
      |> Ash.Query.filter(tool in ^names and inserted_at >= ^today and not superseded?)
      |> counts(names, scope, &Ash.Query.filter(StepRun, tool == ^&1))

    hub =
      HubCall
      |> scoped(scope)
      |> Ash.Query.filter(tool in ^names and inserted_at >= ^today and counted?)
      |> counts(names, scope, &Ash.Query.filter(HubCall, tool == ^&1))

    calls = Map.merge(steps, hub, fn _name, step_calls, hub_calls -> step_calls + hub_calls end)

    workflows = Workflow |> scoped(scope) |> counts(names, scope, &holding(&1, scope))

    agents = agent_counts(names, scope, DateTime.add(now, -@agent_days, :day))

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

  # The workflows that use a tool, by the one read of the Library's list and the tool's own page:
  # archived ones and the ones bots keep for themselves are none of them.
  defp holding(name, scope) do
    action = if is_binary(scope), do: :holding_tool, else: :master_holding_tool
    Ash.Query.for_read(Workflow, action, %{name: name}, read_as(scope))
  end

  # The distinct MCP clients that called each tool through the hub since `since`, one query.
  defp agent_counts(names, scope, since) do
    HubCall
    |> scoped(scope)
    |> Ash.Query.filter(tool in ^names and inserted_at >= ^since and not is_nil(client_id))
    |> counts(names, scope, &Ash.Query.filter(HubCall, tool == ^&1),
      field: :client_id,
      uniq?: true
    )
  end

  # One count of each tool in one query; `field:` and `uniq?:` count a field's distinct values.
  defp counts(query, names, scope, of, count \\ []) do
    query
    |> Ash.aggregate(
      Enum.map(names, &{&1, :count, [query: of.(&1)] ++ count}),
      read_as(scope)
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
  @spec numbers(String.t(), Numbers.scope(), DateTime.t()) ::
          {:ok, numbers()} | {:error, term()}
  def numbers(name, scope, now \\ DateTime.utc_now())
  def numbers(_name, nil, _now), do: {:ok, none()}

  def numbers(name, scope, now) do
    first = now |> hour_start() |> DateTime.add(-23, :hour)
    week = DateTime.add(now, -7, :day)

    from = min_time(first, week)
    today = SiteClock.day_start(scope, now)

    steps =
      StepRun
      |> scoped(scope)
      |> Ash.Query.filter(tool == ^name and inserted_at >= ^from and not superseded?)
      |> Ash.aggregate(aggregates(StepRun, today, week, first), read_as(scope))

    hub =
      HubCall
      |> scoped(scope)
      |> Ash.Query.filter(tool == ^name and inserted_at >= ^from and counted?)
      |> Ash.aggregate(aggregates(HubCall, today, week, first), read_as(scope))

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

  # A site's rows on its tenant; a master's every site's rows, through the read held to masters.
  defp scoped(resource, site_id) when is_binary(site_id), do: Ash.Query.new(resource)

  defp scoped(resource, master),
    do: Ash.Query.for_read(resource, Map.fetch!(@every_site, resource), %{}, read_as(master))

  defp read_as(site_id) when is_binary(site_id), do: [tenant: site_id, authorize?: false]
  defp read_as(master), do: [actor: master, authorize?: false]

  # With every site, each row's site by name.
  defp with_site(query, site_id) when is_binary(site_id), do: query
  defp with_site(query, _master), do: Ash.Query.load(query, site: [:name])

  defp whose(%{site_id: site_id, site: %{name: name}}) when is_binary(name),
    do: %{site_id: site_id, site: %{name: name}}

  defp whose(%{site_id: site_id}), do: %{site_id: site_id, site: nil}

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

  defp asked(query),
    do: Ash.Query.filter(query, not is_nil(card_id) or asked_first or outcome == :asked)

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
  The workflows in `scope` whose steps may call the tool `name`, archived ones left out, the
  latest changed `limit` of them, the busiest today first: `%{workflows: [used], count: n,
  tool_steps: n, ai_steps: n}`. A `used` is a map of the workflow's `id`, `name`, `state`, whose it is (`site_id`, `site`), its steps
  that name the tool (`steps`, their names) and its calls today (`calls`). `count` is every such
  workflow, `tool_steps` those that hold it in a "Use a CMS tool" step, `ai_steps` how many steps of
  their drafts list it for a model. One query, and one for the three counts.
  """
  @spec used_by(String.t(), Numbers.scope(), pos_integer(), DateTime.t()) ::
          {:ok, used_by()} | {:error, term()}
  def used_by(name, scope, limit \\ 20, now \\ DateTime.utc_now())

  def used_by(_name, nil, _limit, _now),
    do: {:ok, %{workflows: [], count: 0, tool_steps: 0, ai_steps: 0}}

  def used_by(name, scope, limit, now) do
    today = SiteClock.day_start(scope, now)
    opts = read_as(scope)
    of_today = Ash.Expr.expr(tool == ^name and inserted_at >= ^today)
    query = holding(name, scope)

    with {:ok, counts} <- Ash.aggregate(query, held_in(name), opts),
         {:ok, %{results: workflows}} <-
           query
           |> Ash.Query.select([:id, :site_id, :name, :state, :draft])
           |> Ash.Query.unset([:load])
           |> with_site(scope)
           |> Ash.Query.aggregate(:tool_calls_today, :count, [:runs, :step_runs],
             query: [filter: of_today],
             multitenancy: :bypass
           )
           |> Ash.Query.aggregate(:hub_calls_today, :count, [:runs, :hub_calls],
             query: [filter: Ash.Expr.expr(^of_today and counted?)],
             multitenancy: :bypass
           )
           |> Ash.read([page: [limit: limit]] ++ opts) do
      used = workflows |> Enum.map(&used(&1, name)) |> Enum.sort_by(& &1.calls, :desc)
      {:ok, %{counts | ai_steps: counts.ai_steps || 0} |> Map.put(:workflows, used)}
    end
  end

  # The three counts of the workflows that hold the tool, in one query over their drafts' steps.
  defp held_in(name) do
    listed =
      Ash.Expr.expr(
        fragment(
          "(SELECT count(*) FROM jsonb_path_query(?, '$.steps[*].settings.tools') AS t WHERE t @> to_jsonb(?::text))",
          draft,
          ^name
        )
      )

    called =
      Ash.Query.filter(
        Workflow,
        fragment(
          "EXISTS (SELECT 1 FROM jsonb_path_query(?, '$.steps[*]') AS s WHERE s->>'type' = ? AND lower(btrim(s->'settings'->>'tool')) = ?)",
          draft,
          ^@step,
          ^name
        )
      )

    [
      {:count, :count, []},
      {:tool_steps, :count, query: called},
      {:ai_steps, :sum, expr: listed, expr_type: :integer}
    ]
  end

  defp used(workflow, name) do
    workflow
    |> whose()
    |> Map.merge(%{
      id: workflow.id,
      name: workflow.name,
      state: workflow.state,
      steps: steps(Readable.of(workflow), name),
      calls:
        (workflow.aggregates[:tool_calls_today] || 0) +
          (workflow.aggregates[:hub_calls_today] || 0)
    })
  end

  @doc """
  The bots in `scope` that may call the tool `name`, archived ones left out, by name, at most
  `limit`: `%{bots: [%{id:, name:, state:, site_id:, site:}], count: n}`. A viewer who may not read bots is told how many,
  not which. One query and its count.
  """
  @spec bots(String.t(), Numbers.scope(), map(), pos_integer()) ::
          {:ok, %{bots: [map()], count: non_neg_integer()}} | {:error, term()}
  def bots(name, scope, viewer, limit \\ 20)
  def bots(_name, nil, _viewer, _limit), do: {:ok, %{bots: [], count: 0}}

  def bots(name, scope, viewer, limit) do
    query =
      Bot
      |> scoped(scope)
      |> Ash.Query.filter(is_nil(archived_at) and fragment("? = ANY(?)", ^name, tools))

    case Bots.Page.may_read?(viewer) do
      true -> named_bots(query, scope, limit)
      false -> counted_bots(query, scope)
    end
  end

  defp counted_bots(query, scope) do
    with {:ok, count} <- Ash.count(query, read_as(scope)),
         do: {:ok, %{bots: [], count: count}}
  end

  defp named_bots(query, scope, limit) do
    page = [limit: limit, offset: 0, count: true]

    with {:ok, %{results: bots, count: count}} <-
           query
           |> Ash.Query.unset([:load, :sort])
           |> Ash.Query.select([:id, :site_id, :name])
           |> Ash.Query.load(:state)
           |> with_site(scope)
           |> Ash.Query.sort(name: :asc, id: :asc)
           |> Ash.read([page: page] ++ read_as(scope)),
         do: {:ok, %{bots: Enum.map(bots, &bot/1), count: count}}
  end

  defp bot(bot), do: bot |> whose() |> Map.merge(Map.take(bot, [:id, :name, :state]))

  @doc """
  The agents (MCP clients, a key or an agent's sign-in) in `scope` that called the tool `name`
  through the hub in the last `agent_days/0` days, the ones `library/3` counts, the busiest first,
  at most `limit`: `%{agents: [agent], count: n}`, each a map of the client's `id`, `name`, `kind`,
  whose it is (`site_id`, `site`), its `calls` in those days and its last call (`last_at`). One query and its count.
  """
  @spec agents(String.t(), Numbers.scope(), pos_integer(), DateTime.t()) ::
          {:ok, %{agents: [map()], count: non_neg_integer()}} | {:error, term()}
  def agents(name, scope, limit \\ 20, now \\ DateTime.utc_now())
  def agents(_name, nil, _limit, _now), do: {:ok, %{agents: [], count: 0}}

  def agents(name, scope, limit, now) do
    since = DateTime.add(now, -@agent_days, :day)
    of_tool = [filter: Ash.Expr.expr(tool == ^name and inserted_at >= ^since)]

    HubClient
    |> scoped(scope)
    |> Ash.Query.filter(exists(calls, tool == ^name and inserted_at >= ^since))
    |> Ash.Query.select([:id, :site_id, :name, :kind])
    |> with_site(scope)
    |> Ash.Query.aggregate(:tool_calls, :count, :calls, query: of_tool, multitenancy: :bypass)
    |> Ash.Query.aggregate(:last_call_at, :max, :calls,
      field: :inserted_at,
      query: of_tool,
      multitenancy: :bypass
    )
    |> Ash.Query.sort(busiest_first(name, since))
    |> Ash.read([page: [limit: limit, offset: 0, count: true]] ++ read_as(scope))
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
           query: [filter: tool == ^name and inserted_at >= ^since],
           multitenancy: :bypass
         ),
         :integer
       ), :desc},
      {Ash.Sort.expr_sort(
         max(calls,
           field: :inserted_at,
           query: [filter: tool == ^name and inserted_at >= ^since],
           multitenancy: :bypass
         ),
         :utc_datetime_usec
       ), :desc}
    ]
  end

  defp agent(client) do
    client
    |> whose()
    |> Map.merge(%{
      id: client.id,
      name: client.name,
      kind: client.kind,
      calls: client.aggregates[:tool_calls] || 0,
      last_at: client.aggregates[:last_call_at]
    })
  end

  @doc "The names of the steps of a draft that may call the tool `name` (`tools_of/1`)."
  @spec steps(map() | nil, String.t()) :: [String.t()]
  def steps(%{"steps" => steps}, name) when is_list(steps) do
    for step <- steps, is_map(step), name in tools_of(step), do: step["name"] || step["id"]
  end

  def steps(_draft, _name), do: []

  @doc """
  The latest calls of the tool `name` in `scope`, newest first, at most `per/0`: each a map of
  its step run's `id`, whose it is (`site_id`, `site`), when it started (`at`), its workflow (`workflow_id`, `workflow_name`), its
  run (`run_id`, `run_number`), whom it acts as (`acts_as`, `{:person, name}` as
  `viewer` may read them (`MishkaAutomation.People.name/4`, a bot by its name), or what started the run), its `result` (`:answered`, `:asked` while a person has not answered yet, `:waits` while
  the tool does not run on the site, `:refused`
  when it failed), whether a person was asked (`asked?`), how long it took (`ms`, nil while it
  runs or waits), what it was sent (`sent`, its settings, secrets hidden) and what came back (`back`, its
  output or its error). One query, and one for the masters when a run acts as one.
  """
  @spec calls(String.t(), Numbers.scope(), map() | nil) :: {:ok, [map()]} | {:error, term()}
  def calls(name, scope, viewer \\ nil)
  def calls(_name, nil, _viewer), do: {:ok, []}

  def calls(name, scope, viewer) do
    StepRun
    |> scoped(scope)
    |> Ash.Query.filter(tool == ^name and not superseded?)
    |> Ash.Query.select([
      :id,
      :site_id,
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
      :acts_as_id,
      :acts_as_email,
      :acts_as_name,
      :started_by_kind,
      :asked?
    ])
    |> with_site(scope)
    |> Ash.Query.sort(inserted_at: :desc)
    |> Ash.Query.limit(@per)
    |> Ash.read(read_as(scope))
    |> case do
      {:ok, step_runs} -> {:ok, step_runs |> Enum.map(&call/1) |> with_names(viewer)}
      {:error, error} -> {:error, error}
    end
  end

  @doc """
  The latest calls of the tool `name` that passed the MCP hub's door in `scope`
  (`MishkaAutomation.HubCall`, a "Use a CMS tool" step's own left out: `calls/2` has it), newest
  first, at most `per/0`, in the shape of `calls/2`. One a run made (an AI agent step's, a
  script's) names its workflow and its run, `via: :run`. One of an agent or a page has the
  client's name where a workflow's would stand (`workflow_name`, nil for none), no run and
  `via: :hub`. One query, and one for the masters when a call acts as one.
  """
  @spec hub_calls(String.t(), Numbers.scope(), map() | nil) :: {:ok, [map()]} | {:error, term()}
  def hub_calls(name, scope, viewer \\ nil)
  def hub_calls(_name, nil, _viewer), do: {:ok, []}

  def hub_calls(name, scope, viewer) do
    HubCall
    |> scoped(scope)
    |> Ash.Query.filter(tool == ^name and counted?)
    |> Ash.Query.select([
      :id,
      :site_id,
      :inserted_at,
      :outcome,
      :ms,
      :args,
      :answer,
      :card_id,
      :asked_first,
      :run_id,
      :user_id
    ])
    |> Ash.Query.load([
      :run_number,
      :run_workflow_id,
      :run_workflow_name,
      client: [:name],
      user: [:email, :name]
    ])
    |> with_site(scope)
    |> Ash.Query.sort(inserted_at: :desc)
    |> Ash.Query.limit(@per)
    |> Ash.read(read_as(scope))
    |> case do
      {:ok, hub_calls} -> {:ok, hub_calls |> Enum.map(&hub_call/1) |> with_names(viewer)}
      {:error, error} -> {:error, error}
    end
  end

  @doc "The calls of `calls/2` and `hub_calls/2` together, newest first, at most `per/0`."
  @spec merged([map()], [map()]) :: [map()]
  def merged(steps, hub),
    do: (steps ++ hub) |> Enum.sort_by(& &1.at, {:desc, DateTime}) |> Enum.take(@per)

  defp hub_call(hub_call) do
    hub_call
    |> whose()
    |> Map.merge(%{
      id: hub_call.id,
      at: hub_call.inserted_at,
      via: if(hub_call.run_number, do: :run, else: :hub),
      workflow_id: hub_call.run_workflow_id,
      workflow_name: hub_call.run_workflow_name || client_name(hub_call.client),
      run_id: hub_call.run_number && hub_call.run_id,
      run_number: hub_call.run_number,
      acts_as: account(hub_call.user_id, hub_call.user),
      result: hub_result(hub_call.outcome),
      asked?: hub_call.asked_first or hub_call.outcome == :asked or not is_nil(hub_call.card_id),
      ms: hub_call.ms,
      sent: pretty(hub_call.args),
      back: pretty(hub_call.answer)
    })
  end

  # The account a call acts as: a site's reads find no master, who belongs to no site, so their id
  # waits here for their name.
  defp account(nil, _person), do: nil
  defp account(id, %{email: email} = person) when not is_nil(email), do: {:account, id, person}
  defp account(id, _unread), do: {:account, id, nil}

  defp with_names(calls, viewer) do
    accounts = People.accounts(for %{acts_as: {:account, id, nil}} <- calls, do: id)

    Enum.map(calls, fn
      %{acts_as: {:account, id, person}} = call ->
        %{call | acts_as: {:person, People.name(person, id, viewer, accounts)}}

      call ->
        call
    end)
  end

  defp client_name(%{name: name}) when is_binary(name), do: name
  defp client_name(_none), do: nil

  defp hub_result(:ok), do: :answered
  defp hub_result(:asked), do: :asked
  defp hub_result(_refused_or_failed), do: :refused

  defp call(step_run) do
    step_run
    |> whose()
    |> Map.merge(%{
      id: step_run.id,
      at: step_run.inserted_at,
      workflow_id: step_run.workflow_id,
      workflow_name: step_run.workflow_name,
      run_id: step_run.run_id,
      run_number: step_run.run_number,
      acts_as: account(step_run.acts_as_id, starter(step_run)) || step_run.started_by_kind,
      result: result(step_run),
      asked?: step_run.asked? == true,
      ms: took(step_run),
      via: :workflow,
      sent: pretty(get_in(step_run.input || %{}, ["settings"])),
      back: pretty(step_run.error || step_run.output)
    })
  end

  defp starter(step_run), do: %{email: step_run.acts_as_email, name: step_run.acts_as_name}

  defp took(%{state: state}) when state in [:running, :waiting], do: nil
  defp took(step_run), do: step_run.run_ms

  defp result(%{state: state}) when state in [:failed, :cancelled, :skipped], do: :refused
  defp result(%{state: :waiting, asked?: true}), do: :asked
  defp result(%{state: :waiting}), do: :waits
  defp result(_step_run), do: :answered

  defp pretty(nil), do: "—"
  defp pretty(text) when is_binary(text), do: text

  defp pretty(data) do
    case Jason.encode(data, pretty: true) do
      {:ok, json} -> json
      {:error, _error} -> inspect(data, pretty: true, limit: 50)
    end
  end

  defp hour_start(now), do: %{now | minute: 0, second: 0, microsecond: {0, 6}}
end
