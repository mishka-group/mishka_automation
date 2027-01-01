# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine do
  @moduledoc """
  The run engine (ADR 0004): `Jido.Durable` runs each piece of a workflow, AshOban hosts it, and
  `Run`, `StepRun` and `Wait` rows are the record.

  ## The Jido instance

  Automation has one Jido instance, `instance/0`, whose records go through
  `Jido.Persistence.Ecto` on the CMS repo into `MishkaAutomation.DurableRecord`. A Jido instance
  reads and writes its storage when it starts, and in the CMS the repo starts after the
  extension's application, so the instance is not started at boot: `ensure_started/0` starts it
  on first use, under `MishkaAutomation.Engine.Instances`, and a later call finds it running.
  Only the engine's own jobs reach it, never a request, with ids built from a row read under the
  site's policies, so one instance serves every site.

  The instance's namespace pins how its records are laid out: Jido writes the
  layout into the namespace the first time it opens it, and refuses to start on a namespace
  that another layout opened (`:persistence_namespace_mismatch`). The layout here is Jido's
  default for `Jido.Persistence.Ecto`: Agents as SQL rows, Durable executions as byte records in
  `MishkaAutomation.DurableRecord`. Automation starts no Agent, so it needs no Agent table. A
  change of layout takes a new namespace, and the records of the one before are left in the
  table.

  ## Queues

  The engine's jobs run on four Oban queues, and Knowledge's on two more, declared in the app env (`oban_queues`) and added
  to the host's Oban config by the CMS (ADR 0006, 2026-12-11 amendment):

  | Queue | Runs |
  |---|---|
  | `automation` | schedule ticks and heard signals, wait expiries, alert checks, exports, reminders, signal deliveries, nightly trims, and every trigger's scheduler job: the engine's clock |
  | `automation_runs` | a run's `:advance` job, which runs its steps (`MishkaAutomation.Engine.Advance`) |
  | `automation_branches` | a branch's `:advance` job (`MishkaAutomation.Engine.Branches`) |
  | `automation_calls` | the `:advance` job of a run or a branch while its step waits for an answer from the network, such as an agent for its model (`MishkaAutomation.Engine.Lane`, ADR 0105) |
  | `knowledge_index` | a Knowledge item's `:index` job (`MishkaAutomation.Knowledge.Index`) and a capture's `:run` job (`MishkaAutomation.Knowledge.Capture`) |
  | `knowledge_capture` | a source's `:run` job, a crawl, a feed or a folder read on its schedule; its scheduler runs on `automation` (`MishkaAutomation.Knowledge.Sources`) |
  | `knowledge_embed` | a Knowledge space's `:embed` and `:purge` jobs; their schedulers run on `automation` (`MishkaAutomation.Knowledge.Embedding`) |
  | `knowledge_eval` | an eval suite's `:run`, one job a suite, and a prompt in shadow's `:look`, a few model calls after the runs it follows (`MishkaAutomation.Learning.Shadow`): one that waits here misses no run; what an ended run teaches (`:teach`, `MishkaAutomation.Learning.RunRepairs`); their schedulers, the nightly run and the settings check run on `automation` (`MishkaAutomation.Evals.Runner`) |

  A slow step holds a slot of `automation_runs` (or `automation_branches`), never of `automation`,
  and one site runs at most its "steps at once" (`MishkaAutomation.Engine.Limits`). How long each
  job waited for its slot is reported by `MishkaAutomation.Engine.QueueTime`. The host's own entry
  for a queue wins over Automation's, so a site owner may raise a limit there.
  """

  @instance :mishka_automation_jido
  @namespace "mishka_automation/2"

  @doc "The name of Automation's Jido instance."
  @spec instance() :: atom()
  def instance, do: @instance

  @doc "Starts the Jido instance when it is not running, and answers `:ok` once it is."
  @spec ensure_started() :: :ok | {:error, term()}
  def ensure_started do
    MishkaAutomation.Engine.Instances
    |> DynamicSupervisor.start_child(child_spec())
    |> started()
  end

  defp started({:ok, _pid}), do: :ok
  defp started({:error, {:already_started, _pid}}), do: :ok
  defp started({:error, reason}), do: {:error, reason}

  defp child_spec do
    persistence =
      {Jido.Persistence.Ecto,
       repo: Application.fetch_env!(:mishka_cms_core, :repo),
       schema: MishkaAutomation.DurableRecord}

    Supervisor.child_spec(
      {Jido, name: @instance, namespace: @namespace, persistence: persistence},
      id: @instance,
      restart: :permanent
    )
  end
end
