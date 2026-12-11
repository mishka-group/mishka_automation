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
       (`MishkaAutomation.Settings.Switch`) and the workflow is live, else `{:skipped, sentence}`;
    2. the same event id was not heard by this node's trigger within ten minutes, while the
       trigger keeps `dedupe` (`MishkaAutomation.Memory.Triggers.first?/2`), else
       `{:repeated, sentence}`;
    3. the live version's plan builds (`MishkaAutomation.Memory.Plan.fetch/1`), else
       `{:refused, :not_memory_capable}`;
    4. the run starts (`MishkaAutomation.Memory.start/3`): `{:started, key}`, or, when the caller
       waits for the answer (`respond: "output"`), `{:answered, outcome, answer}` once it ended
       (`MishkaAutomation.Memory.call/3`). A start a limit refused is `{:refused, reason}`, or
       `:spill` when the workflow says to run it durable when full (`limits.memory.on_full:
       "spill"`): the caller then fires the trigger as a durable one.

  A durable workflow's start limit a minute (`per_minute`) does not hold here; a memory
  workflow's starts are held by the site's starts a second (`automation.memory.per_second`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Memory
  alias MishkaAutomation.Memory.{Plan, Triggers}
  alias MishkaAutomation.Settings.Switch

  @limits [:rate_limit, :site_limit, :node_limit]

  @typedoc "What a memory fire did."
  @type fired ::
          {:started, String.t()}
          | {:answered, Memory.Run.outcome() | :crashed, map()}
          | {:skipped | :repeated, String.t()}
          | {:refused, Memory.refusal()}
          | :spill

  @doc """
  Fires the trigger of `entry` (`MishkaAutomation.Memory.Triggers.entry/2`) with `event_id` and
  `payload`. `opts`: `:wait` (`true` to wait for the run's answer) and `:started_by_kind`
  (`:webhook`, `:event`).
  """
  @spec fire(map(), String.t() | nil, map(), keyword()) :: fired()
  def fire(%{trigger: trigger, workflow: workflow}, event_id, payload, opts \\ []) do
    with :ok <- live(trigger, workflow),
         :ok <- fresh(trigger, event_id),
         {:ok, plan} <- plan(workflow) do
      go(plan, payload, trigger, workflow, event_id, opts)
    end
  end

  defp live(%{on: false}, _workflow), do: {:skipped, gettext("The trigger is off.")}

  defp live(%{removed_at: at}, _workflow) when not is_nil(at),
    do: {:skipped, gettext("The trigger was removed.")}

  defp live(trigger, workflow) do
    cond do
      not Switch.on?(trigger.site_id) ->
        {:skipped, gettext("Automation is switched off on this site.")}

      workflow.state != :active ->
        {:skipped, gettext("The workflow is not live, so it starts nothing.")}

      true ->
        :ok
    end
  end

  defp fresh(%{dedupe: true, id: id}, event_id) when is_binary(event_id) do
    case Triggers.first?(id, event_id) do
      true -> :ok
      false -> {:repeated, gettext("This event already started a run.")}
    end
  end

  defp fresh(_trigger, _event_id), do: :ok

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

  defp go(plan, payload, trigger, workflow, event_id, opts) do
    start = [
      key: event_id,
      start_key: trigger.start_key,
      start_type: trigger.type,
      started_by_kind: opts[:started_by_kind] || :webhook,
      level: workflow.level
    ]

    case opts[:wait] do
      true -> plan |> Memory.call(payload, start) |> answered(plan)
      _not -> plan |> Memory.start(payload, start) |> started(plan)
    end
  end

  defp started({:ok, %{key: key}}, _plan), do: {:started, key}
  defp started({:error, reason}, plan), do: refused(reason, plan)

  defp answered({:error, reason}, plan), do: refused(reason, plan)
  defp answered({outcome, answer}, _plan), do: {:answered, outcome, answer}

  defp refused(reason, %{memory: %{on_full: "spill"}}) when reason in @limits, do: :spill
  defp refused(reason, _plan), do: {:refused, reason}
end
