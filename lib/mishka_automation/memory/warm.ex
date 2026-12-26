# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Memory.Warm do
  @moduledoc """
  The temporary task of `MishkaAutomation.Memory.Supervisor` that builds the plan of every live
  memory version as a node starts (`MishkaAutomation.Memory.Plan.warm/0`), so the first call
  after a deploy builds nothing.

  It reads only once the host's repo runs: a host may start Automation before its repo, and a
  mix task (a codegen, a migration) starts the app with no repo at all. Until the repo's process
  is registered it looks again every `:every_ms` (500), at most `:tries` times (240, two minutes),
  then gives up quietly: a plan is then built by its first call, as on a node that never warmed.
  A read that fails is a warning, never a crash.

  ## Telemetry

    * `[:mishka_cms, :automation_memory, :warm, :waiting]` each time the repo is not up yet, with
      `%{left: tries}`;
    * `[:mishka_cms, :automation_memory, :warm, :stop]` once, with `%{count: plans}` and
      `:result`: `:warmed`, `:failed` or `:no_repo`.
  """

  require Logger

  alias MishkaAutomation.Hub.Error.Raised

  alias MishkaAutomation.Memory.Plan

  @waiting [:mishka_cms, :automation_memory, :warm, :waiting]
  @stop [:mishka_cms, :automation_memory, :warm, :stop]

  @doc false
  def child_spec(opts),
    do: %{id: __MODULE__, start: {__MODULE__, :start_link, [opts]}, restart: :temporary}

  @doc "Starts the task. `opts`: `:repo` (the host's), `:every_ms`, `:tries`."
  @spec start_link(keyword()) :: {:ok, pid()}
  def start_link(opts), do: Task.start_link(fn -> run(opts) end)

  @doc "Waits for the repo, then warms the plans; answers how it ended. See the moduledoc."
  @spec run(keyword()) :: :warmed | :failed | :no_repo
  def run(opts \\ []) do
    repo =
      Keyword.get_lazy(opts, :repo, fn -> Application.fetch_env!(:mishka_cms_core, :repo) end)

    wait(repo, Keyword.get(opts, :every_ms, 500), Keyword.get(opts, :tries, 240))
  end

  defp wait(repo, every, tries) do
    case GenServer.whereis(repo) do
      nil when tries > 0 ->
        :telemetry.execute(@waiting, %{left: tries}, %{repo: repo})

        receive do
        after
          every -> wait(repo, every, tries - 1)
        end

      nil ->
        stop(:no_repo, 0)

      _up ->
        warm()
    end
  end

  defp warm do
    case Plan.warm() do
      {:ok, count} ->
        stop(:warmed, count)

      {:error, error} ->
        Logger.warning(fn ->
          "automation: memory plans were not warmed, each is built by its first call: " <>
            Raised.kinds(error)
        end)

        stop(:failed, 0)
    end
  end

  defp stop(result, count) do
    :telemetry.execute(@stop, %{count: count}, %{result: result})
    result
  end
end
