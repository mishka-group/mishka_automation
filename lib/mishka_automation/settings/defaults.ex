# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Settings.Defaults do
  @moduledoc """
  The one place that knows a group rule's default and every ceiling (ADR 0006). Nothing else reads
  the config. From least to most specific: the built-in value, the app config, then the
  `"automation:limits"` event, where a plugin changes them by code (per site, when it is given one):

      config :mishka_automation,
        groups: [on_failure: "fail", join: "all", max_parallel: 10, max_items: 1000,
                 max_depth: 3, max_branches: 5000, max_starts: 5, max_paths: nil],
        loops: [default: 2, max: 5],
        ceilings: [max_parallel: 50, max_items: 10_000, max_depth: 5, max_branches: 100_000,
                   loops: 100, max_starts: 20, script_ms: 10_000, script_mb: 64,
                   event_depth: 10, memory_at_once_node: 10_000, memory_share: 30,
                   memory_per_second: 20_000, answer_mb: 5, answer_ms: 5000],
        engine: [slice_seconds: 600, attempt_max_seconds: 1200, job_timeout_seconds: 1500,
                 call_starts_per_second: nil],
        runs: [max_seconds: 86_400, count_waiting: false, at_once: 20, steps_at_once: 4, calls_at_once: 20,
               signal_depth: 5, event_depth: 3, refused_before_skip: 3],
        scripts: [max_ms: 1000, max_mb: 16],
        memory: [at_once: 500, per_second: 2_000, max_run_ms: 10_000, max_delay_ms: 5_000,
                 max_loops: 10, max_input_kb: 256, answer_ms: 800, answer_max_ms: 2000,
                 answer_at_once: 8],
        workflows: [delete_after_days: 90, bulk_at_once: 50]

      defmodule MyExtension.AutomationLimits do
        use MishkaInstaller.Event.Hook, event: "automation:limits", initial: %{priority: 50}

        @impl true
        def call(%{site_id: _site, ceilings: ceilings} = data),
          do: {:reply, %{data | ceilings: Map.put(ceilings, :loops, 10)}}
      end

  A site's limits sit between the app config and the event: the values the Settings page keeps
  for the site, or for every site (`MishkaAutomation.Settings.SiteLimits`), win over the config when they
  were set. They are `automation.runs.max_seconds` (how long a run may take),
  `automation.runs.at_once` (how many runs of the site are queued or running at once, sandbox
  runs and waiting runs aside; a run over
  it waits its turn, `MishkaAutomation.Resources.Actions.Fire.hold/1`),
  `automation.runs.steps_at_once` (how many steps of the site's runs and branches run at once; a
  job over it snoozes for a few seconds, `MishkaAutomation.Engine.Limits.room/1`),
  `automation.ai.calls_at_once` (the same for the steps that wait for an answer from the network, an agent's
  model first: `MishkaAutomation.Engine.Lane`),
  `automation.runs.count_waiting` (whether waiting for a person counts against it) and
  `automation.groups.max_items` (items in one loop, for a group that sets none when the workflow is
  published) and `automation.groups.max_starts` (how many triggers, each with its own line, one
  workflow may have; `max_starts/1` never answers above its ceiling).

  `groups.max_paths` is how many condition lines may leave one group on one outcome of its last
  step (`max_paths/0`): no limit by default (`nil`), a positive whole number when a developer sets
  one in the config or on `"automation:limits"`.

  A site's limit caps a workflow's own, never the other way: where a lower value is stricter, the
  lower of the two holds. A workflow's own run limit (`MishkaAutomation.Workflow`'s
  `max_run_seconds`, set on its Settings tab or beside its trigger in the builder) may only make
  its runs shorter than the site's (`run_limit/2`; `0` is no limit, so it takes the site's); a
  group's own items in one loop are held to the site's when its run opens the group
  (`MishkaAutomation.Engine.Branches`); a script step's time and memory are held to the site's
  (`script_limits/1`). The site's runs at once, starts in one workflow and whether waiting counts
  have no workflow value to cap.

  `scripts.max_ms` and `scripts.max_mb` are how long a Lua script may run and how much memory it
  may use (`MishkaAutomation.Script`): 1 s and 16 MB, which a site sets on the Settings page
  (`automation.scripts.max_ms`, `automation.scripts.max_mb`), never above the `script_ms` and
  `script_mb` ceilings (10 s, 64 MB). A script step may ask for less, never for more.

  `memory` holds the limits of memory runs (`MishkaAutomation.Memory`, ADR 0017): how many of a
  site's run at once on this node (`at_once`, 500) and start in one second (`per_second`, 2,000),
  which a site sets on the Settings page (`automation.memory.at_once`,
  `automation.memory.per_second`), how long one may take (`max_run_ms`, 10 s), the longest Wait
  step and retry pause one may sleep (`max_delay_ms`, 5 s), the runs of a loop (`max_loops`, 10)
  and the largest input (`max_input_kb`, 256). A site's in flight never pass `memory_share`
  percent (30) of the server cap in force, `memory_at_once_node` (10,000) unless a master holds
  every server lower in Settings, Memory runs (`MishkaAutomation.Memory.NodeCap`), nor its starts
  a second `memory_per_second` (20,000), so one site never holds the whole node (`memory/1`).

  Three more are of a workflow that answers a CMS event (`MishkaAutomation.Triggers.Answer`, #146):
  how long the action waits when its trigger does not say (`answer_ms`, 800), the most a trigger of
  the site may ask for (`answer_max_ms`, 2,000, `automation.memory.answer_max_ms`, never above the
  `answer_ms` ceiling, 5,000: `answer_ms/2`), and how many actions of the node wait at once
  (`answer_at_once`, 8, never more than a third of the database's connections).

  `ceilings.answer_mb` is the largest answer, in MB, a step or a connection's test reads from
  another server (`MishkaAutomation.StepType.Net`, `answer_bytes/1`): 5.

  `workflows.delete_after_days` is how many days an archived workflow with runs waits before a
  site's admin may delete it (`MishkaAutomation.Resources.Validations.MayDelete`, #56): 90 unless
  a site sets `automation.workflows.delete_after_days` on the Settings page (0: at once, once it is
  archived). One that never ran is deleted at once, and a master deletes an archived one at once,
  with its runs (`delete_after_days/1`). `workflows.bulk_at_once` is the most workflows a page
  changes at once itself; more are done in the background (`bulk_at_once/0`).

  `runs.signal_depth` is how long a chain of workflows that start each other with "Send a
  signal" may grow (`MishkaAutomation.StepType.Signal`): a signal deeper than it is refused, so
  two workflows that signal each other stop. Change it per site on the event.

  `runs.event_depth` is how long a chain of workflows that start each other through CMS events
  and signals may grow (`MishkaAutomation.Engine.Origin`, #147): an event caused by a run whose
  next run would be deeper starts nothing. 3 unless a site sets
  `automation.runs.event_depth` on the Settings page or a plugin changes it on the event, never
  above the `event_depth` ceiling (10). A run's own change never starts its own workflow again,
  whatever the depth, unless its trigger asks for it.

  `runs.refused_before_skip` is how many times in a row one connection may be refused to a
  workflow's runs (401 or 403, or "Who may use it") before that workflow's triggers stop starting
  runs and keep each start as a `skipped` run (`MishkaAutomation.Connection.Skips`, ADR 0020):
  3 unless a site sets `automation.runs.refused_before_skip` on the Settings page. A workflow's
  own "Refused calls before its runs are skipped" wins over it (`refused_before_skip/1`).

  A workflow's own `limits` and a group's `rules` sit above the defaults
  (`MishkaAutomation.Workflow.GroupRules`). A ceiling is the app's word: a value above it is refused
  when a version is published, and the engine clamps to it at run time, so lowering a ceiling never
  makes an old version stop building.
  """

  @event MishkaAutomation.Events.limits()

  @groups %{
    on_failure: "fail",
    join: "all",
    max_parallel: 10,
    max_items: 1000,
    max_depth: 3,
    max_branches: 5000,
    max_starts: 5,
    max_paths: nil
  }
  @loops %{default: 2, max: 5}
  @ceilings %{
    max_parallel: 50,
    max_items: 10_000,
    max_depth: 5,
    max_branches: 100_000,
    loops: 100,
    max_starts: 20,
    script_ms: 10_000,
    script_mb: 64,
    event_depth: 10,
    memory_at_once_node: 10_000,
    memory_share: 30,
    memory_per_second: 20_000,
    answer_mb: 5,
    answer_ms: 5_000
  }
  @engine %{
    slice_seconds: 600,
    attempt_max_seconds: 1200,
    job_timeout_seconds: 1500,
    call_starts_per_second: nil
  }
  @runs %{
    max_seconds: 86_400,
    count_waiting: false,
    at_once: 20,
    steps_at_once: 4,
    calls_at_once: 20,
    signal_depth: 5,
    event_depth: 3,
    refused_before_skip: 3
  }
  @scripts %{max_ms: 1000, max_mb: 16}
  @memory %{
    at_once: 500,
    per_second: 2_000,
    max_run_ms: 10_000,
    max_delay_ms: 5_000,
    max_loops: 10,
    max_input_kb: 256,
    answer_ms: 800,
    answer_max_ms: 2_000,
    answer_at_once: 8
  }
  @workflows %{delete_after_days: 90, bulk_at_once: 50}

  @keys %{
    max_seconds: "automation.runs.max_seconds",
    count_waiting: "automation.runs.count_waiting",
    at_once: "automation.runs.at_once",
    steps_at_once: "automation.runs.steps_at_once",
    calls_at_once: "automation.ai.calls_at_once",
    event_depth: "automation.runs.event_depth",
    refused_before_skip: "automation.runs.refused_before_skip",
    max_items: "automation.groups.max_items",
    max_starts: "automation.groups.max_starts",
    script_ms: "automation.scripts.max_ms",
    script_mb: "automation.scripts.max_mb",
    memory_at_once: "automation.memory.at_once",
    memory_per_second: "automation.memory.per_second",
    answer_max_ms: "automation.memory.answer_max_ms",
    delete_after_days: "automation.workflows.delete_after_days"
  }

  @typedoc "Every default and ceiling, after the config and the event."
  @type t :: %{
          groups: map(),
          loops: map(),
          ceilings: map(),
          engine: map(),
          runs: map(),
          scripts: map(),
          memory: map(),
          workflows: map()
        }

  @doc "The event a plugin changes the defaults and ceilings on."
  @spec event() :: String.t()
  def event, do: @event

  @doc "The defaults and ceilings for `site_id` (nil: every site's)."
  @spec get(String.t() | nil) :: t()
  def get(site_id \\ nil) do
    data = %{
      site_id: site_id,
      groups:
        :groups
        |> configured(@groups)
        |> put_set(:max_items, set(:max_items, site_id))
        |> put_set(:max_starts, set(:max_starts, site_id)),
      loops: configured(:loops, @loops),
      ceilings: configured(:ceilings, @ceilings),
      engine: configured(:engine, @engine),
      runs:
        :runs
        |> configured(@runs)
        |> put_set(:max_seconds, set(:max_seconds, site_id))
        |> put_set(:count_waiting, set(:count_waiting, site_id))
        |> put_set(:at_once, set(:at_once, site_id))
        |> put_set(:steps_at_once, set(:steps_at_once, site_id))
        |> put_set(:calls_at_once, set(:calls_at_once, site_id))
        |> put_set(:event_depth, set(:event_depth, site_id))
        |> put_set(:refused_before_skip, set(:refused_before_skip, site_id)),
      scripts:
        :scripts
        |> configured(@scripts)
        |> put_set(:max_ms, set(:script_ms, site_id))
        |> put_set(:max_mb, set(:script_mb, site_id)),
      memory:
        :memory
        |> configured(@memory)
        |> put_set(:at_once, set(:memory_at_once, site_id))
        |> put_set(:per_second, set(:memory_per_second, site_id))
        |> put_set(:answer_max_ms, set(:answer_max_ms, site_id)),
      workflows:
        :workflows
        |> configured(@workflows)
        |> put_set(:delete_after_days, set(:delete_after_days, site_id))
    }

    @event
    |> MishkaInstaller.Event.Hook.call(data)
    |> answered(data)
    |> Map.take([:groups, :loops, :ceilings, :engine, :runs, :scripts, :memory, :workflows])
  end

  @doc """
  The most runs a loop's group may make, the first run counted: the loops' `max`, never above the
  `loops` ceiling. A pipe's `max_visits` is from 2 to this (a loop that runs its group once goes
  nowhere); the draft, the builder's pipe rail and its Code view all say so with this one number.
  """
  @spec loop_ceiling() :: pos_integer()
  def loop_ceiling do
    %{loops: %{max: max}, ceilings: %{loops: hard}} = get()
    min(max, hard)
  end

  @doc """
  The runs a new loop's group makes, the first run counted: one more than the times a run may be
  sent back (`loops.default`), never above `loop_ceiling/0`.
  """
  @spec loop_runs() :: pos_integer()
  def loop_runs, do: min(get().loops.default + 1, loop_ceiling())

  @doc """
  The settings keys a site's limits are kept under: `:max_seconds`, `:count_waiting`,
  `:at_once`, `:steps_at_once`, `:calls_at_once`, `:event_depth`, `:max_items`, `:max_starts`, `:script_ms`,
  `:script_mb`, `:memory_at_once`, `:memory_per_second`, `:answer_max_ms` and `:delete_after_days`.
  """
  @spec setting_keys() :: %{atom() => String.t()}
  def setting_keys, do: @keys

  @doc """
  The defaults and ceilings Automation ships with: the built-in values and the app config, without
  any site's settings or a plugin's change. "Back to the defaults" on the Settings page goes here.
  """
  @spec shipped() :: t()
  def shipped do
    %{
      groups: configured(:groups, @groups),
      loops: configured(:loops, @loops),
      ceilings: configured(:ceilings, @ceilings),
      engine: configured(:engine, @engine),
      runs: configured(:runs, @runs),
      scripts: configured(:scripts, @scripts),
      memory: configured(:memory, @memory),
      workflows: configured(:workflows, @workflows)
    }
  end

  # A site's own value, else every site's, else nil (`MishkaCmsCore.Settings`).
  defp set(name, site_id), do: MishkaCmsCore.Settings.get(Map.fetch!(@keys, name), nil, site_id)

  defp put_set(part, :count_waiting, count?) when is_boolean(count?),
    do: %{part | count_waiting: count?}

  defp put_set(part, key, value)
       when key in [:max_ms, :max_mb] and is_integer(value) and value > 0,
       do: Map.put(part, key, value)

  defp put_set(part, key, value)
       when key not in [:max_ms, :max_mb] and is_integer(value) and value >= 0,
       do: Map.put(part, key, value)

  defp put_set(part, _key, _unset), do: part

  @doc """
  How many condition lines may leave one group on one outcome (`groups.max_paths`): a positive
  whole number, or nil for no limit, the default.
  """
  @spec max_paths() :: pos_integer() | nil
  def max_paths do
    case get().groups[:max_paths] do
      max when is_integer(max) and max > 0 -> max
      _none -> nil
    end
  end

  @doc """
  How many triggers, each starting its own line, one workflow of `site_id` may have: the site's
  `groups.max_starts`, never above the `max_starts` ceiling.
  """
  @spec max_starts(String.t() | nil) :: pos_integer()
  def max_starts(site_id) do
    %{groups: %{max_starts: max}, ceilings: %{max_starts: hard}} = get(site_id)
    min(max, hard)
  end

  @doc """
  How long a Lua script of `site_id` may run, in milliseconds, and how much memory it may use, in
  MB: the site's `scripts.max_ms` and `scripts.max_mb`, never above their ceilings.
  """
  @spec script_limits(String.t() | nil) :: %{ms: pos_integer(), mb: pos_integer()}
  def script_limits(site_id) do
    %{scripts: scripts, ceilings: ceilings} = get(site_id)

    %{
      ms: min(scripts.max_ms, Map.get(ceilings, :script_ms, 10_000)),
      mb: min(scripts.max_mb, Map.get(ceilings, :script_mb, 64))
    }
  end

  @doc "The most bytes `site_id` reads of another server's answer: the `answer_mb` ceiling."
  @spec answer_bytes(String.t() | nil) :: pos_integer()
  def answer_bytes(site_id), do: max(get(site_id).ceilings.answer_mb, 1) * 1_000_000

  @doc """
  How many runs `site_id` keeps queued or running at once (sandbox and waiting runs aside):
  the site's `runs.at_once`, at least 1.
  """
  @spec at_once(String.t() | nil) :: pos_integer()
  def at_once(site_id), do: max(get(site_id).runs.at_once, 1)

  @doc """
  How many times in a row one connection may be refused to the runs of `workflow` before its
  triggers' starts are skipped: its own `refused_before_skip`, else its site's
  `runs.refused_before_skip`, at least 1.
  """
  @spec refused_before_skip(map()) :: pos_integer()
  def refused_before_skip(%{refused_before_skip: own}) when is_integer(own) and own > 0, do: own

  def refused_before_skip(%{site_id: site_id}),
    do: max(get(site_id).runs.refused_before_skip, 1)

  @doc """
  How many days an archived workflow of `site_id` with runs waits before a site's admin may delete
  it: the site's `workflows.delete_after_days`, 0 or more (0: at once).
  """
  @spec delete_after_days(String.t() | nil) :: non_neg_integer()
  def delete_after_days(site_id) do
    site_id
    |> get()
    |> Map.get(:workflows, @workflows)
    |> Map.get(:delete_after_days, @workflows.delete_after_days)
    |> max(0)
  end

  @doc """
  The most workflows a page changes at once itself; more of them are done in the background
  (`MishkaAutomation.Bulk`): `workflows.bulk_at_once`, 0 or more.
  """
  @spec bulk_at_once() :: non_neg_integer()
  def bulk_at_once,
    do: get() |> Map.get(:workflows, @workflows) |> Map.get(:bulk_at_once, 50) |> max(0)

  @doc """
  How many steps of `site_id`'s runs and branches work at once: the site's `runs.steps_at_once`, at
  least 1. A job that finds the site at it snoozes (`MishkaAutomation.Engine.Limits.room/1`).
  """
  @spec steps_at_once(String.t() | nil) :: pos_integer()
  def steps_at_once(site_id), do: max(get(site_id).runs.steps_at_once, 1)

  @doc """
  How many steps of `site_id`'s runs and branches wait for an answer from the network at once, such as an
  agent for its model: the site's `runs.calls_at_once`, at least 1.
  """
  @spec calls_at_once(String.t() | nil) :: pos_integer()
  def calls_at_once(site_id), do: max(get(site_id).runs.calls_at_once, 1)

  @doc "How many database connections this server holds: the `pool_size` of the CMS's repo."
  @spec connections() :: pos_integer()
  def connections do
    repo = Application.fetch_env!(:mishka_cms_core, :repo)
    Keyword.get(repo.config(), :pool_size, 10)
  end

  @doc """
  How long a run may take, in seconds, `nil` for no limit: the shorter of the workflow's own
  `max_run_seconds` and the site's `runs.max_seconds` of `defaults`, so a workflow may only lower
  its site's limit. `0` or empty on one side is no limit there, and the other side holds.
  """
  @spec run_limit(integer() | nil, %{
          :runs => %{max_seconds: integer() | nil},
          optional(atom()) => term()
        }) ::
          pos_integer() | nil
  def run_limit(own, %{runs: %{max_seconds: site}}) do
    case Enum.filter([own, site], &(is_integer(&1) and &1 > 0)) do
      [] -> nil
      limits -> Enum.min(limits)
    end
  end

  defp configured(key, built_in),
    do: Map.merge(built_in, Map.new(Application.get_env(:mishka_automation, key, [])))

  defp answered(
         %{groups: _, loops: _, ceilings: _, engine: _, runs: _, scripts: _} = reply,
         _data
       ),
       do: reply

  defp answered(_reply, data), do: data

  @doc """
  The memory-run limits of `site_id` (`MishkaAutomation.Memory`): its `at_once`, never above
  `memory_share` percent of the server cap in force (`memory_share/1`), its `per_second`, never above
  `memory_per_second`, the node's cap (`node`, a master's in Settings, Memory runs, never above
  `memory_at_once_node`: `MishkaAutomation.Memory.NodeCap`) and the rest of `memory` as they are.
  """
  @spec memory(String.t() | nil) :: map()
  def memory(site_id) do
    %{memory: memory, ceilings: ceilings} = get(site_id)

    Map.merge(memory, %{
      at_once: memory.at_once |> min(memory_share(ceilings)) |> max(1),
      per_second:
        memory.per_second |> min(Map.get(ceilings, :memory_per_second, 20_000)) |> max(1),
      node: MishkaAutomation.Memory.NodeCap.get()
    })
  end

  @doc """
  The most memory runs one site may hold in flight on a node under `ceilings`: `memory_share`
  percent of the server cap in force (`MishkaAutomation.Memory.NodeCap.get/0`, a master's, a
  persistent term read), never above `memory_at_once_node`, at least one.
  """
  @spec memory_share(map()) :: pos_integer()
  def memory_share(ceilings) do
    node =
      min(Map.get(ceilings, :memory_at_once_node, 10_000), MishkaAutomation.Memory.NodeCap.get())

    max(div(node * Map.get(ceilings, :memory_share, 30), 100), 1)
  end

  @doc """
  The most milliseconds an action of `site_id` may wait for a workflow's answer
  (`MishkaAutomation.Triggers.Answer`): the site's `memory.answer_max_ms`, never above the
  `answer_ms` ceiling.
  """
  @spec answer_max_ms(String.t() | nil) :: pos_integer()
  def answer_max_ms(site_id), do: site_id |> get() |> longest_answer()

  defp longest_answer(%{memory: memory, ceilings: ceilings}),
    do:
      memory
      |> Map.get(:answer_max_ms, 2_000)
      |> min(Map.get(ceilings, :answer_ms, 5_000))
      |> max(50)

  @doc """
  How long an action of `site_id` waits for a workflow's answer, in milliseconds: the trigger's own
  `asked`, the site's `memory.answer_ms` when it says none, never above `answer_max_ms/1`.
  """
  @spec answer_ms(integer() | nil, String.t() | nil) :: pos_integer()
  def answer_ms(asked, site_id) do
    limits = get(site_id)
    min(asked || Map.get(limits.memory, :answer_ms, 800), longest_answer(limits))
  end

  @doc "`value` held to the ceiling `key`."
  @spec clamp(integer() | nil, atom(), t()) :: integer() | nil
  def clamp(nil, _key, _defaults), do: nil
  def clamp(value, key, %{ceilings: ceilings}), do: min(value, Map.fetch!(ceilings, key))
end
