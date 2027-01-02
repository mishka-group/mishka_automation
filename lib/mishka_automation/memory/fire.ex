# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Memory.Fire do
  @moduledoc """
  A trigger of a memory workflow fires (#142, ADR 0017): the checks a durable fire makes
  (`MishkaAutomation.Resources.Actions.Fire`) that need no row, then a memory run. It stores no
  `MishkaAutomation.Signal`: a fire that started nothing is counted and told
  (`MishkaAutomation.Memory.rejected/2`), and a failed run is kept among the workflow's last
  failures.

  In order:

    1. the trigger is on and not removed, Automation is on for the site
       (`MishkaAutomation.Settings.Switch`), the workflow is live, and the event was not made by
       a run of this same workflow while its trigger does not say `own_changes: "start"`
       (`MishkaAutomation.Engine.Origin.not_own/3`), and the run it would start is not deeper in
       its chain than the site allows (`MishkaAutomation.Engine.Origin.not_too_deep/3`, a call to
       the site's own webhook from one of its runs), else `{:skipped, sentence}`; and the
       workflow's own person holds the permission it asks of whoever starts it
       (`MishkaAutomation.Workflow.StarterPermission`), else `{:skipped, sentence}`, kept as a
       `skipped` run among the first failures of the minute; and nothing its steps surely need is
       missing (`MishkaAutomation.Engine.Needs`), else `{:refused, :workflow_waits}`, kept the same way;
    2. the same event id was not heard by this node's trigger within ten minutes, while the
       trigger keeps `dedupe` (`MishkaAutomation.Memory.Triggers.first?/2`), else
       `{:repeated, sentence}`; and the workflow does not skip its runs while a connection is
       refused (ADR 0020), else `{:skipped, sentence}`, kept as a `skipped` run among the first
       failures of the minute (`MishkaAutomation.Memory.Stats.skipped/3`). The id is forgotten again when the start is refused, or when the
       run does not end `:ok` (`MishkaAutomation.Memory.Triggers.unsee/1`, from the run or its
       watcher), so a caller told to come back, or whose run failed, may send it again;
       And a message from outside is within the limits of its door (`MishkaAutomation.Guard.Limits`), else
       `{:limited, sentence, seconds}`, kept the same way, with when to come again;
    3. the live version's plan builds (`MishkaAutomation.Memory.Plan.fetch/1`), else
       `{:refused, :not_memory_capable}`;
    4. what was heard fits the workflow's own input shape, when it has one, as a durable start asks
       (`MishkaAutomation.Schema.cast/2`): the run reads the values the shape gives, its defaults
       among them. Else `{:failed, sentence}`, the durable signal's word and sentence, kept as a `skipped`
       run among the first failures of the minute;
    5. the run starts (`MishkaAutomation.Memory.start/3`): `{:started, key}`, or, when the caller
       waits for the answer (`respond: "output"`), `{:answered, outcome, answer}` once it ended
       (`MishkaAutomation.Memory.call/3`). A start a limit refused is `{:refused, reason}`, or
       `:spill` when the workflow says to run it durable when full (`limits.memory.on_full:
       "spill"`), while the node drains for a deploy, or always while the site or the workflow
       moved its memory runs to durable (`:durable`) or the site is no longer among the memory
       sites (`:off`): the caller then fires the trigger as a durable one
       (`MishkaAutomation.Memory.spills?/2`), and the start is counted as spilled, not refused.

  A durable workflow's start limit a minute (`per_minute`) does not hold here; a memory
  workflow's starts are held by the site's starts a second (`automation.memory.per_second`), and
  by its own `memory_at_once` (`:workflow_limit`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Connection.Skips
  alias MishkaAutomation.Engine.{Needs, Origin}
  alias MishkaAutomation.Guard.{Limits, Trusted, Words}
  alias MishkaAutomation.Memory
  alias MishkaAutomation.Memory.{Plan, Stats, Triggers}
  alias MishkaAutomation.Resources.Actions.Fire
  alias MishkaAutomation.Schema
  alias MishkaAutomation.Workflow.Trigger

  @typedoc "What a memory fire did."
  @type fired ::
          {:started, String.t()}
          | {:answered, Memory.Run.outcome() | :answered | :crashed | :cancelled, map()}
          | {:skipped | :repeated | :failed, String.t()}
          | {:limited, String.t(), pos_integer()}
          | {:refused, Memory.refusal() | :workflow_waits}
          | :spill

  @doc """
  Fires the trigger of `entry` (`MishkaAutomation.Memory.Triggers.entry/2`) with `event_id` and
  `payload`. `opts`: `:wait` (`true` to wait for the run's answer), `:started_by_kind`
  (`:webhook`, `:event`), `:within`, the most milliseconds the run has, and for a CMS event its `:writer` and, when a run caused it, its `:origin` and the `:depth` the
  new run is at.
  """
  @spec fire(map(), String.t() | nil, map(), keyword()) :: fired()
  def fire(%{trigger: trigger, workflow: workflow}, event_id, payload, opts \\ []) do
    with :ok <- Fire.live(trigger, workflow),
         :ok <- Origin.not_own(trigger, workflow.id, Origin.from(opts[:origin])),
         :ok <- Origin.not_too_deep(trigger, workflow.id, Origin.from(opts[:origin])),
         :ok <- may_start(workflow, trigger, payload, opts),
         :ok <- not_missing(workflow, trigger, payload, opts),
         {:ok, seen} <- fresh(trigger, event_id),
         :ok <- not_skipping(workflow, trigger, payload, opts, seen),
         :ok <- within_limits(workflow, trigger, payload, opts, seen) do
      workflow
      |> plan()
      |> go(payload, trigger, workflow, event_id, Keyword.put(opts, :seen, seen))
    end
  end

  defp fresh(%{dedupe: true, id: id}, event_id) when is_binary(event_id) do
    case Triggers.first?(id, event_id) do
      true -> {:ok, {id, event_id}}
      false -> {:repeated, gettext("This event already started a run.")}
    end
  end

  defp fresh(_trigger, _event_id), do: {:ok, nil}

  defp may_start(%{start_refusal: "" <> sentence} = workflow, trigger, payload, opts),
    do: skipped(workflow, sentence, trigger, payload, opts)

  defp may_start(_workflow, _trigger, _payload, _opts), do: :ok

  # A memory run is over within seconds and waits for nothing, so it does not start. Its caller
  # hears that it can't run now, and the workflow's people why, in a sample.
  defp not_missing(workflow, trigger, payload, opts) do
    needs = Map.get(workflow.needs, trigger.start_key || Trigger.main_key(), [])

    case Needs.missing(needs, workflow.site_id) do
      missing when missing == %{} -> :ok
      missing -> waits(workflow, Needs.refused_memory_note(missing), trigger, payload, opts)
    end
  end

  defp waits(workflow, note, trigger, payload, opts) do
    {:skipped, _note} = skipped(workflow, note, trigger, payload, opts)
    {:refused, :workflow_waits}
  end

  defp not_skipping(%{skipping_connection_id: id} = workflow, trigger, payload, opts, seen)
       when is_binary(id) do
    Triggers.unsee(seen)
    skipped(workflow, Skips.note(workflow), trigger, payload, opts)
  end

  defp not_skipping(_workflow, _trigger, _payload, _opts, _seen), do: :ok

  # A run in memory waits for nobody, so what would be held is refused too.
  defp within_limits(workflow, trigger, payload, opts, seen) do
    given = opts |> Map.new() |> Map.merge(%{payload: payload, waits: false})

    with {:limited, said, _seconds} = limited <- Limits.asked(trigger, given) do
      Triggers.unsee(seen)
      {:skipped, _note} = skipped(workflow, said, trigger, payload, opts)
      limited
    end
  end

  defp skipped(workflow, note, trigger, payload, opts) do
    Stats.skipped(workflow, note, %{
      input: payload,
      start_key: trigger.start_key,
      started_by_kind: opts[:started_by_kind] || :webhook
    })

    {:skipped, note}
  end

  defp plan(workflow) do
    case Plan.fetch(workflow.live_version_id) do
      {:ok, plan} ->
        {:ok, plan}

      {:error, _reason} ->
        {:error, reason} =
          Memory.rejected(
            %{workflow_id: workflow.id, site_id: workflow.site_id},
            :not_memory_capable
          )

        {:refused, reason}
    end
  end

  defp go({:refused, _reason} = refused, _payload, _trigger, _workflow, _event_id, opts) do
    Triggers.unsee(opts[:seen])
    refused
  end

  defp go({:ok, plan}, payload, trigger, workflow, event_id, opts) do
    case shaped(plan.inputs, payload) do
      {:ok, input} ->
        begin(plan, input, trigger, workflow, event_id, opts)

      {:error, errors} ->
        Triggers.unsee(opts[:seen])
        note = Enum.map_join(errors, " ", & &1.message)
        {:skipped, _note} = skipped(workflow, note, trigger, payload, opts)
        {:failed, note}
    end
  end

  defp shaped(nil, payload), do: {:ok, payload}
  defp shaped(shape, payload), do: Schema.cast(shape, payload)

  defp begin(plan, input, trigger, workflow, event_id, opts) do
    start = [
      key: event_id,
      start_key: trigger.start_key,
      start_type: trigger.type,
      started_by_kind: opts[:started_by_kind] || :webhook,
      level: workflow.level,
      at_once: workflow.memory_at_once,
      memory_state: workflow.memory_state,
      seen: opts[:seen],
      depth: opts[:depth],
      trigger_id: trigger.id,
      touched: touched(trigger, input, opts),
      within: opts[:within]
    ]

    case opts[:wait] do
      true -> plan |> Memory.call(input, start) |> answered(plan, opts[:seen])
      _not -> plan |> Memory.start(input, start) |> started(plan, opts[:seen])
    end
  end

  defp touched(%{type: type, settings: settings} = trigger, input, opts) do
    carried = opts |> Map.new() |> Words.carried()

    type
    |> Fire.type()
    |> Words.of_start(type, settings, input, carried, Trusted.name(trigger))
  end

  defp started({:ok, %{key: key}}, _plan, _seen), do: {:started, key}
  defp started({:error, reason}, plan, seen), do: refused(reason, plan, seen)

  defp answered({:error, reason}, plan, seen), do: refused(reason, plan, seen)
  defp answered({outcome, answer}, _plan, _seen), do: {:answered, outcome, answer}

  # A start nothing ran forgets its event id, so the caller's next try is not a repeat.
  defp refused(reason, plan, seen) do
    Triggers.unsee(seen)
    full(reason, plan)
  end

  defp full(reason, plan) do
    case Memory.spills?(plan, reason) do
      true -> :spill
      false -> {:refused, reason}
    end
  end
end
