# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.CallCap do
  @moduledoc """
  "Model calls at once on each server" (ADR 0105): how many jobs of the call lane
  (`MishkaAutomation.Engine.Lane`) one server runs at a time, which is the limit of its queue
  `automation_calls`. A master keeps it in Settings, Limits, on All sites (`key/0`), at most `ceiling/0`;
  with none kept the limit its Oban was started with holds (`shipped/1`, 50).

  `refresh/1` puts the kept number on this server's queue, and does nothing when the queue has it already.
  `MishkaAutomation.Memory.Keeper` calls it on each server as it starts, when the setting changes on any
  server (`"setting:updated"`), and each minute, since a queue that was started again has its first limit
  again. A lower limit cuts no call: the jobs over it end, and none begins until there is room.

  Each call out holds 3 to 4.5 MB, and a turn of an agent asks the database about 160 times, so what a server
  carries follows from its pool (`MishkaAutomation.Settings.Defaults.connections/0`): `advised/0` is ten calls
  for each connection, and past `most/0`, twenty, the calls wait for the database and no longer for the model.
  """

  alias MishkaAutomation.Engine.Lane
  alias MishkaAutomation.Settings.Defaults
  alias MishkaCmsCore.Runtime.States.SettingsState
  alias MishkaCmsCore.Settings

  @key "automation.calls.node_at_once"
  @ceiling 1_000
  @advised 10
  @most 20

  @doc "The setting a master keeps the limit under, for every server."
  @spec key() :: String.t()
  def key, do: @key

  @doc "The highest limit a master may keep."
  @spec ceiling() :: pos_integer()
  def ceiling, do: @ceiling

  @doc "The limit with none kept: what the Oban `oban` was started with, else the extension's own."
  @spec shipped(atom()) :: pos_integer()
  def shipped(oban \\ Oban) do
    with pid when is_pid(pid) <- Oban.whereis(oban),
         [_ | _] = opts <- Keyword.get(Oban.config(oban).queues, Lane.calls()) do
      opts[:limit] || declared()
    else
      _not_there -> declared()
    end
  end

  defp declared do
    case :mishka_automation
         |> Application.fetch_env!(:oban_queues)
         |> Keyword.get(Lane.calls()) do
      limit when is_integer(limit) -> limit
      opts when is_list(opts) -> Keyword.fetch!(opts, :limit)
    end
  end

  @doc "The limit in force on a server whose Oban is `oban`: the kept one, never above the ceiling, else `shipped/1`."
  @spec get(atom()) :: pos_integer()
  def get(oban \\ Oban) do
    case Settings.get(@key, nil) do
      limit when is_integer(limit) and limit > 0 -> min(limit, @ceiling)
      _none -> shipped(oban)
    end
  end

  @doc "How many calls at once a server with this database pool carries well."
  @spec advised() :: pos_integer()
  def advised, do: min(@advised * Defaults.connections(), @ceiling)

  @doc "How many calls at once this server's database pool lets through before they wait for it."
  @spec most() :: pos_integer()
  def most, do: min(@most * Defaults.connections(), @ceiling)

  @doc """
  Puts the limit in force on this server's queue. `:none` when it runs no such queue, or not yet, or the
  settings are not read yet.
  """
  @spec refresh(atom()) :: :ok | :none
  def refresh(oban \\ Oban) do
    with settings when is_pid(settings) <- Process.whereis(SettingsState),
         running when is_pid(running) <- Oban.whereis(oban),
         %{limit: now} <- Oban.check_queue(oban, queue: Lane.calls()) do
      put(oban, now, get(oban))
    else
      _not_there -> :none
    end
  end

  defp put(_oban, limit, limit), do: :ok

  defp put(oban, _now, limit),
    do: Oban.scale_queue(oban, queue: Lane.calls(), limit: limit, local_only: true)
end
