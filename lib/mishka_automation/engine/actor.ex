# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.Actor do
  @moduledoc """
  Who an engine job runs as, and who a step acts as.

  The `AshOban.ActorPersister` of the engine's triggers keeps the user's id in the job (`store/1`)
  and loads the user with their permissions when the job runs (`lookup/1`), so the engine's own
  writes act as that person under the CMS's own policies, with the permissions they hold then. A
  run started by the system has no actor.

  A step acts as the person who started its run (`MishkaAutomation.Engine.Walk.with_actor/1`).
  A step runs inside a `Jido.Durable` execution, whose input is written to the database, so the
  user (their hashed password among their fields) never goes into it: the job lends the loaded
  user for the length of the execution (`lend/3`), under the run's id, and
  `MishkaAutomation.Engine.Step` takes it back (`lent/2`) by the id the execution keeps. The lent
  user lives in a `Registry` (`registry/0`), so it is gone when the job's process ends, however it
  ends, and no query is made to hand it to any number of steps.

  `lookup/1` reads the user as the system (`authorize?: false`): there is no actor yet to read as,
  since finding one is what it is for.
  """

  use AshOban.ActorPersister

  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Accounts.User

  @registry MishkaAutomation.Engine.Actors

  @impl AshOban.ActorPersister
  def store(%{id: id}), do: %{"id" => id}

  @impl AshOban.ActorPersister
  def lookup(%{"id" => id}), do: User |> Ash.get(id, authorize?: false) |> found()
  def lookup(nil), do: {:ok, nil}

  defp found({:ok, user}), do: {:ok, AccessPermissions.with_permissions(user)}
  defp found({:error, error}), do: {:error, error}

  @doc "The `Registry` (duplicate keys, by run id) the lent users live in."
  @spec registry() :: atom()
  def registry, do: @registry

  @doc """
  Runs `fun` with `actor` lent to the steps of run `run_id` it starts, and answers what `fun`
  answers. Nothing is lent for no actor. Two jobs of one run may lend at once: each takes back
  only its own when `fun` returns, and the registry drops the rest when its process ends.
  """
  @spec lend(String.t(), struct() | :ended | nil, (-> result)) :: result when result: term()
  def lend(_run_id, nil, fun), do: fun.()

  def lend(run_id, actor, fun) do
    {:ok, _owner} = Registry.register(@registry, run_id, actor)
    result = fun.()
    :ok = Registry.unregister(@registry, run_id)
    result
  end

  @doc """
  The user `actor_id` a job lent to the steps of run `run_id` (`lend/3`), or `:error` when no job
  lent one, as when the person who started the run is gone.
  """
  @spec lent(String.t(), String.t()) :: {:ok, struct()} | :error
  def lent(run_id, actor_id) do
    Enum.find_value(Registry.lookup(@registry, run_id), :error, fn
      {_owner, %{id: ^actor_id} = actor} -> {:ok, actor}
      _other -> nil
    end)
  end

  @doc """
  Runs `fun` with the run `run_id` marked as ended: `MishkaAutomation.Engine.Step` does nothing for
  it meanwhile (`ended?/1`). `MishkaAutomation.Engine.DurableCleanup` finishes a piece that was cut
  short with it, so the piece can be deleted and never acts again.
  """
  @spec ended(String.t(), (-> result)) :: result when result: term()
  def ended(run_id, fun), do: lend(run_id, :ended, fun)

  @doc "Whether the run `run_id` is marked as ended here (`ended/2`). No query."
  @spec ended?(String.t() | nil) :: boolean()
  def ended?(run_id),
    do: @registry |> Registry.lookup(run_id) |> Enum.any?(&match?({_owner, :ended}, &1))

  @doc """
  The process of the job that lends the user `actor_id` to the steps of run `run_id` now
  (`lend/3`), or nil when none does. A job lends its person to each step it runs, so work kept
  under it lasts for the job, as the reader of a run's Knowledge steps does
  (`MishkaAutomation.Knowledge.RunReaders`).
  """
  @spec lender(String.t(), String.t()) :: pid() | nil
  def lender(run_id, actor_id) do
    Enum.find_value(Registry.lookup(@registry, run_id), fn
      {owner, %{id: ^actor_id}} -> owner
      _other -> nil
    end)
  end
end
