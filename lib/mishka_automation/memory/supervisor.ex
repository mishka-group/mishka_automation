# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Memory.Supervisor do
  @moduledoc """
  Every process of memory runs on this node (#142, ADR 0017), `rest_for_one`, the table owner
  first:

    1. `MishkaAutomation.Memory.Keeper`, which owns the tables and the counters;
    2. `MishkaAutomation.Memory.Tasks`, a `Task.Supervisor` for the flush and warm-up tasks;
    3. `MishkaAutomation.Memory.Runs`, a `PartitionSupervisor` of `Task.Supervisor`s, one a
       scheduler, whose children are the runs: temporary, so a run that fails is never restarted
       and is not counted toward this tree's restarts. It sets no `max_children`: the admission's
       counts are the only cap (`MishkaAutomation.Memory.Admission`);
    4. `MishkaAutomation.Memory.Watch`, a `PartitionSupervisor` of
       `MishkaAutomation.Memory.Watcher`s, one for each run supervisor: each gives back the place
       of the runs it watches when they end;
    5. a temporary task that builds the plan of every live memory version
       (`MishkaAutomation.Memory.Plan.warm/0`), unless the Keeper's config says `warm: false`.

  When the Keeper dies its tables go, so everything after it restarts: the runs in flight end
  and the counts start again from zero, which is true again. Three such restarts in five seconds
  stop this tree, and the application's supervisor starts it again. The plans are persistent
  terms, so they outlive it.
  """

  use Supervisor

  alias MishkaAutomation.Memory.{Keeper, Plan, Watcher}

  @doc false
  def start_link(opts), do: Supervisor.start_link(__MODULE__, opts, name: __MODULE__)

  @impl true
  def init(_opts) do
    children =
      [
        Keeper,
        {Task.Supervisor, name: MishkaAutomation.Memory.Tasks},
        {PartitionSupervisor,
         child_spec: Task.Supervisor,
         name: MishkaAutomation.Memory.Runs,
         partitions: System.schedulers_online()},
        {PartitionSupervisor,
         child_spec: Watcher,
         name: MishkaAutomation.Memory.Watch,
         partitions: System.schedulers_online(),
         with_arguments: fn [opts], partition -> [Keyword.put(opts, :partition, partition)] end}
      ] ++ warm(Keeper.config(:warm))

    Supervisor.init(children, strategy: :rest_for_one, max_restarts: 3, max_seconds: 5)
  end

  defp warm(true),
    do: [Supervisor.child_spec({Task, &Plan.warm/0}, id: :warm, restart: :temporary)]

  defp warm(false), do: []
end
