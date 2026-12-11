# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.Origin do
  @moduledoc """
  Where a write came from (#147): `%{workflow_id:, run_id:, depth:}`, the run that made it and its
  place in a chain of workflows that start each other. A run a person or a schedule started is at
  depth 0; a run that a CMS event carrying an origin, or a "Send a signal" step, started is one
  deeper than the run before it. The run keeps its depth as `signal_depth`, which counts events
  and signals together.

  The engine hands every step its run's origin in its context (`:origin`,
  `MishkaAutomation.Engine.Step.given/2`), and a step type that writes through Ash passes it on
  with `opts/2`:

      Ash.update(changeset, Origin.opts(context, actor: context.actor))

  which puts `context: %{shared: %{automation_origin: origin}}` in the options. Ash hands the
  shared context on to the actions a write runs inside it, and the core's notifier and before
  hook put it in the `meta` of every event they fire (`meta.origin`), so the CMS event trigger
  tells a run's own write from a person's (`MishkaAutomation.Triggers.Taps`). Neither the actor
  (a run acts as a real person, whose own edit must start workflows) nor the process dictionary
  (a step may write from another process) carries it.

  ## The two rules

    * **Same workflow: skipped.** An event a run of a workflow caused does not start that
      workflow again (`MishkaAutomation.Resources.Actions.Fire`), unless its trigger says
      `own_changes: "start"`. Its signal is stored as `skipped` with `same_workflow_note/0`.
    * **Too deep: nothing starts.** An event whose next run would be deeper than the site's
      `runs.event_depth` (`limit/1`, 3 unless set, never above its ceiling) starts nothing, read
      in the tap with no query (`too_deep/2`).

  Each refused hop emits `[:mishka_cms, :automation_trigger, :loop_stopped]` (`stopped_event/0`)
  once, with the metadata `:site_id`, `:event`, `:workflow_id` (nil for a hop the tap refused,
  before any trigger is read), `:origin_workflow_id`, `:origin_run_id`, `:depth`, `:limit` and
  `:reason` (`:same_workflow` or `:too_deep`), and writes one `Logger.warning` line.

  An origin does not cross HTTP: a step that calls the site's own address starts a new chain at
  depth 0.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Logger

  alias MishkaAutomation.Settings.Defaults

  @stopped [:mishka_cms, :automation_trigger, :loop_stopped]
  @key :automation_origin

  @typedoc "Where a write came from."
  @type t :: %{workflow_id: String.t(), run_id: String.t(), depth: non_neg_integer()}

  @doc "Attach to it to hear a hop of a chain refused (see the moduledoc)."
  @spec stopped_event() :: [atom()]
  def stopped_event, do: @stopped

  @doc "The origin of a write `run` makes: its workflow, its id and its depth (`signal_depth`)."
  @spec of_run(map()) :: t()
  def of_run(run),
    do: %{workflow_id: run.workflow_id, run_id: run.id, depth: Map.get(run, :signal_depth) || 0}

  @doc """
  The Ash options a step's write passes, with its context's origin in the shared context, `opts`
  kept (a `:context` of its own is merged); `opts` unchanged when the context holds no origin.
  """
  @spec opts(map(), keyword()) :: keyword()
  def opts(context, opts \\ []) do
    case from(context[:origin]) do
      nil ->
        opts

      origin ->
        Keyword.update(opts, :context, shared(%{}, origin), &shared(&1, origin))
    end
  end

  defp shared(context, origin),
    do: Map.update(context, :shared, %{@key => origin}, &Map.put(&1, @key, origin))

  @doc """
  An origin read from what carried it (an event's `meta.origin`, a job's arguments, a step's
  context), with atom or string keys; nil when it is not one.
  """
  @spec from(term()) :: t() | nil
  def from(%{workflow_id: workflow_id, run_id: run_id, depth: depth})
      when is_binary(workflow_id) and is_binary(run_id) and is_integer(depth) and depth >= 0,
      do: %{workflow_id: workflow_id, run_id: run_id, depth: depth}

  # A job's arguments come back from JSON with string keys.
  def from(%{"workflow_id" => workflow_id, "run_id" => run_id, "depth" => depth}),
    do: from(%{workflow_id: workflow_id, run_id: run_id, depth: depth})

  def from(_given), do: nil

  @doc "The origin an event's `meta` carries (`meta.origin`, put by the core), or nil."
  @spec of_meta(map() | nil) :: t() | nil
  def of_meta(%{origin: origin}), do: from(origin)
  def of_meta(_meta), do: nil

  @doc "The depth of the run an event with `origin` starts: one more than its own, 0 for none."
  @spec next_depth(t() | nil) :: non_neg_integer()
  def next_depth(nil), do: 0
  def next_depth(%{depth: depth}), do: depth + 1

  @doc """
  How deep a chain of workflows of `site_id` may grow: the site's `runs.event_depth`, never above
  the `event_depth` ceiling. The settings cache and the limits event, no query.
  """
  @spec limit(String.t() | nil) :: non_neg_integer()
  def limit(site_id) do
    %{runs: runs, ceilings: ceilings} = Defaults.get(site_id)
    min(Map.get(runs, :event_depth, 3), Map.get(ceilings, :event_depth, 10))
  end

  @doc """
  `{:too_deep, depth, limit}` when the run an event with `origin` would start is deeper than
  `limit`, else `:ok`; an event with no origin is never too deep.
  """
  @spec too_deep(t() | nil, non_neg_integer()) :: :ok | {:too_deep, pos_integer(), integer()}
  def too_deep(nil, _limit), do: :ok

  def too_deep(origin, limit) do
    case next_depth(origin) do
      depth when depth > limit -> {:too_deep, depth, limit}
      _within -> :ok
    end
  end

  @doc "Whether an event with `origin` was caused by a run of `workflow_id` itself."
  @spec own?(t() | nil, String.t()) :: boolean()
  def own?(%{workflow_id: workflow_id}, workflow_id), do: true
  def own?(_origin, _workflow_id), do: false

  @doc "The sentence a signal a run's own change did not start is stored with."
  @spec same_workflow_note() :: String.t()
  def same_workflow_note, do: gettext("This workflow's own change did not start it again.")

  @doc """
  `:ok` unless the event of `origin` was made by a run of `workflow_id`, the trigger's own, and
  `trigger` does not say `own_changes: "start"`: then the hop is told (`stopped/1`, reason
  `:same_workflow`) and the answer is `{:skipped, same_workflow_note()}`. A durable fire
  (`MishkaAutomation.Resources.Actions.Fire`) and a memory one (`MishkaAutomation.Memory.Fire`)
  both ask it.
  """
  @spec not_own(map(), String.t(), t() | nil) :: :ok | {:skipped, String.t()}
  def not_own(_trigger, _workflow_id, nil), do: :ok
  def not_own(%{settings: %{"own_changes" => "start"}}, _workflow_id, _origin), do: :ok

  def not_own(trigger, workflow_id, origin) do
    case own?(origin, workflow_id) do
      true ->
        stopped(%{
          site_id: trigger.site_id,
          event: trigger.settings["event"],
          workflow_id: workflow_id,
          origin: origin,
          depth: next_depth(origin),
          limit: limit(trigger.site_id),
          reason: :same_workflow
        })

        {:skipped, same_workflow_note()}

      false ->
        :ok
    end
  end

  @doc """
  Says once that a hop was refused (see the moduledoc): the telemetry event and one warning line.
  `facts` holds `:site_id`, `:event`, `:workflow_id`, `:origin`, `:depth`, `:limit` and `:reason`.
  """
  @spec stopped(map()) :: :ok
  def stopped(%{origin: origin, reason: reason} = facts) do
    :telemetry.execute(@stopped, %{}, %{
      site_id: facts.site_id,
      event: facts.event,
      workflow_id: facts[:workflow_id],
      origin_workflow_id: origin.workflow_id,
      origin_run_id: origin.run_id,
      depth: facts.depth,
      limit: facts.limit,
      reason: reason
    })

    Logger.warning(fn -> line(reason, facts, origin) end)
  end

  defp line(:same_workflow, facts, origin),
    do:
      "automation: #{facts.event} on site #{facts.site_id} did not start workflow " <>
        "#{facts.workflow_id}: it was caused by its own run #{origin.run_id}"

  defp line(:too_deep, facts, origin),
    do:
      "automation: #{facts.event} on site #{facts.site_id} started nothing: it was caused by " <>
        "run #{origin.run_id} of workflow #{origin.workflow_id}, and a run it started would be " <>
        "#{facts.depth} deep in a chain of workflows, over the site's #{facts.limit}"
end
